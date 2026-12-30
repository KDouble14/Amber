import 'dart:typed_data';

import 'vector_codec.dart';

/// 语义相关性判定（实测校准，见 docs/semantic-threshold.md）。
///
/// Chinese-CLIP 的图文余弦并不校准：自然照片对任何文字都有 ~0.35 的基线，应用图标 ~0.32，
/// 胡乱的词也能拿到 0.39。所以不能拿绝对分当阈值，而是先扣掉每张图对一组中性词的平均相似度，
/// 再要求"扣完后至少高出 [matchThreshold]"，多个命中时只保留与最高分差距在 [band] 内的。
class SemanticRank {
  SemanticRank._();

  /// 扣掉基线后至少要高出这么多才算相关。
  static const double matchThreshold = 0.06;

  /// 到这个强度显示「很像」，否则显示「相关」。
  static const double strongThreshold = 0.12;

  /// 多个命中时，只保留与最高分差距在此之内的，避免"沾边"的混进来。
  static const double band = 0.06;

  static String label(double adjusted) => adjusted >= strongThreshold ? '很像' : '相关';

  /// 一张图对中性词的平均相似度，即它的基线。
  static double baseline(Float32List v, List<Float32List> neutral) {
    if (neutral.isEmpty) return 0;
    var sum = 0.0;
    for (final n in neutral) {
      sum += cosine(n, v);
    }
    return sum / neutral.length;
  }

  /// 校正分 = 查询相似度 − 基线。
  static double adjusted(Float32List query, Float32List v, List<Float32List> neutral) => cosine(query, v) - baseline(v, neutral);

  /// 过滤 + 排序。入参向量与 [query] 都应是 L2 归一化的。
  static List<(String, double)> rank(Iterable<(String, Float32List)> vectors, Float32List query, List<Float32List> neutral) {
    final scored = <(String, double)>[];
    for (final (id, v) in vectors) {
      final a = adjusted(query, v, neutral);
      if (a >= matchThreshold) scored.add((id, a));
    }
    scored.sort((x, y) => y.$2.compareTo(x.$2));
    if (scored.isNotEmpty) {
      final top = scored.first.$2;
      scored.removeWhere((s) => top - s.$2 > band);
    }
    return scored;
  }
}
