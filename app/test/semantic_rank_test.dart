import 'dart:math' as math;
import 'dart:typed_data';

import 'package:amber/core/semantic_rank.dart';
import 'package:flutter_test/flutter_test.dart';

/// 以角度构造单位向量：与 e1 的相似度 = cosθ，与 e2 的相似度 = sinθ。
/// 查询取 e1、中性词取 e2 时，校正分 = cosθ − sinθ = √2·cos(θ+45°)。
Float32List _angle(double deg) {
  final r = deg * math.pi / 180;
  return Float32List.fromList([math.cos(r), math.sin(r)]);
}

void main() {
  final q = Float32List.fromList([1, 0]);
  final q2 = Float32List.fromList([0, 1]);
  final neutral = [Float32List.fromList([0, 1])];

  group('SemanticRank.baseline', () {
    test('中性词为空时基线为 0', () {
      expect(SemanticRank.baseline(_angle(30), const []), 0);
    });

    test('基线 = 对各中性词相似度的平均', () {
      final v = _angle(30); // sin = 0.5
      expect(SemanticRank.baseline(v, neutral), closeTo(0.5, 1e-6));
      expect(SemanticRank.baseline(v, [neutral[0], q]), closeTo((0.5 + math.cos(math.pi / 6)) / 2, 1e-6));
    });
  });

  group('SemanticRank.adjusted', () {
    test('扣掉基线后：对什么文字都"沾边"的图被压下去', () {
      expect(SemanticRank.adjusted([q], _angle(60), neutral), closeTo(math.cos(math.pi / 3) - math.sin(math.pi / 3), 1e-6));
      expect(SemanticRank.adjusted([q], _angle(0), neutral), closeTo(1.0, 1e-6));
    });

    test('多个查询变体取最大', () {
      // 对 80° 的图：e1 只有 0.17，e2 有 0.985
      expect(SemanticRank.adjusted([q], _angle(80), const []), closeTo(math.cos(80 * math.pi / 180), 1e-6));
      expect(SemanticRank.adjusted([q, q2], _angle(80), const []), closeTo(math.sin(80 * math.pi / 180), 1e-6));
    });
  });

  group('SemanticRank.rank', () {
    test('扣掉基线后：沾边的被压下去，真正相关的留下', () {
      final photo = _angle(60); // 校正 −0.37
      final hit = _angle(0); // 校正 1.0
      final out = SemanticRank.rank([('photo', photo), ('hit', hit)], [q], neutral);
      expect(out.map((e) => e.$1).toList(), ['hit']);
      expect(out.single.$2, closeTo(1.0, 1e-6));
    });

    test('查询变体里有一个响应强就取它（短词靠模板/同义词救回来）', () {
      final v = _angle(80);
      expect(SemanticRank.rank([('v', v)], [q], const []).single.$2, closeTo(math.cos(80 * math.pi / 180), 1e-6));
      expect(SemanticRank.rank([('v', v)], [q, q2], const []).single.$2, closeTo(math.sin(80 * math.pi / 180), 1e-6));
      // 变体之间顺序无关
      expect(SemanticRank.rank([('v', v)], [q2, q], const []).single.$2, closeTo(math.sin(80 * math.pi / 180), 1e-6));
    });

    test('没有中性词时只靠绝对阈值', () {
      final weak = _angle(87); // cos ≈ 0.052 → ≥ 0.04 命中
      final weaker = _angle(88.5); // cos ≈ 0.026
      final out = SemanticRank.rank([('weak', weak), ('weaker', weaker)], [q], const []);
      expect(out.map((e) => e.$1).toList(), ['weak']);
    });

    test('阈值 0.04：刚好等于算命中，差一点不命中', () {
      // √2·cos(θ+45°) = 0.042 ↔ θ=43.3°；0.035 ↔ θ=43.58°
      final justIn = _angle(43.3);
      final justOut = _angle(43.58);
      expect(SemanticRank.adjusted([q], justIn, neutral), greaterThanOrEqualTo(SemanticRank.matchThreshold));
      expect(SemanticRank.adjusted([q], justOut, neutral), lessThan(SemanticRank.matchThreshold));
      expect(SemanticRank.rank([('in', justIn), ('out', justOut)], [q], neutral).map((e) => e.$1), ['in']);
    });

    test('只保留与最高分差距 ≤ band 的', () {
      // 校正分：0.2 / 0.155 / 0.10 → 最高 0.2，0.10 差 0.1 > band 被丢掉
      final a = _angle(36.87);
      final b = _angle(38.1);
      final c = _angle(40.95);
      final out = SemanticRank.rank([('c', c), ('a', a), ('b', b)], [q], neutral);
      expect(out.map((e) => e.$1).toList(), ['a', 'b']);
    });

    test('全部不相关时返回空；查询为空也返回空', () {
      expect(SemanticRank.rank([('x', _angle(55)), ('y', _angle(70))], [q], neutral), isEmpty);
      expect(SemanticRank.rank([('x', _angle(0))], const [], neutral), isEmpty);
    });

    test('结果按校正分降序', () {
      final out = SemanticRank.rank([('low', _angle(12.5)), ('high', _angle(10))], [q], neutral);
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
