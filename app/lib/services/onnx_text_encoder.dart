import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/bert_tokenizer.dart';
import 'diag_log.dart';
import 'pc_client.dart';

/// 查询模板——必须与 server/clip_service.py 的 `TEXT_TEMPLATES` 一致。
const kTextTemplates = ['{q}', '一张{q}的图片'];

/// 中性提示词——必须与 server/clip_service.py 的 `NEUTRAL_PROMPTS` 一致（顺序无所谓，取平均）。
const kNeutralPrompts = ['一张照片', '一张图片', '一个图标', '一张截图', '随便什么东西', '图片'];

/// 三个上机版本（见 server/export_text_encoder.py）：fp16 精确但吃内存；hybrid 注意力 int8 + FFN fp32；int8 全量化最省。
const kOnnxModels = ['text_encoder.fp16.onnx', 'text_encoder.hybrid.onnx', 'text_encoder.int8.onnx'];

/// 已下载模型的元信息（和模型文件放一起的 `<name>.meta.json`）。
class OnnxMeta {
  const OnnxMeta({required this.sha256, required this.size, this.clipModel});
  factory OnnxMeta.fromJson(Map<String, dynamic> j) =>
      OnnxMeta(sha256: j['sha256'] as String, size: (j['size'] as num?)?.toInt() ?? 0, clipModel: j['clip_model'] as String?);
  final String sha256;
  final int size;
  final String? clipModel;
  Map<String, dynamic> toJson() => {'sha256': sha256, 'size': size, 'clip_model': clipModel};
}

/// 端上 Chinese-CLIP 文字编码器（M4 离线语义 spike）。
///
/// 词表随 App 打包（assets/models/text_tokenizer.json）；模型文件放在
/// `<应用支持目录>/models/`，第一次从 PC 下载（`/model/file/<name>`，按 sha256 校验）。
/// 推理走 `amber/onnx` 平台通道（Android: AmberOnnxPlugin + onnxruntime-android）。
/// 输出向量 L2 归一化后与 PC 算的图像向量做点积，和走 PC 的路径完全一样。
class OnnxTextEncoder {
  OnnxTextEncoder(this.modelsDir, {MethodChannel? channel})
      : _ch = channel ?? const MethodChannel('amber/onnx');

  final Directory modelsDir;
  final MethodChannel _ch;

  BertWordPieceTokenizer? _tok;
  bool _loaded = false;
  int loadMs = 0;
  int dim = 0;
  String? loadedName;

  /// 端上算的中性词向量（和模型绑定，加载后算一次）。
  List<Float32List> _neutral = const [];

  bool get isLoaded => _loaded;
  bool get hasTokenizer => _tok != null;

  /// 读词表；模型加载前必须调用一次。
  Future<void> init() async {
    if (_tok != null) return;
    final json = jsonDecode(await rootBundle.loadString('assets/models/text_tokenizer.json')) as Map<String, dynamic>;
    _tok = BertWordPieceTokenizer.fromJson(json);
    // 上次已经加载过（进程还活着）→ 问一下平台层
    final st = await _ch.invokeMethod<Map<dynamic, dynamic>>('status');
    if (st != null && st['loaded'] == true) {
      _loaded = true;
      loadMs = (st['loadMs'] as num?)?.toInt() ?? 0;
    }
  }

  File modelFile(String name) => File(p.join(modelsDir.path, name));
  File metaFile(String name) => File(p.join(modelsDir.path, '$name.meta.json'));

  /// 本地已有且校验通过的模型；没有返回 null。
  Future<({String name, OnnxMeta meta})?> localModel([String? prefer]) async {
    for (final name in [?prefer, ...kOnnxModels]) {
      final f = modelFile(name);
      final m = metaFile(name);
      if (await f.exists() && await m.exists()) {
        try {
          return (name: name, meta: OnnxMeta.fromJson(jsonDecode(await m.readAsString()) as Map<String, dynamic>));
        } on FormatException {
          // 元信息坏了当没下载
        }
      }
    }
    return null;
  }

  /// 从 PC 下载模型：先写 `.part`，sha256 对得上才改名；返回元信息。
  Future<OnnxMeta> download(PcClient client, String name, {void Function(int received, int total)? onProgress}) async {
    await modelsDir.create(recursive: true);
    final part = File('${modelFile(name).path}.part');
    final sink = part.openWrite();
    final String headerSha;
    try {
      headerSha = await client.downloadModelFile(name, sink, onProgress: onProgress);
    } finally {
      await sink.close();
    }
    final bytes = await part.readAsBytes();
    final sha = sha256.convert(bytes).toString();
    if (headerSha.isNotEmpty && headerSha != sha) {
      await part.delete();
      throw StateError('下载的模型校验失败（sha256 不一致），请重试');
    }
    await part.rename(modelFile(name).path);
    final meta = OnnxMeta(sha256: sha, size: bytes.length, clipModel: await _clipModelOf(client, name));
    await metaFile(name).writeAsString(jsonEncode(meta.toJson()));
    return meta;
  }

  Future<String?> _clipModelOf(PcClient client, String name) async {
    try {
      for (final f in await client.modelFiles()) {
        if (f.name == name) return f.clipModel;
      }
    } on PcException {
      // 列表拿不到也不影响使用
    }
    return null;
  }

  /// 加载模型到内存（约 1–3 s）；重复调用会先卸载。
  Future<void> load([String? prefer]) async {
    await init();
    final local = await localModel(prefer);
    if (local == null) throw StateError('模型还没下载');
    final before = await pssKb();
    try {
      final r = await _ch.invokeMethod<Map<dynamic, dynamic>>('loadModel', {'path': modelFile(local.name).path});
      loadMs = (r?['loadMs'] as num?)?.toInt() ?? 0;
      dim = (r?['dim'] as num?)?.toInt() ?? 0;
    } catch (e, st) {
      DiagLog.error('onnx', '加载 ${local.name} 失败', e, st);
      rethrow;
    }
    loadedName = local.name;
    _loaded = true;
    _neutral = [for (final t in kNeutralPrompts) await embedNormalized(t)];
    pssDeltaKb = (await pssKb()) - before;
    DiagLog.info('onnx', '已加载 ${local.name}：dim $dim，加载 $loadMs ms，内存 +${(pssDeltaKb! / 1024).round()} MB');
  }

  /// 加载模型（含 6 条中性词预热）后进程多占的内存，KB；没加载过为 null。
  int? pssDeltaKb;

  Future<int> pssKb() async {
    final m = await _ch.invokeMethod<Map<dynamic, dynamic>>('memory');
    return (m?['totalPssKb'] as num?)?.toInt() ?? 0;
  }

  Future<void> unload() async {
    if (!_loaded) return;
    await _ch.invokeMethod<void>('unload');
    _loaded = false;
    _neutral = const [];
    loadedName = null;
  }

  /// 删除本地模型文件（先卸载）。
  Future<void> delete(String name) async {
    if (loadedName == name) await unload();
    await _deleteIfPresent(modelFile(name));
    await _deleteIfPresent(metaFile(name));
  }

  static Future<void> _deleteIfPresent(File f) async {
    if (await f.exists()) await f.delete();
  }

  /// 单条文本 → 归一化向量（512 维）。
  Future<Float32List> embedNormalized(String text) async {
    final tok = _tok;
    if (!_loaded || tok == null) throw StateError('模型未加载');
    final ids = tok.encode(text);
    final raw = await _ch.invokeListMethod<double>('embedText', {
      'inputIds': ids,
      'mask': List<int>.filled(ids.length, 1),
    });
    if (raw == null || raw.isEmpty) throw StateError('平台通道没有返回向量');
    final v = Float32List.fromList(raw);
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    final inv = 1 / (math.sqrt(norm) + 1e-12);
    for (var i = 0; i < v.length; i++) {
      v[i] *= inv;
    }
    return v;
  }

  /// 一个词套全部模板 → 一组归一化向量（和 PC 路径的 `embedTextEnsemble` 对应）。
  Future<List<Float32List>> embedTemplates(String term) async =>
      [for (final t in kTextTemplates) await embedNormalized(t.replaceAll('{q}', term))];

  List<Float32List> get neutralVectors => _neutral;

  /// 把一批文本编成向量（给对齐 / 延迟测试用）。
  Future<List<Float32List>> embedAll(List<String> texts) async => [for (final t in texts) await embedNormalized(t)];
}
