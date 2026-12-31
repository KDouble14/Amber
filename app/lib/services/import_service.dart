import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../models/media_item.dart';
import 'diag_log.dart';
import 'media_channel.dart';
import 'settings.dart';

class ImportReport {
  ImportReport({this.added = 0, this.skipped = 0, this.failed = 0, List<String>? errors, List<String>? warnings})
      : errors = errors ?? [],
        warnings = warnings ?? [];

  int added;
  int skipped;
  int failed;
  final List<String> errors;
  final List<String> warnings;

  bool get hasFailure => failed > 0;

  String summary() => '已添加 $added 张${skipped > 0 ? '，跳过重复 $skipped 张' : ''}${failed > 0 ? '，失败 $failed 张' : ''}';
}

/// 把系统选择器返回的 URI 引用变成图库条目：探测 → 缩略图 → 去重 → 写 media。
///
/// 不复制原图、不生成工作副本；缩略图落在 App 私有目录 `library/thumbs/<id>.jpg`。
class ImportService {
  ImportService({
    required this.db,
    required this.channel,
    required this.settings,
    required this.thumbsDir,
    this.thumbEdge = 640,
    this.thumbQuality = 85,
  });

  final AmberDatabase db;
  final MediaChannel channel;
  final Settings settings;
  final Directory thumbsDir;
  final int thumbEdge;
  final int thumbQuality;
  static const _uuid = Uuid();

  /// 批量导入。[onProgress] 每处理一张回调一次 (done, total)。
  Future<ImportReport> importRefs(
    List<PickedRef> refs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final report = ImportReport();
    var notPersisted = 0;
    var done = 0;
    for (final ref in refs) {
      done++;
      try {
        final r = await importOne(ref);
        switch (r) {
          case ImportOutcome.added:
            report.added++;
            if (!ref.persistable) notPersisted++;
          case ImportOutcome.duplicate:
            report.skipped++;
        }
      } catch (e) {
        DiagLog.error('import', '「${ref.name ?? ref.uri}」导入失败', e);
        report.failed++;
        report.errors.add('${ref.name ?? ref.uri}: $e');
      }
      onProgress?.call(done, refs.length);
    }
    DiagLog.info('import', '导入 ${refs.length} 条：新增 ${report.added}，跳过 ${report.skipped}，失败 ${report.failed}');
    if (notPersisted > 0) {
      report.warnings.add('$notPersisted 张的读取授权无法持久化（机型/云相册不支持），重启后可能读不到原图，缩略图与索引不受影响。');
    }
    return report;
  }

  Future<ImportOutcome> importOne(PickedRef ref) async {
    // 1. 同一 URI 已经在库里 → 跳过
    if (await db.findByUri(ref.uri) != null) return ImportOutcome.duplicate;

    // 2. 只读头信息 + EXIF，不解码像素
    final probe = await channel.probe(ref.uri);
    if (!probe.ok) {
      throw MediaChannelException('probe_failed', probe.error ?? 'cannot read image header');
    }

    // 3. 先生成缩略图（也是原图可读性的实际验证）
    final id = _uuid.v4();
    final thumbPath = p.join(thumbsDir.path, '$id.jpg');
    final thumb = await channel.makeThumbnail(ref.uri, thumbPath, maxEdge: thumbEdge, quality: thumbQuality);

    // 4. 去重哈希（可关）：流式读原图，不把字节传进 Dart
    String? sha;
    if (settings.computeSha256) {
      sha = await channel.sha256(ref.uri);
      if (sha != null) {
        final dup = await db.findBySha256(sha);
        if (dup != null) {
          final f = File(thumbPath);
          if (f.existsSync()) f.deleteSync();
          return ImportOutcome.duplicate;
        }
      }
    }

    // 5. 写 media 行：三个阶段全部 pending，交给索引流水线
    final item = MediaItem(
      id: id,
      uri: ref.uri,
      source: ref.source,
      originalName: ref.name,
      mimeType: probe.mime ?? ref.mime,
      sizeBytes: probe.size ?? ref.size,
      thumbPath: thumb.path,
      // 文件夹里的截图等没有 EXIF 的，用文件修改时间当拍摄时间
      takenAt: probe.takenAtMs ?? ref.modifiedMs,
      importedAt: DateTime.now().millisecondsSinceEpoch,
      width: probe.width,
      height: probe.height,
      sha256: sha,
    );
    await db.insertMedia(item);
    return ImportOutcome.added;
  }

  /// 删除一个条目：DB 引用 + 缩略图 + 释放 URI 持久权限。不碰系统相册原图。
  Future<void> removeMedia(MediaItem item) async {
    await db.deleteMedia(item.id);
    final f = File(item.thumbPath);
    if (f.existsSync()) {
      try {
        f.deleteSync();
      } on FileSystemException {
        // 下次清理
      }
    }
    // Photo Picker 与 SAF 的 URI 都做过持久化，这里统一尝试释放
    try {
      await channel.releasePermission(item.uri);
    } on MediaChannelException {
      // 没有持久权限可释放，忽略
    }
  }

  /// 清空图库：删 DB + 全部缩略图。
  Future<void> clearLibrary() async {
    final items = await db.allMedia();
    await db.clearAll();
    for (final it in items) {
      final f = File(it.thumbPath);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } on FileSystemException {
          // ignore
        }
      }
    }
  }

  /// 启动时/进入详情时懒检查：原图是否还读得到。返回是否有变化。
  Future<bool> refreshAvailability(MediaItem item) async {
    final readable = await channel.isReadable(item.uri);
    if (readable != item.originalAvailable) {
      await db.updateMediaFields(item.id, {Schema.colOriginalAvailable: readable ? 1 : 0});
      return true;
    }
    return false;
  }
}

enum ImportOutcome { added, duplicate }
