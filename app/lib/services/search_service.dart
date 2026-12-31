import 'dart:typed_data';

import '../core/query_expand.dart';
import '../core/semantic_rank.dart';
import '../core/vector_codec.dart';
import '../db/database.dart';
import '../models/media_item.dart';
import '../models/search.dart';
import 'label_aliases.dart';
import 'onnx_text_encoder.dart';
import 'pc_client.dart';
import 'settings.dart';

class SearchException implements Exception {
  SearchException(this.message, {this.code = 'search'});
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// 本地搜索（标签 + OCR + 日期）与语义搜索（PC 算词向量，手机本地余弦排序）。
class SearchService {
  SearchService(this.db, this.settings, {this.onnx, this.snippetRadius = 18});

  final AmberDatabase db;
  final Settings settings;

  /// 端上文字编码器（M4 实验）。设置里打开且模型已加载时，查询向量在手机上算，PC 只算图像向量。
  final OnnxTextEncoder? onnx;
  final int snippetRadius;

  /// 中性词向量只与模型有关，按模型名缓存一次（判定规则见 [SemanticRank]）。
  static final Map<String, List<Float32List>> _neutralCache = {};

  Future<List<Float32List>> _neutralFor(PcClient client, String model, int dim) async {
    final cached = _neutralCache[model];
    if (cached != null) return cached;
    List<Float32List> vectors = const [];
    try {
      final raw = await client.neutralVectors();
      vectors = [
        for (final v in raw)
          if (v.length == dim) Float32List.fromList(v),
      ];
    } on PcException {
      // 旧版服务没有该接口：不校正，只靠阈值（会偏松）
    }
    _neutralCache[model] = vectors;
    return vectors;
  }

  /// 本地搜索：不依赖 PC。
  Future<List<SearchHit>> localSearch(LocalQuery q) async {
    final byLabel = q.labels.isEmpty ? <MediaItem>[] : await db.searchByLabels(q.labels, range: q.dateRange);
    final byOcr = q.keywords.isEmpty ? <MediaItem>[] : await db.searchByOcr(q.keywords, range: q.dateRange);

    if (byLabel.isEmpty && byOcr.isEmpty) {
      // 只有日期筛选时返回日期范围内的全部
      if (q.labels.isEmpty && q.keywords.isEmpty && q.dateRange != null) {
        return (await db.searchByDate(q.dateRange!)).map((m) => SearchHit(item: m, reasons: const [])).toList();
      }
      return const [];
    }

    final seen = <String, SearchHit>{};
    final labelNames = q.labels.map(labelZh).toList();
    for (final m in byLabel) {
      seen[m.id] = SearchHit(
        item: m.copyWith(labels: q.labels),
        reasons: [HitReason(label: labelNames.join(' / '))],
      );
    }
    if (byOcr.isNotEmpty) {
      final texts = await db.ocrTextFor(byOcr.map((m) => m.id));
      final labels = await db.labelsFor(byOcr.map((m) => m.id));
      for (final m in byOcr) {
        final text = texts[m.id] ?? '';
        final snippet = _snippet(text, q.keywords);
        final reason = HitReason(ocrSnippet: snippet.isEmpty ? (text.isEmpty ? '(文字已索引)' : text) : snippet);
        final existing = seen[m.id];
        if (existing == null) {
          seen[m.id] = SearchHit(
            item: m.copyWith(labels: labels[m.id] ?? const [], ocrText: text),
            reasons: [reason],
          );
        } else {
          seen[m.id] = SearchHit(item: existing.item.copyWith(ocrText: text), reasons: [...existing.reasons, reason]);
        }
      }
    }
    return seen.values.toList();
  }

  /// 把查询解析成 LocalQuery：标签走 objects，所有词走 OCR LIKE。
  LocalQuery parse(String raw, {DateRange? dateRange}) {
    final text = raw.trim();
    if (text.isEmpty) return LocalQuery(raw: raw, dateRange: dateRange);
    return LocalQuery(
      raw: raw,
      labels: parseLabels(text),
      keywords: tokenize(text),
      dateRange: dateRange,
    );
  }

  String _snippet(String text, List<String> keywords) {
    if (text.isEmpty) return '';
    final lower = text.toLowerCase();
    int? idx;
    for (final k in keywords) {
      final i = lower.indexOf(k.toLowerCase());
      if (i >= 0 && (idx == null || i < idx)) idx = i;
    }
    if (idx == null) {
      final s = text.replaceAll(RegExp(r'\s+'), ' ');
      return s.length <= snippetRadius * 2 ? s : '${s.substring(0, snippetRadius * 2)}…';
    }
    final start = (idx - snippetRadius).clamp(0, text.length);
    final end = (idx + snippetRadius).clamp(0, text.length);
    final s = text.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
    return '${start > 0 ? '…' : ''}$s${end < text.length ? '…' : ''}';
  }

  /// 语义搜索：文字 → 词向量（PC 或端上）→ 手机本地余弦 → Top N。
  ///
  /// PC 不可达抛 [PcException]；模型版本不一致抛 [SearchException]（需要重新同步）。
  /// 设置里开了端上语义且模型已加载时，查询向量不经过 PC——电脑关机也能搜（图像向量仍是之前同步的）。
  Future<List<SearchHit>> semanticSearch(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) return const [];
    final onDevice = settings.onnxSemantic && onnx != null && onnx!.isLoaded;
    if (!onDevice && !settings.hasPcConfig) {
      throw SearchException('语义搜索需要先在「设置」里配置 PC 地址和 token。', code: 'not_configured');
    }
    final client = onDevice ? null : PcClient(settings.pcBaseUrl, settings.pcToken);
    try {
      String? model;
      if (onDevice) {
        // 端上模型对应的 CLIP 就是 PC 那个；本地图像向量按它存的名字取
        model = await db.embeddingModelInUse();
        if (model == null) {
          throw SearchException('本地还没有图像向量：请先在 PC 开机时打开琥珀做一次同步。', code: 'no_embeddings');
        }
      } else {
        final health = await client!.health();
        if (!health.ok) throw SearchException(health.notReadyMessage, code: health.hasError ? 'model_error' : 'model_loading');
        model = health.model;
        final localModel = await db.embeddingModelInUse();
        if (localModel != null && localModel != model) {
          throw SearchException('PC 模型（$model）与本地向量（$localModel）不一致，请到设置里「重新同步 embedding」。', code: 'model_mismatch');
        }
      }
      final rows = await db.embeddingsForModel(model);
      if (rows.isEmpty) {
        throw SearchException('本地还没有图像向量：请先在 PC 开机时打开琥珀做一次同步。', code: 'no_embeddings');
      }
      // 同一查询的各变体：原词 + 同义词，每个再套模板；对每张图取最大校正分
      final queries = <Float32List>[];
      var dim = 0;
      if (onDevice) {
        for (final term in QueryExpand.expand(text)) {
          for (final v in await onnx!.embedTemplates(term)) {
            if (dim == 0) dim = v.length;
            if (v.length == dim) queries.add(v);
          }
        }
      } else {
        for (final term in QueryExpand.expand(text)) {
          for (final v in await client!.embedTextEnsemble(term)) {
            if (dim == 0) dim = v.length;
            if (v.length == dim) queries.add(l2Normalize(v));
          }
        }
      }
      if (queries.isEmpty) throw SearchException(onDevice ? '端上编码器没有返回向量。' : 'PC 返回的查询向量不可用。', code: 'protocol');
      // 中性词向量：每张图对它们的平均相似度就是这张图的"基线"，扣掉后再判定相关性
      final neutral = onDevice ? onnx!.neutralVectors : await _neutralFor(client!, model, dim);
      final vectors = <(String, Float32List)>[];
      for (final r in rows) {
        final blob = r['vector'];
        try {
          final v = decodeVector(blob, (r['dim'] as num?)?.toInt() ?? dim);
          if (v.length == dim) vectors.add((r['media_id']! as String, v));
        } on FormatException {
          // 坏向量跳过
        }
      }
      final top = SemanticRank.rank(vectors, queries, neutral).take(settings.semanticTopN).toList();
      final items = {for (final m in await db.allMedia()) m.id: m};
      final hits = <SearchHit>[];
      for (final (id, score) in top) {
        final m = items[id];
        if (m == null) continue;
        hits.add(SearchHit(item: m, reasons: [HitReason(score: score)]));
      }
      // 补标签和 OCR 文字供结果卡展示
      final labels = await db.labelsFor(hits.map((h) => h.item.id));
      final ocr = await db.ocrTextFor(hits.map((h) => h.item.id));
      return [
        for (final h in hits)
          SearchHit(
            item: h.item.copyWith(labels: labels[h.item.id] ?? const [], ocrText: ocr[h.item.id]),
            reasons: h.reasons,
          ),
      ];
    } on PcException catch (e) {
      if (e.isUnreachable) {
        throw SearchException('连不上 PC（${e.message}）。本地搜索不受影响；语义搜索需要电脑开机并在同一网络。', code: 'pc_unreachable');
      }
      if (e.isUnauthorized) {
        throw SearchException('PC 拒绝了 token，请检查设置里的 token 是否与 server/.env 一致。', code: 'pc_unauthorized');
      }
      rethrow;
    } finally {
      client?.close();
    }
  }
}
