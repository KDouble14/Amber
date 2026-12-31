import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'media_channel.dart' show FolderRef;

/// 应用设置（shared_preferences）。PC 地址、token、阈值、模型版本等。
class Settings {
  Settings(this._p);

  final SharedPreferences _p;

  static const keyPcBaseUrl = 'pc.base_url';
  static const keyPcToken = 'pc.token';
  static const keyUseSaf = 'picker.use_saf';
  static const keyFolders = 'import.folders';
  static const keyYoloConfidence = 'yolo.confidence';
  static const keyComputeSha256 = 'import.sha256';
  static const keyOcrEnabled = 'index.ocr_enabled';
  static const keySemanticTopN = 'search.semantic_top_n';
  static const keyOnnxSemantic = 'search.onnx_semantic';
  static const keyOnnxModel = 'search.onnx_model';
  static const keyEmbedModel = 'embed.model';
  static const keyLastSyncAt = 'embed.last_sync_at';
  static const keyYoloModel = 'yolo.model';
  static const keyYoloGpu = 'yolo.gpu';
  static const keyOnboardingDone = 'ui.onboarding_done';

  static Future<Settings> load() async => Settings(await SharedPreferences.getInstance());

  // ---- PC ----
  String get pcBaseUrl => (_p.getString(keyPcBaseUrl) ?? '').trim();
  Future<void> setPcBaseUrl(String v) => _p.setString(keyPcBaseUrl, v.trim());

  String get pcToken => (_p.getString(keyPcToken) ?? '').trim();
  Future<void> setPcToken(String v) => _p.setString(keyPcToken, v.trim());

  bool get hasPcConfig => pcBaseUrl.startsWith(RegExp(r'https?://')) && pcToken.isNotEmpty;

  /// 去掉末尾斜杠、拼路径。
  Uri? pcUri([String path = '']) {
    final base = pcBaseUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      return Uri.parse('$base$path');
    } on FormatException {
      return null;
    }
  }

  // ---- 选择器 ----
  bool get useSafPicker => _p.getBool(keyUseSaf) ?? false;
  Future<void> setUseSafPicker(bool v) => _p.setBool(keyUseSaf, v);

  // ---- 已导入的文件夹（相册分类）：JSON 列表 [{uri,name,addedAt}] ----
  List<FolderRef> get folders {
    final raw = _p.getString(keyFolders);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [for (final e in list) FolderRef.fromJson(e as Map<Object?, Object?>)];
    } on FormatException {
      return const [];
    }
  }

  Future<void> setFolders(List<FolderRef> v) =>
      _p.setString(keyFolders, jsonEncode([for (final f in v) f.toJson()]));

  // ---- 索引 ----
  double get yoloConfidence => _p.getDouble(keyYoloConfidence) ?? 0.35;
  Future<void> setYoloConfidence(double v) => _p.setDouble(keyYoloConfidence, v);

  String get yoloModel => _p.getString(keyYoloModel) ?? 'yolo26n';
  Future<void> setYoloModel(String v) => _p.setString(keyYoloModel, v);

  /// YOLO 推理用 GPU（LiteRT OpenGL delegate）。默认关：推理跑在平台主线程上，
  /// GPU delegate 在模拟器 / 部分机型会卡死整个 App；CPU(XNNPACK) 跑 640px 的 YOLO26n 只要几十毫秒。
  bool get yoloUseGpu => _p.getBool(keyYoloGpu) ?? false;
  Future<void> setYoloUseGpu(bool v) => _p.setBool(keyYoloGpu, v);

  bool get computeSha256 => _p.getBool(keyComputeSha256) ?? true;
  Future<void> setComputeSha256(bool v) => _p.setBool(keyComputeSha256, v);

  bool get ocrEnabled => _p.getBool(keyOcrEnabled) ?? true;
  Future<void> setOcrEnabled(bool v) => _p.setBool(keyOcrEnabled, v);

  // ---- 搜索 ----
  int get semanticTopN => _p.getInt(keySemanticTopN) ?? 20;
  Future<void> setSemanticTopN(int v) => _p.setInt(keySemanticTopN, v);

  // ---- 端上语义（M4 实验）：开着时查询向量在手机上算，PC 只负责算图像向量 ----
  bool get onnxSemantic => _p.getBool(keyOnnxSemantic) ?? false;
  Future<void> setOnnxSemantic(bool v) => _p.setBool(keyOnnxSemantic, v);

  /// 偏好的端上模型文件名；混合版 274 MB（注意力 int8 + FFN fp32，对齐 0.997，内存 +480 MB）是默认；
  /// fp16 205 MB 对齐 1.0 但内存 +800 MB；int8 104 MB 对齐仅 0.96，只做对照。
  String get onnxModel => _p.getString(keyOnnxModel) ?? 'text_encoder.hybrid.onnx';
  Future<void> setOnnxModel(String v) => _p.setString(keyOnnxModel, v);

  // ---- embedding 模型版本（必须和 PC /health 的 model 一致）----
  String? get embedModel => _p.getString(keyEmbedModel);
  Future<void> setEmbedModel(String? v) => v == null ? _p.remove(keyEmbedModel) : _p.setString(keyEmbedModel, v);

  int? get lastSyncAt => _p.getInt(keyLastSyncAt);
  Future<void> setLastSyncAt(int? v) => v == null ? _p.remove(keyLastSyncAt) : _p.setInt(keyLastSyncAt, v);

  // ---- UI ----
  bool get onboardingDone => _p.getBool(keyOnboardingDone) ?? false;
  Future<void> setOnboardingDone(bool v) => _p.setBool(keyOnboardingDone, v);
}
