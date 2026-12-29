import '../db/schema.dart';

/// 单个处理阶段的状态。
enum StageStatus {
  pending('pending'),
  running('running'),
  done('done'),
  error('error'),
  skipped('skipped');

  const StageStatus(this.code);

  /// 存进 SQLite 的字符串。
  final String code;

  static StageStatus fromCode(String? code) {
    for (final s in StageStatus.values) {
      if (s.code == code) return s;
    }
    return StageStatus.pending;
  }
}

/// 一张已添加进琥珀的照片。注意：[uri] 是 content:// 引用，不是文件路径。
class MediaItem {
  const MediaItem({
    required this.id,
    required this.uri,
    required this.source,
    required this.thumbPath,
    required this.importedAt,
    this.type = 'image',
    this.originalName,
    this.mimeType,
    this.sizeBytes,
    this.takenAt,
    this.width,
    this.height,
    this.sha256,
    this.yoloStatus = StageStatus.pending,
    this.ocrStatus = StageStatus.pending,
    this.embedStatus = StageStatus.pending,
    this.originalAvailable = true,
    this.error,
    this.labels = const [],
    this.ocrText,
  });

  final String id;
  final String type;
  final String uri;
  final String source; // photo_picker | saf
  final String? originalName;
  final String? mimeType;
  final int? sizeBytes;
  final String thumbPath;
  final int? takenAt; // epoch ms，EXIF 优先
  final int importedAt;
  final int? width;
  final int? height;
  final String? sha256;
  final StageStatus yoloStatus;
  final StageStatus ocrStatus;
  final StageStatus embedStatus;
  final bool originalAvailable;
  final String? error;

  /// 非数据库列：查询时附带
  final List<String> labels;
  final String? ocrText;

  bool get isFullyIndexed =>
      yoloStatus == StageStatus.done &&
      ocrStatus == StageStatus.done &&
      embedStatus == StageStatus.done;

  bool get needsLocalWork =>
      yoloStatus == StageStatus.pending ||
      yoloStatus == StageStatus.error ||
      ocrStatus == StageStatus.pending ||
      ocrStatus == StageStatus.error;

  bool get needsEmbedding =>
      embedStatus == StageStatus.pending || embedStatus == StageStatus.error;

  static MediaItem fromMap(Map<String, Object?> m) {
    return MediaItem(
      id: m[Schema.colId]! as String,
      type: (m[Schema.colType] as String?) ?? 'image',
      uri: m[Schema.colUri]! as String,
      source: m[Schema.colSource]! as String,
      originalName: m[Schema.colOriginalName] as String?,
      mimeType: m[Schema.colMimeType] as String?,
      sizeBytes: (m[Schema.colSizeBytes] as num?)?.toInt(),
      thumbPath: m[Schema.colThumbPath]! as String,
      takenAt: (m[Schema.colTakenAt] as num?)?.toInt(),
      importedAt: (m[Schema.colImportedAt] as num?)?.toInt() ?? 0,
      width: (m[Schema.colWidth] as num?)?.toInt(),
      height: (m[Schema.colHeight] as num?)?.toInt(),
      sha256: m[Schema.colSha256] as String?,
      yoloStatus: StageStatus.fromCode(m[Schema.colYoloStatus] as String?),
      ocrStatus: StageStatus.fromCode(m[Schema.colOcrStatus] as String?),
      embedStatus: StageStatus.fromCode(m[Schema.colEmbedStatus] as String?),
      originalAvailable: ((m[Schema.colOriginalAvailable] as num?)?.toInt() ?? 1) == 1,
      error: m[Schema.colError] as String?,
      labels: const [],
      ocrText: null,
    );
  }

  /// 写入数据库用的列（不含 labels / ocrText）。
  Map<String, Object?> toColumnMap() => {
        Schema.colId: id,
        Schema.colType: type,
        Schema.colUri: uri,
        Schema.colSource: source,
        Schema.colOriginalName: originalName,
        Schema.colMimeType: mimeType,
        Schema.colSizeBytes: sizeBytes,
        Schema.colThumbPath: thumbPath,
        Schema.colTakenAt: takenAt,
        Schema.colImportedAt: importedAt,
        Schema.colWidth: width,
        Schema.colHeight: height,
        Schema.colSha256: sha256,
        Schema.colYoloStatus: yoloStatus.code,
        Schema.colOcrStatus: ocrStatus.code,
        Schema.colEmbedStatus: embedStatus.code,
        Schema.colOriginalAvailable: originalAvailable ? 1 : 0,
        Schema.colError: error,
      };

  MediaItem copyWith({
    StageStatus? yoloStatus,
    StageStatus? ocrStatus,
    StageStatus? embedStatus,
    bool? originalAvailable,
    String? error,
    List<String>? labels,
    String? ocrText,
    bool clearError = false,
    int? width,
    int? height,
    String? sha256,
  }) {
    return MediaItem(
      id: id,
      type: type,
      uri: uri,
      source: source,
      originalName: originalName,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      thumbPath: thumbPath,
      takenAt: takenAt,
      importedAt: importedAt,
      width: width ?? this.width,
      height: height ?? this.height,
      sha256: sha256 ?? this.sha256,
      yoloStatus: yoloStatus ?? this.yoloStatus,
      ocrStatus: ocrStatus ?? this.ocrStatus,
      embedStatus: embedStatus ?? this.embedStatus,
      originalAvailable: originalAvailable ?? this.originalAvailable,
      error: clearError ? null : (error ?? this.error),
      labels: labels ?? this.labels,
      ocrText: ocrText ?? this.ocrText,
    );
  }
}
