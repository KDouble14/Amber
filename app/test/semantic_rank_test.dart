import 'dart:math' as math;
import 'dart:typed_data';

import 'package:amber/core/semantic_rank.dart';
import 'package:flutter_test/flutter_test.dart';

/// 以角度构造单位向量：与 e1 的相似度 = cosθ，与 e2 的相似度 = sinθ。
/// 查询取 e1、中性词取 e2 时，校正分 = cosθ − sinθ。
Float32List _angle(double deg) {
  final r = deg * math.pi / 180;
  return Float32List.fromList([math.cos(r), math.sin(r)]);
}

void main() {
  final q = Float32List.fromList([1, 0]);
  final neutral = [Float32List.fromList([0, 1])];

  group('SemanticRank.baseline', () {
    test('中性词为空时基线为 0', () {
      expect(SemanticRank.baseline(_angle(30), const []), 0);
    });

    test('基线 = 对各中性词相似度的平均', () {
      final v = _angle(30); // sin = 0.5
      expect(SemanticRank.baseline(v, neutral), closeTo(0.5, 1e-6));
      expect(SemanticRank.baseline(v, [neutral[0], Float32List.fromList([1, 0])]), closeTo((0.5 + math.cos(math.pi / 6)) / 2, 1e-6));
    });
  });

  group('SemanticRank.rank', () {
    test('扣掉基线后：对什么文字都"沾边"的图被压下去，真正相关的留下', () {
      final photo = _angle(60); // cos=0.5, sin=0.866 → 校正 −0.37
      final hit = _angle(0); // cos=1, sin=0 → 校正 1.0
      final out = SemanticRank.rank([('photo', photo), ('hit', hit)], q, neutral);
      expect(out.map((e) => e.$1).toList(), ['hit']);
      expect(out.single.$2, closeTo(1.0, 1e-6));
    });

    test('没有中性词时只靠绝对阈值', () {
      final weak = _angle(80); // cos ≈ 0.17
      final strong = _angle(20); // cos ≈ 0.94
      expect(SemanticRank.rank([('weak', weak), ('strong', strong)], q, const []).map((e) => e.$1), ['strong']);
    });

    test('阈值 0.06：刚好等于算命中，差一点不命中', () {
      // cosθ − sinθ = √2·cos(θ+45°)：0.062 ↔ θ=42.5°；0.057 ↔ θ=42.7°
      final justIn = _angle(42.5);
      final justOut = _angle(42.7);
      expect(SemanticRank.adjusted(q, justIn, neutral), greaterThanOrEqualTo(SemanticRank.matchThreshold));
      expect(SemanticRank.adjusted(q, justOut, neutral), lessThan(SemanticRank.matchThreshold));
      final out = SemanticRank.rank([('in', justIn), ('out', justOut)], q, neutral);
      expect(out.map((e) => e.$1).toList(), ['in']);
    });

    test('只保留与最高分差距 ≤ band 的', () {
      // 校正分：0.2 / 0.17 / 0.10 → 最高 0.2，0.10 差 0.1 > band 被丢掉
      final a = _angle(36.87);
      final b = _angle(38.1);
      final c = _angle(40.95);
      final out = SemanticRank.rank([('c', c), ('a', a), ('b', b)], q, neutral);
      expect(out.map((e) => e.$1).toList(), ['a', 'b']);
    });

    test('全部不相关时返回空', () {
      expect(SemanticRank.rank([('x', _angle(55)), ('y', _angle(70))], q, neutral), isEmpty);
    });

    test('结果按校正分降序', () {
      // 0.81 与 0.76 都在 band 内，但顺序必须是高分在前
      final out = SemanticRank.rank([('low', _angle(12.5)), ('high', _angle(10))], q, neutral);
      expect(out.map((e) => e.$1).toList(), ['high', 'low']);
    });
  });

  group('SemanticRank.label', () {
    test('强匹配「很像」，其余「相关」', () {
      expect(SemanticRank.label(SemanticRank.strongThreshold), '很像');
      expect(SemanticRank.label(0.11), '相关');
    });
  });
}
