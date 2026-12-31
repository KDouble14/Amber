import 'dart:convert';
import 'dart:io';

import '../db/database.dart';
import '../models/media_item.dart';
import 'diag_log.dart';
import 'media_channel.dart';
import 'ocr_service.dart';
import 'settings.dart';
import 'yolo_service.dart';

/// 索引流水线的实时状态，给 UI 显示进度。
class IndexProgress {
  const IndexProgress({
    this.running = false,
    this.total = 0,
    this.done = 0,
    this.currentName,
    this.stage,
    this.failed = 0,
    this.lastError,
    this.modelDownloading = false,
    this.modelProgress = 0,
  });

  final bool running;
  final int total;
  final int done;
  final String? currentName;
  final String? stage; // yolo | ocr | model
  final int failed;
  final String? lastError;
  final bool modelDownloading;
  final double modelProgress;

  static const idle = IndexProgress();

  IndexProgress copyWith({
    bool? running,
    int? total,
    int? done,
    String? currentName,
    String? stage,
    int? failed,
    String? lastError,
    bool? modelDownloading,
    double? modelProgress,
    bool clearCurrent = false,
    bool clearError = false,
  }) {
    return IndexProgress(
      running: running ?? this.running,
      total: total ?? this.total,
      done: done ?? this.done,
      currentName: clearCurrent ? null : (currentName ?? this.currentName),
      stage: clearCurrent ? null : (stage ?? this.stage),
      failed: failed ?? this.failed,
      lastError: clearError ? null : (lastError ?? this.lastError),
      modelDownloading: modelDownloading ?? this.modelDownloading,
      modelProgress: modelProgress ?? this.modelProgress,
    );
  }
}

/// 本地索引流水线：对每条 pending 的 media 依次跑 YOLO（缩略图）→ OCR（一次性临时文件）。
///
/// - 串行处理，避免内存暴涨；App 被杀后下次启动按 *_status=pending/error 继续。
/// - 原图不可读时：OCR 标记 skipped（不无限重试），YOLO 仍用缩略图完成。
class IndexingService {
  IndexingService({
    required this.db,
    required this.channel,
    required this.yolo,
    required this.ocr,
    required this.settings,
    required this.cacheDir,
    this.ocrMaxEdge = 2048,
  });

  final AmberDatabase db;
  final MediaChannel channel;
  final YoloService yolo;
  final OcrService ocr;
  final Settings settings;
  final Directory cacheDir;
  final int ocrMaxEdge;

  bool _running = false;
  bool get isRunning => _running;

  /// 处理所有待办条目。[onProgress] 在状态变化时回调。
  Future<int> runPendingWork({void Function(IndexProgress p)? onProgress}) async {
    if (_running) return 0;
    _running = true;
    var progress = IndexProgress(running: true, modelDownloading: true);
    onProgress?.call(progress);
    var processed = 0;
    var failed = 0;
    String? lastError;

    final sub = yolo.downloadProgress.listen((f) {
      onProgress?.call(progress = progress.copyWith(modelDownloading: true, modelProgress: f));
    });
    try {
      // 预热模型（首次会联网下载）
      try {
        await yolo.ensureLoaded();
      } catch (e, st) {
        DiagLog.error('index', 'YOLO 模型加载失败', e, st);
        progress = progress.copyWith(modelDownloading: false, failed: 1, lastError: 'YOLO 模型加载失败：$e');
        onProgress?.call(progress);
      }
      progress = progress.copyWith(modelDownloading: false, clearCurrent: true);
      onProgress?.call(progress);

      // 分批取 pending/error，处理完一批再取，直到没有。
      // error 条目每次运行只重试一次（attempted 去重），否则一张永远失败的图会被无限重试。
      // 上次进程中途被杀留下的 running 先复位，否则那些条目永远不会被再处理。
      await db.resetStaleRunning();
      final attempted = <String>{};
      while (true) {
        final batch = await db.pendingLocalWork(limit: 20);
        batch.removeWhere((i) => !attempted.add(i.id));
        if (batch.isEmpty) break;
        progress = progress.copyWith(total: progress.total == 0 ? batch.length : progress.total);
        for (final item in batch) {
          progress = progress.copyWith(currentName: item.originalName, stage: 'yolo');
          onProgress?.call(progress);
          final err = await _processOne(item);
          processed++;
          if (err != null) {
            failed++;
            lastError = err;
          }
          progress = progress.copyWith(done: progress.done + 1, failed: failed, lastError: lastError);
          onProgress?.call(progress);
        }
      }
    } finally {
      await sub.cancel();
      _running = false;
      if (processed > 0 || progress.failed > 0) {
        DiagLog.info('index', '本轮处理 $processed 条，失败 ${progress.failed}');
      }
      onProgress?.call(progress.copyWith(running: false, clearCurrent: true));
      await MediaChannel.clearTempDir(cacheDir);
    }
    return processed;
  }

  /// 返回该条目的错误信息（可能为 null）。
  Future<String?> _processOne(MediaItem item) async {
    String? error;
    if (item.yoloStatus != StageStatus.done) {
      error = await _runYolo(item) ?? error;
    }
    if (settings.ocrEnabled && item.ocrStatus != StageStatus.done && item.ocrStatus != StageStatus.skipped) {
      error = await _runOcr(item) ?? error;
    } else if (!settings.ocrEnabled && item.ocrStatus == StageStatus.pending) {
      await db.updateMediaFields(item.id, {Schema.colOcrStatus: StageStatus.skipped.code});
    }
    // 本地阶段完成，embed 仍 pending，等 PC 同步
    return error;
  }

  Future<String?> _runYolo(MediaItem item) async {
    final fields = <String, Object?>{Schema.colYoloStatus: StageStatus.running.code};
    await db.updateMediaFields(item.id, fields);
    try {
      final bytes = await File(item.thumbPath).readAsBytes();
      final dets = await yolo.detect(bytes, confidenceThreshold: settings.yoloConfidence);
      await db.replaceObjects(item.id, YoloService.bestPerLabel(dets));
      await db.updateMediaFields(item.id, {Schema.colYoloStatus: StageStatus.done.code});
      return null;
    } catch (e) {
      DiagLog.error('yolo', '「${item.originalName ?? item.id}」识别失败', e);
      await db.updateMediaFields(item.id, {
        Schema.colYoloStatus: StageStatus.error.code,
        Schema.colError: 'yolo: $e',
      });
      return 'YOLO「${item.originalName ?? item.id}」失败：$e';
    }
  }

  Future<String?> _runOcr(MediaItem item) async {
    await db.updateMediaFields(item.id, {Schema.colOcrStatus: StageStatus.running.code});
    final tmp = File('${cacheDir.path}${Platform.pathSeparator}ocr_${item.id}.jpg');
    try {
      // 一次性临时文件：按 URI 从原图降采样到 ≤2048px，识别完立即删除
      await channel.decodeSampled(item.uri, tmp.path, maxEdge: ocrMaxEdge, quality: 90);
      final text = await ocr.recognizeFile(tmp.path);
      await db.upsertOcr(item.id, text);
      await db.updateMediaFields(item.id, {Schema.colOcrStatus: StageStatus.done.code});
      return null;
    } on MediaChannelException catch (e) {
      // 原图读不到 → 标记不可用 + skipped，不再重试；其他解码错误 → error 可重试
      final readable = await channel.isReadable(item.uri);
      if (!readable) {
        DiagLog.warn('ocr', '原图不可用，跳过 OCR：${item.originalName ?? item.id}');
        await db.updateMediaFields(item.id, {
          Schema.colOcrStatus: StageStatus.skipped.code,
          Schema.colOriginalAvailable: 0,
          Schema.colError: 'ocr skipped: 原图不可用',
        });
        return null;
      }
      await db.updateMediaFields(item.id, {
        Schema.colOcrStatus: StageStatus.error.code,
        Schema.colError: 'ocr: ${e.message}',
      });
      return 'OCR「${item.originalName ?? item.id}」失败：${e.message}';
    } catch (e) {
      DiagLog.error('ocr', '「${item.originalName ?? item.id}」识别失败', e);
      await db.updateMediaFields(item.id, {
        Schema.colOcrStatus: StageStatus.error.code,
        Schema.colError: 'ocr: $e',
      });
      return 'OCR「${item.originalName ?? item.id}」失败：$e';
    } finally {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } on FileSystemException {
          // 启动时会清空整个 amber-tmp
        }
      }
    }
  }

  /// JSON 友好的简短状态（给设置页/调试用）。
  static String describeProgress(IndexProgress p) => jsonEncode({
        'running': p.running,
        'done': p.done,
        'total': p.total,
        'failed': p.failed,
        'stage': p.stage,
      });
}
