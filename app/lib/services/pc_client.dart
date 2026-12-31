import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOSink;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'diag_log.dart';

class PcHealth {
  const PcHealth({
    required this.status,
    required this.model,
    required this.dim,
    required this.device,
    required this.loaded,
    this.torch,
    this.cuda,
    this.error,
  });

  final String status; // ok | loading | error
  final String model; // 如 chinese-clip-vit-base-patch16
  final int dim;
  final String device;
  final bool loaded;
  final String? torch;
  final String? cuda;
  final String? error; // 模型加载失败时的原因

  bool get ok => status == 'ok' && loaded;
  bool get hasError => status == 'error' || (error != null && !loaded);

  /// 未就绪时给用户看的一句话。
  String get notReadyMessage {
    if (hasError) return 'PC 上的模型加载失败：${error ?? '未知原因'}（看 server 窗口的日志）';
    return 'PC 上的模型还在加载，请稍后再试。';
  }

  factory PcHealth.fromJson(Map<String, dynamic> j) => PcHealth(
        status: (j['status'] as String?) ?? 'unknown',
        model: (j['model'] as String?) ?? '',
        dim: (j['dim'] as num?)?.toInt() ?? 0,
        device: (j['device'] as String?) ?? 'unknown',
        loaded: j['loaded'] == true,
        torch: j['torch'] as String?,
        cuda: j['cuda'] as String?,
        error: j['error'] as String?,
      );
}

/// 和 PC 通信出错的统一类型。code: unreachable / timeout / unauthorized / server_* / bad_* / protocol
class PcException implements Exception {
  PcException(this.code, this.message, {this.statusCode}) {
    // 所有 PC 通信错误都在这里诞生，顺手记一笔，设置页可复制
    DiagLog.warn('pc', toString());
  }
  final String code;
  final String message;
  final int? statusCode;

  bool get isUnauthorized => statusCode == 401 || code == 'unauthorized';
  bool get isUnreachable => code == 'unreachable' || code == 'timeout';

  @override
  String toString() => 'PcException($code, $statusCode): $message';
}

/// 手机 → PC 编码服务（server/app.py）的 HTTP 客户端。
///
/// 只发：512px 缩略图、查询文字。不发原图。PC 不可达时抛 [PcException]，调用方负责降级提示。
class PcClient {
  PcClient(this.baseUrl, this.token, {http.Client? client, this.timeout = const Duration(seconds: 60)})
      : _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _client;
  final Duration timeout;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      };

  Uri _uri(String path) {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final u = Uri.tryParse('$base$path');
    if (u == null || !u.hasScheme) {
      throw PcException('bad_url', 'PC 地址格式不对：$baseUrl（应形如 http://192.168.1.10:8000）');
    }
    return u;
  }

  Future<http.StreamedResponse> _send(http.BaseRequest req) async {
    try {
      return await _client.send(req).timeout(timeout);
    } on TimeoutException {
      throw PcException('timeout', '连接 PC 超时（${timeout.inSeconds}s）');
    } on http.ClientException catch (e) {
      throw PcException('unreachable', '连不上 PC：${e.message}');
    } on ArgumentError catch (e) {
      throw PcException('bad_url', e.message ?? '地址无效');
    }
  }

  Future<Map<String, dynamic>> _json(http.StreamedResponse res, {Map<String, dynamic>? fallback}) async {
    final body = await res.stream.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(timeout);
    Map<String, dynamic> decoded = const {};
    if (body.isNotEmpty) {
      try {
        final v = jsonDecode(body);
        if (v is Map) decoded = v.cast<String, dynamic>();
      } on FormatException {
        decoded = const {};
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded.isEmpty && fallback != null ? fallback : decoded;
    }
    final err = decoded['error'];
    if (err is Map) {
      throw PcException(
        (err['code'] as String?) ?? 'http_${res.statusCode}',
        (err['message'] as String?) ?? 'HTTP ${res.statusCode}',
        statusCode: res.statusCode,
      );
    }
    throw PcException('http_${res.statusCode}', 'HTTP ${res.statusCode}', statusCode: res.statusCode);
  }

  /// GET /health —— 预热 + 读取模型名/维度/设备。
  Future<PcHealth> health() async {
    final req = http.Request('GET', _uri('/health'))..headers.addAll(_headers);
    final res = await _send(req);
    final j = await _json(res);
    return PcHealth.fromJson(j);
  }

  /// POST /embed/images —— 批量缩略图向量，顺序与输入一致。
  Future<List<List<double>>> embedImages(List<Uint8List> jpegs) async {
    if (jpegs.isEmpty) return const [];
    final req = http.MultipartRequest('POST', _uri('/embed/images'))
      ..headers.addAll(_headers);
    for (var i = 0; i < jpegs.length; i++) {
      req.files.add(http.MultipartFile.fromBytes('files', jpegs[i], filename: 'thumb_$i.jpg'));
    }
    final res = await _send(req);
    final j = await _json(res);
    final vectors = (j['vectors'] as List?)?.cast<List>() ?? const [];
    return vectors.map((v) => v.map((x) => (x as num).toDouble()).toList()).toList();
  }

  /// POST /embed/text —— 中文查询向量（裸查询）。
  Future<List<double>> embedText(String text) async => (await embedTextEnsemble(text)).first;

  /// POST /embed/text —— 同一查询套服务端模板各编一遍（第一个是裸查询），供取最大值。
  /// 旧版服务只返回单个 vector 时，列表里就只有它。
  Future<List<List<double>>> embedTextEnsemble(String text) async {
    final req = http.Request('POST', _uri('/embed/text'))
      ..headers.addAll({..._headers, 'Content-Type': 'application/json; charset=utf-8'})
      ..body = jsonEncode({'text': text});
    final res = await _send(req);
    final j = await _json(res);
    final many = (j['vectors'] as List?)?.cast<List>();
    if (many != null && many.isNotEmpty) {
      return many.map((v) => v.map((x) => (x as num).toDouble()).toList()).toList();
    }
    final v = j['vector'] as List?;
    if (v == null) throw PcException('protocol', 'PC 返回缺少 vector 字段');
    return [v.map((x) => (x as num).toDouble()).toList()];
  }

  /// GET /embed/neutral —— 中性提示词向量（用于扣除每张图的基线相似度）。
  /// 旧版服务没有这个接口时会抛 [PcException]（404/405），调用方按"无校正"处理。
  Future<List<List<double>>> neutralVectors() async {
    final req = http.Request('GET', _uri('/embed/neutral'))..headers.addAll(_headers);
    final res = await _send(req);
    final j = await _json(res);
    final vectors = (j['vectors'] as List?)?.cast<List>() ?? const [];
    return vectors.map((v) => v.map((x) => (x as num).toDouble()).toList()).toList();
  }

  /// GET /model/files —— PC 上已导出的端上文字编码器文件（M4 离线语义）。
  Future<List<PcModelFile>> modelFiles() async {
    final req = http.Request('GET', _uri('/model/files'))..headers.addAll(_headers);
    final res = await _send(req);
    final j = await _json(res);
    final clipModel = j['clip_model'] as String?;
    final files = (j['files'] as List?)?.cast<Map>() ?? const [];
    return [
      for (final f in files.cast<Map<String, dynamic>>())
        PcModelFile(
          name: f['name'] as String,
          size: (f['size'] as num?)?.toInt() ?? 0,
          sha256: f['sha256'] as String? ?? '',
          clipModel: clipModel,
        ),
    ];
  }

  /// GET /model/file/{name} —— 边下边写进 [out]（调用方负责 close）；返回文件 sha256（来自响应头）。
  Future<String> downloadModelFile(String name, IOSink out, {void Function(int received, int total)? onProgress}) async {
    final req = http.Request('GET', _uri('/model/file/$name'))..headers.addAll({..._headers, 'Accept': 'application/octet-stream'});
    final res = await _send(req);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PcException('http_${res.statusCode}', '下载失败：HTTP ${res.statusCode}', statusCode: res.statusCode);
    }
    final total = res.contentLength ?? 0;
    var received = 0;
    await for (final chunk in res.stream.timeout(timeout)) {
      out.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await out.flush();
    return res.headers['x-amber-sha256'] ?? '';
  }

  void close() => _client.close();
}

/// PC 上导出好的端上文字编码器文件（server/export_text_encoder.py 的产物）。
class PcModelFile {
  const PcModelFile({required this.name, required this.size, required this.sha256, this.clipModel});
  final String name;
  final int size;
  final String sha256;
  final String? clipModel; // 导出时对应的 PC Chinese-CLIP 模型名；图像向量必须也是它算的
}
