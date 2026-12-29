import 'dart:typed_data';

import 'package:amber/core/vector_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('float16 编码', () {
    test('已知 IEEE 754 binary16 值', () {
      const cases = <(double, int)>[
        (0.0, 0x0000),
        (-0.0, 0x8000),
        (1.0, 0x3C00),
        (-1.0, 0xBC00),
        (0.5, 0x3800),
        (2.0, 0x4000),
        (-2.0, 0xC000),
        (0.1, 0x2E66),
        (3.14159, 0x4248),
        (65504.0, 0x7BFF), // 最大有限值
        (0.00006103515625, 0x0400), // 2^-14 最小正规数
        (0.000030517578125, 0x0200), // 2^-15 次正规数
      ];
      for (final (v, bits) in cases) {
        expect(floatToHalf(v), bits, reason: '$v');
        // 解码得到的是量化到 half 精度后的值：误差不超过 half 的 1 ulp（相对 ~1e-3）
        expect(halfToFloat(bits), closeTo(v, v.abs() * 1e-3 + 1e-15), reason: '0x${bits.toRadixString(16)}');
      }
    });

    test('溢出为 inf，下溢为 0', () {
      expect(floatToHalf(70000), 0x7C00);
      expect(floatToHalf(-70000), 0xFC00);
      expect(floatToHalf(double.infinity), 0x7C00);
      expect(floatToHalf(double.negativeInfinity), 0xFC00);
      expect(floatToHalf(1e-8), 0x0000); // 小于最小次正规数的一半
      expect(halfToFloat(0x7C00), double.infinity);
      expect(halfToFloat(0xFC00), double.negativeInfinity);
      expect(halfToFloat(0x7E00).isNaN, isTrue);
    });

    test('round to nearest even', () {
      const e = 1.0;
      // 1 + 2^-11 恰好在 1.0 与 1+2^-10 中点 → 取偶数 1.0
      expect(floatToHalf(e + 4.8828125e-4), 0x3C00);
      // 中点偏上（恰好 1 个 float32 ulp）→ 1 + 2^-10
      expect(floatToHalf(e + 4.8828125e-4 + 1.1920928955078125e-7), 0x3C01);
      // 1 + 3·2^-11 是 1+2^-10 与 1+2^-9 的中点 → 取偶数 1+2^-9
      expect(floatToHalf(e + 3 * 4.8828125e-4), 0x3C02);
    });
  });

  group('向量编解码', () {
    test('round trip 保持方向（余弦 ≈ 1）', () {
      const v = [0.1, -0.3, 0.52, 0.08, -0.77, 0.2, 0.001, 0.66, 0.3, -0.1];
      final n = l2Normalize(v);
      final bytes = encodeVector(n);
      expect(bytes.lengthInBytes, v.length * 2);
      final back = decodeVector(bytes, v.length);
      expect(cosine(n, back), greaterThan(0.9999));
      // 浮点误差后模长仍接近 1
      expect(norm(back), closeTo(1.0, 1e-3));
    });

    test('decode 对长度不符 / 类型不对报错', () {
      expect(() => decodeVector(Uint8List(10), 8), throwsFormatException);
      expect(() => decodeVector('nope', 8), throwsArgumentError);
      // 普通 List<int> 也能接受
      expect(decodeVector(List<int>.filled(16, 0), 8).length, 8);
    });

    test('cosine 与 norm 的基本性质', () {
      final a = toFloat32([1, 0, 0]);
      final b = toFloat32([0, 1, 0]);
      expect(cosine(a, a), closeTo(1, 1e-6));
      expect(cosine(a, b), closeTo(0, 1e-6));
      expect(norm(toFloat32([3, 4])), closeTo(5, 1e-6));
      expect(cosine(toFloat32([0, 0]), a), 0);
    });
  });
}
