import 'dart:math' as math;
import 'dart:typed_data';

/// 向量的二进制编解码与相似度。
///
/// 手机上保存的 Chinese-CLIP 向量：512 维、L2 归一化、float16、小端 BLOB（约 1KB/张）。
/// 因为已归一化，余弦相似度 = 点积；读取时仍做一次除以模长的保护，避免 fp16 量化带来的微小偏差。
///
/// dart:typed_data 没有 half-float，所以这里手写 IEEE 754 binary16 的转换（舍入到最近偶数）。
Float32List decodeVector(dynamic blob, int expectedDim) {
  final Uint8List bytes;
  if (blob is Uint8List) {
    bytes = blob;
  } else if (blob is List) {
    bytes = Uint8List.fromList(blob.cast<int>());
  } else {
    throw ArgumentError('vector blob has unexpected type ${blob.runtimeType}');
  }
  if (bytes.lengthInBytes != expectedDim * 2) {
    throw FormatException('vector length ${bytes.lengthInBytes} != ${expectedDim * 2}');
  }
  final data = ByteData.sublistView(bytes);
  final out = Float32List(expectedDim);
  for (var i = 0; i < expectedDim; i++) {
    out[i] = halfToFloat(data.getUint16(i * 2, Endian.little));
  }
  return out;
}

Uint8List encodeVector(List<double> vector) {
  final data = ByteData(vector.length * 2);
  for (var i = 0; i < vector.length; i++) {
    data.setUint16(i * 2, floatToHalf(vector[i]), Endian.little);
  }
  return data.buffer.asUint8List();
}

/// 同一块 4 字节内存的两种视图：写入 float32，读出位模式（或反之）。主机字节序，两端一致。
final _u32 = Uint32List(1);
final _f32 = Float32List.view(_u32.buffer);

/// double → IEEE 754 binary16 位模式（先转成 float32 再舍入，与 PyTorch `.half()` 一致）。
int floatToHalf(double value) {
  if (value.isNaN) return 0x7e00;
  _f32[0] = value;
  final x = _u32[0];
  final sign = (x >> 16) & 0x8000;
  var exp = ((x >> 23) & 0xff) - 127 + 15;
  var mant = x & 0x007fffff;
  if (exp <= 0) {
    if (exp < -10) return sign; // 下溢为 ±0
    mant |= 0x00800000;
    final shift = 14 - exp;
    final keep = sign | (mant >> shift);
    final rem = mant & ((1 << shift) - 1);
    final half = 1 << (shift - 1);
    // round to nearest even
    if (rem > half || (rem == half && (keep & 1) == 1)) return keep + 1;
    return keep;
  }
  if (exp >= 31) return sign | 0x7c00; // 溢出为 ±inf
  var out = sign | (exp << 10) | (mant >> 13);
  if ((mant & 0x1000) != 0 && ((mant & 0x1fff) != 0x1000 || (out & 1) == 1)) out++;
  return out;
}

/// IEEE 754 binary16 位模式 → double。
double halfToFloat(int h) {
  final sign = (h & 0x8000) << 16;
  final exp = (h >> 10) & 0x1f;
  final mant = h & 0x3ff;
  int out;
  if (exp == 0) {
    if (mant == 0) {
      out = sign;
    } else {
      var e = -1;
      var m = mant;
      do {
        e++;
        m <<= 1;
      } while ((m & 0x400) == 0);
      out = sign | ((127 - 15 - e) << 23) | ((m & 0x3ff) << 13);
    }
  } else if (exp == 31) {
    out = sign | 0x7f800000 | (mant << 13);
  } else {
    out = sign | ((exp - 15 + 127) << 23) | (mant << 13);
  }
  _u32[0] = out;
  return _f32[0];
}

Float32List toFloat32(List<double> v) => Float32List.fromList(v);

double norm(Float32List v) {
  var s = 0.0;
  for (final x in v) {
    s += x * x;
  }
  return math.sqrt(s);
}

Float32List l2Normalize(List<double> v) {
  final out = Float32List.fromList(v);
  final n = norm(out);
  if (n > 0) {
    for (var i = 0; i < out.length; i++) {
      out[i] = out[i] / n;
    }
  }
  return out;
}

/// 余弦相似度；两者都归一化时等价于点积。
double cosine(Float32List a, Float32List b) {
  if (a.length != b.length) return 0;
  var dot = 0.0;
  var na = 0.0;
  var nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (math.sqrt(na) * math.sqrt(nb));
}
