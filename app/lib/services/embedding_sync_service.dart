import 'dart:io';
import 'dart:typed_data';

import '../core/vector_codec.dart';
import '../db/database.dart';
import '../models/media_item.dart';
import 'diag_log.dart';
import 'pc_client.dart';
import 'settings.dart';

class SyncReport {
  SyncReport({required this.synced, this.failed = 0, this.skipped = 0, this.model, this.message});
  final int synced;
  final int failed;
  final int skipped;
  final String? model;
  final String? message;
  bool get ok => failed == 0;
}

/// 把待处理的缩略图批量发给 PC 算 Chinese-CLIP 图像向量，写回 embeddings 表。
///
/// 手机上保存全部向量（float16、L2 归一化），语义搜索的排序在手机本地完成。
/// PC 上的模型名与本地 embeddings.model 不一致时，旧向量全部作废、重新同步。
class EmbeddingSyncService {
  EmbeddingSyncService({
    required this.db,
    required this.settings,
    this.batchSize = 8,
  });

  final AmberDatabase db;
  final Settings settings;
  final int batchSize;

  PcClient makeClient() => PcClient(settings.pcBaseUrl, settings.pcToken);

  /// 同步全部 pending/error 的 embedding。PC 不可达 / 未配置时抛 [PcException] 或 [StateError]。
  Future<SyncReport> sync({void Function(int done, int total)? onProgress}) async {
    if (!settings.hasPcConfig) {
      throw StateError('尚未配置 PC 地址或 token（设置 → PC 服务）');
    }
    final client = makeClient();
    try {
      final health = await client.health();
      if (!health.ok) {
        return SyncReport(synced: 0, model: health.model, message: health.notReadyMessage);
      }
      final model = health.model;
      // 模型换了 → 旧向量作废
      final localModel = await db.embeddingModelInUse();
      if (localModel != null && localModel != model) {
        await db.deleteEmbeddingsNotForModel(model);
        await db.resetEmbedStatus();
      } else if (localModel == null && settings.embedModel != null && settings.embedModel != model) {
        await db.resetEmbedStatus();
      }
      await settings.setEmbedModel(model);

      var synced = 0;
      var done = 0;
      var total = (await db.pendingEmbeddings(limit: 100000)).length;
      onProgress?.call(0, total);
      while (true) {
        final batch = await db.pendingEmbeddings(limit: batchSize);
        if (batch.isEmpty) break;
        final thumbs = <Uint8List>[];
        var missing = 0;
        for (final item in batch) {
          final f = File(item.thumbPath);
          if (f.existsSync()) {
            thumbs.add(f.readAsBytesSync());
          } else {
            missing++;
          }
        }
        if (thumbs.isEmpty && missing > 0) {
          // 缩略图都没了：标记 error，避免死循环
          for (final item in batch) {
            await db.updateMediaFields(item.id, {
              Schema.colEmbedStatus: StageStatus.error.code,
              Schema.colError: 'embed: 缩略图丢失',
            });
          }
          break;
        }
        try {
          final vectors = await client.embedImages(thumbs);
          var vi = 0;
          for (final item in batch) {
            if (!File(item.thumbPath).existsSync()) continue;
            final v = vectors[vi++];
            await db.upsertEmbedding(item.id, model, v.length, encodeVector(v));
            await db.updateMediaFields(item.id, {Schema.colEmbedStatus: StageStatus.done.code});
            synced++;
          }
        } on PcException catch (e) {
          if (e.isUnreachable || e.isUnauthorized) {
            // 整体不可用：全部保持 pending，交给下次
            for (final item in batch) {
              await db.updateMediaFields(item.id, {Schema.colEmbedStatus: StageStatus.pending.code});
            }
            return SyncReport(synced: synced, model: model, message: e.message);
          }
          for (final item in batch) {
            await db.updateMediaFields(item.id, {
              Schema.colEmbedStatus: StageStatus.error.code,
              Schema.colError: 'embed: ${e.message}',
            });
          }
          return SyncReport(synced: synced, failed: batch.length, model: model, message: e.message);
        }
        done += batch.length;
        onProgress?.call(done, total);
      }
      DiagLog.info('sync', '语义向量同步完成：$synced / $total 条，模型 $model');
      await settings.setLastSyncAt(DateTime.now().millisecondsSinceEpoch);
      return SyncReport(synced: synced, model: model);
    } finally {
      client.close();
    }
  }

  /// 全部重新计算（设置页「重新同步 embedding」）。
  Future<void> invalidateAll() async {
    await db.clearEmbeddings();
    await db.resetEmbedStatus();
    await settings.setEmbedModel(null);
  }
}
