import 'dart:developer' as dev;
import 'dart:async';
import 'dart:typed_data';

import 'package:ultralytics_yolo/ultralytics_yolo.dart';
// YOLOModelManager 不在伞文件里导出，需要单独 import
// ignore: unused_import
import 'package:ultralytics_yolo/core/yolo_model_manager.dart' show YOLOModelManager;

class Detection {
  const Detection(this.label, this.confidence);
  final String label; // COCO 英文标签，如 cat
  final double confidence;
}

class YoloException implements Exception {
  YoloException(this.message);
  final String message;
  @override
  String toString() => 'YoloException: $message';
}

/// 端上 YOLO26n 物体检测（ultralytics_yolo 插件，LiteRT int8 模型）。
///
/// 官方模型 id `yolo26n` 首次联网自动下载并缓存，之后完全离线。
class YoloService {
  /// [useGpu] 默认 false：ultralytics_yolo 的 predictSingleImage 在平台主线程同步推理，
  /// 而 Flutter 3.50 的 Dart UI isolate 也跑在主线程——GPU delegate 一旦卡住（模拟器 / 部分
  /// 机型的 OpenGL 驱动），整个 App ANR 且无法被打断。CPU 跑 640px 的 nano 模型只要几十毫秒。
  YoloService({this.modelId = 'yolo26n', this.useGpu = false});

  final String modelId; // 官方模型 id：yolo26n / yolo26s ...（COCO 80 类）
  final bool useGpu;

  YOLO? _yolo;
  Future<void>? _loading;

  bool get isReady => _yolo?.isInitialized ?? false;

  /// 首次下载模型的进度（0..1）。
  Stream<double> get downloadProgress => YOLOModelManager.downloadProgress
      .where((p) => p.modelId == modelId)
      .map((p) => p.fraction);

  /// 加载模型（幂等、并发安全）。失败抛 [YoloException]。
  Future<void> ensureLoaded() {
    if (_yolo != null && _yolo!.isInitialized) return Future.value();
    final inFlight = _loading;
    if (inFlight != null) return inFlight;
    final fut = _load();
    _loading = fut;
    return fut.whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    try {
      final yolo = _yolo ??= YOLO(modelPath: modelId, task: YOLOTask.detect, useGpu: useGpu);
      final ok = await yolo.loadModel();
      if (!ok) throw YoloException('model load returned false (disposed or canceled)');
    } on YoloException catch (e) {
      if (useGpu) return _retryOnCpu(e.message);
      throw YoloException(e.message);
    } on Exception catch (e) {
      if (useGpu) return _retryOnCpu(e.toString());
      throw YoloException(e.toString());
    }
  }

  /// GPU delegate 在模拟器 / 部分机型上不可用：换 CPU 再试一次。
  Future<void> _retryOnCpu(String reason) async {
    dev.log('YOLO GPU delegate unavailable ($reason), retrying on CPU', name: 'amber.yolo');
    try {
      await _yolo?.dispose();
    } on Exception {
      // ignore
    }
    _yolo = null;
    final yolo = YOLO(modelPath: modelId, task: YOLOTask.detect, useGpu: false);
    _yolo = yolo;
    try {
      final ok = await yolo.loadModel();
      if (!ok) throw YoloException('model load returned false (CPU)');
    } on YoloException catch (e) {
      throw YoloException('${e.message}（GPU 不可用：$reason）');
    } on Exception catch (e) {
      throw YoloException('$e（GPU 不可用：$reason）');
    }
  }

  /// 对一张 JPEG/PNG 字节做检测，返回过滤后的 (label, confidence) 列表。
  Future<List<Detection>> detect(Uint8List imageBytes, {double confidenceThreshold = 0.35}) async {
    if (imageBytes.isEmpty) throw YoloException('empty image bytes');
    await ensureLoaded();
    final Map<String, dynamic> result;
    try {
      result = await _yolo!.predict(
        imageBytes,
        confidenceThreshold: confidenceThreshold,
        iouThreshold: 0.5,
      );
    } on YOLOException catch (e) {
      throw YoloException(e.message);
    }
    final raw = result['detections'];
    final out = <Detection>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final name = (e['className'] ?? e['class']) as String?;
        final conf = (e['confidence'] as num?)?.toDouble();
        if (name != null && conf != null) out.add(Detection(name, conf));
      }
    }
    return out;
  }

  /// 每个标签只保留最高置信度（objects 表主键是 (media_id, label)）。
  static Map<String, double> bestPerLabel(Iterable<Detection> dets) {
    final out = <String, double>{};
    for (final d in dets) {
      final prev = out[d.label];
      if (prev == null || d.confidence > prev) out[d.label] = d.confidence;
    }
    return out;
  }

  Future<void> dispose() async {
    await _yolo?.dispose();
    _yolo = null;
  }
}
