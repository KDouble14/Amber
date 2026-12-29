import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// 端上中文 OCR（ML Kit，中文模型随 APK 打包，不依赖 Google Play 服务，完全离线）。
///
/// 输入用 `InputImage.fromFilePath`（最稳、在原生线程解码）；文件是导入流水线在 cache 里
/// 生成的一次性降采样图（≤2048px），识别完立即删除，不作为图库内容。
class OcrService {
  TextRecognizer? _recognizer;

  TextRecognizer get _r => _recognizer ??= TextRecognizer(script: TextRecognitionScript.chinese);

  /// 识别一张本地图片文件，返回拼接后的全文（无文字时为空串）。
  Future<String> recognizeFile(String path) async {
    final RecognizedText rt = await _r.processImage(InputImage.fromFilePath(path));
    return rt.text.trim();
  }

  Future<void> dispose() async {
    await _recognizer?.close();
    _recognizer = null;
  }
}
