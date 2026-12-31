import 'dart:io';

import 'package:flutter/services.dart';

import 'diag_log.dart';

/// 系统选择器返回的一张照片引用（不是文件！）。
class PickedRef {
  const PickedRef({
    required this.uri,
    required this.source,
    this.name,
    this.mime,
    this.size,
    this.persistable = false,
    this.modifiedMs,
  });

  /// content://... 原图引用
  final String uri;

  /// photo_picker | saf | folder
  final String source;
  final String? name;
  final String? mime;
  final int? size;

  /// SAF 模式下已成功 takePersistableUriPermission；folder 模式下权限来自整棵树，不用逐个持久化
  final bool persistable;

  /// 文件修改时间（文件夹导入时有）；没有 EXIF 时作为拍摄时间的兜底
  final int? modifiedMs;

  static PickedRef fromMap(Map<Object?, Object?> m) => PickedRef(
        uri: m['uri']! as String,
        source: (m['source'] as String?) ?? 'saf',
        name: m['name'] as String?,
        mime: m['mime'] as String?,
        size: (m['size'] as num?)?.toInt(),
        persistable: m['persistable'] == true,
        modifiedMs: (m['modifiedMs'] as num?)?.toInt(),
      );
}

/// 已导入的文件夹（相册分类）：整棵树只占 1 条持久授权，之后可重新扫描。
class FolderRef {
  const FolderRef({required this.uri, required this.name, required this.addedAt});
  final String uri;
  final String name;
  final int addedAt;

  /// 该文件夹下条目的 URI 前缀：`content://…/tree/<id>/document/<docId>`
  String get documentPrefix => '$uri/document/';

  Map<String, Object?> toJson() => {'uri': uri, 'name': name, 'addedAt': addedAt};
  static FolderRef fromJson(Map<Object?, Object?> m) =>
      FolderRef(uri: m['uri']! as String, name: (m['name'] as String?) ?? '文件夹', addedAt: (m['addedAt'] as num?)?.toInt() ?? 0);
}

/// 文件夹扫描结果。
class FolderListing {
  const FolderListing({required this.files, this.dirs = 0, this.truncated = false});
  final List<PickedRef> files;
  final int dirs;
  final bool truncated;
}

/// 分享用的临时文件（已复制到 cache，可直接给其它 App 读）。
class ShareFile {
  const ShareFile({required this.path, required this.mime, required this.size, required this.compressed});
  final String path;
  final String mime;
  final int size;

  /// HEIC / 超过 10 MB 的被转成了 ≤ 4096px 的 JPEG
  final bool compressed;
}

/// 只读图片头信息 + EXIF 时间，不解码像素。
class ProbeResult {
  const ProbeResult({
    this.width,
    this.height,
    this.mime,
    this.size,
    this.takenAtMs,
    this.orientation,
    this.error,
  });

  final int? width;
  final int? height;
  final String? mime;
  final int? size;
  final int? takenAtMs;
  final int? orientation;
  final String? error;

  bool get ok => error == null && width != null && height != null;

  static ProbeResult fromMap(Map<Object?, Object?> m) => ProbeResult(
        width: (m['width'] as num?)?.toInt(),
        height: (m['height'] as num?)?.toInt(),
        mime: m['mime'] as String?,
        size: (m['size'] as num?)?.toInt(),
        takenAtMs: (m['takenAtMs'] as num?)?.toInt(),
        orientation: (m['orientation'] as num?)?.toInt(),
        error: m['error'] as String?,
      );
}

class DecodeResult {
  const DecodeResult({required this.path, required this.width, required this.height});
  final String path;
  final int width;
  final int height;
}

class MediaChannelException implements Exception {
  MediaChannelException(this.code, this.message);
  final String code;
  final String message;

  factory MediaChannelException.fromPlatform(PlatformException e) {
    DiagLog.warn('media', '${e.code}: ${e.message ?? 'platform error'}');
    return MediaChannelException(e.code, e.message ?? 'platform error');
  }

  @override
  String toString() => 'MediaChannelException($code): $message';
}

/// 与 Android 原生层（AmberMediaPlugin.kt）对话的唯一入口。
///
/// 所有方法接受/返回 content URI 字符串；只有缩略图/临时文件落在 App 私有目录。
class MediaChannel {
  MediaChannel([MethodChannel? channel]) : _ch = channel ?? const MethodChannel('amber/media');

  final MethodChannel _ch;

  /// 打开系统选择器多选照片。
  ///
  /// [useSaf]=false：Android 13+ 用系统 Photo Picker（ACTION_PICK_IMAGES），
  /// 更旧系统自动退回 SAF。返回空列表表示用户取消。
  Future<List<PickedRef>> pickImages({bool useSaf = false, int max = 100}) async {
    try {
      final res = await _ch.invokeMethod<List<Object?>?>('pickImages', {
        'mode': useSaf ? 'saf' : 'photo_picker',
        'max': max,
      });
      if (res == null) return const [];
      return res.map((e) => PickedRef.fromMap(e as Map)).toList();
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  Future<ProbeResult> probe(String uri) async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>?>('probe', {'uri': uri});
      return ProbeResult.fromMap(m ?? const {});
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 生成 ≤[maxEdge] 的 JPEG 到 [outPath]（应用 EXIF 方向）。返回实际尺寸。
  Future<DecodeResult> makeThumbnail(String uri, String outPath, {int maxEdge = 640, int quality = 85}) async {
    return _decode('makeThumbnail', uri, outPath, maxEdge, quality);
  }

  /// 把原图降采样到 ≤[maxEdge] 的 JPEG（用于 OCR 的一次性临时文件）。
  Future<DecodeResult> decodeSampled(String uri, String outPath, {int maxEdge = 2048, int quality = 90}) async {
    return _decode('decodeSampled', uri, outPath, maxEdge, quality);
  }

  Future<DecodeResult> _decode(String method, String uri, String outPath, int maxEdge, int quality) async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>?>(method, {
        'uri': uri,
        'outPath': outPath,
        'maxEdge': maxEdge,
        'quality': quality,
      });
      if (m == null || m['error'] != null) {
        throw MediaChannelException('decode_failed', (m?['error'] as String?) ?? 'decode returned nothing');
      }
      return DecodeResult(
        path: outPath,
        width: (m['width'] as num).toInt(),
        height: (m['height'] as num).toInt(),
      );
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 流式计算原图 SHA-256（不把字节传进 Dart）。失败返回 null。
  Future<String?> sha256(String uri) async {
    try {
      return await _ch.invokeMethod<String?>('sha256', {'uri': uri});
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 原图此刻是否仍可读（被删除/移动/云相册未下载/权限撤销都算不可读）。
  Future<bool> isReadable(String uri) async {
    try {
      return await _ch.invokeMethod<bool?>('isReadable', {'uri': uri}) ?? false;
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 释放某条 URI 的持久权限（删除条目时调用）。
  Future<void> releasePermission(String uri) async {
    try {
      await _ch.invokeMethod<void>('releasePermission', {'uri': uri});
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 系统对每个 App 的持久 URI 授权上限（Android 14：512，超出静默淘汰最旧的）。
  static const int persistedGrantLimit = 512;

  /// 当前已持有的持久授权数（用来在设置页提示接近上限）。
  Future<int> persistedCount() async {
    try {
      return await _ch.invokeMethod<int?>('persistedCount') ?? 0;
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  // ---------------------------------------------------------------- folder ----
  /// 让用户选一个文件夹（相册分类）。取消返回 null。
  Future<FolderRef?> pickFolder() async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>?>('pickFolder');
      if (m == null) return null;
      return FolderRef(
        uri: m['uri']! as String,
        name: (m['name'] as String?) ?? '文件夹',
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 递归列出文件夹下所有图片（含子目录）。
  Future<FolderListing> listFolder(String treeUri) async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>?>('listFolder', {'uri': treeUri});
      if (m == null || m['error'] != null) {
        throw MediaChannelException('list_failed', (m?['error'] as String?) ?? 'listing returned nothing');
      }
      final files = <PickedRef>[
        for (final e in (m['files'] as List?) ?? const [])
          PickedRef.fromMap(<Object?, Object?>{...(e as Map<Object?, Object?>), 'source': 'folder', 'persistable': true}),
      ];
      return FolderListing(files: files, dirs: (m['dirs'] as num?)?.toInt() ?? 0, truncated: m['truncated'] == true);
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  // ---------------------------------------------------------------- share ----
  /// 把原图准备成可分享文件（复制到 cache；HEIC / >10 MB 转 JPEG）。
  Future<ShareFile> prepareShare(String uri, String? name) async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>?>('prepareShare', {'uri': uri, 'name': name});
      if (m == null || m['error'] != null) {
        throw MediaChannelException('share_prepare_failed', (m?['error'] as String?) ?? 'prepare returned nothing');
      }
      return ShareFile(
        path: m['path']! as String,
        mime: (m['mime'] as String?) ?? 'image/jpeg',
        size: (m['size'] as num?)?.toInt() ?? 0,
        compressed: m['compressed'] == true,
      );
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  /// 弹出系统分享；[toWeChat] 时直奔微信（没装则退回系统分享面板）。
  Future<void> shareImage(String path, String mime, {bool toWeChat = false}) async {
    try {
      await _ch.invokeMethod<bool?>('shareImage', {'path': path, 'mime': mime, 'target': toWeChat ? 'wechat' : 'chooser'});
    } on PlatformException catch (e) {
      throw MediaChannelException.fromPlatform(e);
    }
  }

  // ---------------------------------------------------------------- dirs ----
  /// App 私有缩略图目录：`<appSupport>/library/thumbs/`
  static Future<Directory> thumbsDir(Directory appSupport) async {
    final d = Directory('${appSupport.path}${Platform.pathSeparator}library${Platform.pathSeparator}thumbs');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// 一次性缓存目录：`<cache>/amber-tmp/`（每次启动清空）
  static Future<Directory> tempDir(Directory cache) async {
    final d = Directory('${cache.path}${Platform.pathSeparator}amber-tmp');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// 清空一次性缓存（方案要求：处理结束 / 启动时清理，不把 cache 当图库）。
  static Future<void> clearTempDir(Directory cache) async {
    // 旧版本把详情大图写在 cache 根目录（view_<uuid>.jpg），进程被杀时会残留；一并清掉
    await for (final e in cache.list()) {
      final name = e.path.split(Platform.pathSeparator).last;
      if (e is File && (name.startsWith('view_') || name.startsWith('ocr_'))) {
        try {
          e.deleteSync();
        } on FileSystemException {
          // 下次再清
        }
      }
    }
    final d = Directory('${cache.path}${Platform.pathSeparator}amber-tmp');
    if (!d.existsSync()) return;
    await for (final e in d.list()) {
      try {
        e.deleteSync(recursive: true);
      } on FileSystemException {
        // 下次再清
      }
    }
  }
}
