/// SQLite 列名常量。单独放一个文件是为了让 `MediaItem`（模型层）不必依赖 `AmberDatabase`。
abstract final class Schema {
  static const tableMedia = 'media';
  static const tableObjects = 'objects';
  static const tableOcr = 'ocr';
  static const tableEmbeddings = 'embeddings';

  static const colId = 'id';
  static const colType = 'type';
  static const colUri = 'uri';
  static const colSource = 'source';
  static const colOriginalName = 'original_name';
  static const colMimeType = 'mime_type';
  static const colSizeBytes = 'size_bytes';
  static const colThumbPath = 'thumb_path';
  static const colTakenAt = 'taken_at';
  static const colImportedAt = 'imported_at';
  static const colWidth = 'width';
  static const colHeight = 'height';
  static const colSha256 = 'sha256';
  static const colYoloStatus = 'yolo_status';
  static const colOcrStatus = 'ocr_status';
  static const colEmbedStatus = 'embed_status';
  static const colOriginalAvailable = 'original_available';
  static const colError = 'error';
}
