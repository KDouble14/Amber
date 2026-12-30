import 'dart:async';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../models/media_item.dart';
import '../models/search.dart';
import 'schema.dart';

export 'schema.dart';

/// 本地 SQLite：media / objects / ocr / embeddings（schema 见 docs/plan.md §6.3）。
///
/// 注意：media.uri 是 content:// 引用，不是文件路径，不要拿去当 File 用。
class AmberDatabase {
  AmberDatabase._(this._db);

  final Database _db;

  static const _schemaV1 = '''
CREATE TABLE media(
  id TEXT PRIMARY KEY,
  type TEXT NOT NULL DEFAULT 'image',
  uri TEXT NOT NULL,
  source TEXT NOT NULL,
  original_name TEXT,
  mime_type TEXT,
  size_bytes INTEGER,
  thumb_path TEXT NOT NULL,
  taken_at INTEGER,
  imported_at INTEGER NOT NULL,
  width INTEGER,
  height INTEGER,
  sha256 TEXT,
  yolo_status TEXT NOT NULL DEFAULT 'pending',
  ocr_status  TEXT NOT NULL DEFAULT 'pending',
  embed_status TEXT NOT NULL DEFAULT 'pending',
  original_available INTEGER NOT NULL DEFAULT 1,
  error TEXT
);
CREATE INDEX idx_media_taken_at ON media(taken_at);
CREATE INDEX idx_media_imported_at ON media(imported_at);
CREATE INDEX idx_media_original_available ON media(original_available);
CREATE UNIQUE INDEX idx_media_sha256 ON media(sha256) WHERE sha256 IS NOT NULL;
CREATE UNIQUE INDEX idx_media_uri ON media(uri);

CREATE TABLE objects(
  media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  confidence REAL NOT NULL,
  PRIMARY KEY (media_id, label)
);
CREATE INDEX idx_objects_label ON objects(label);

CREATE TABLE ocr(
  media_id TEXT PRIMARY KEY REFERENCES media(id) ON DELETE CASCADE,
  text TEXT NOT NULL,
  lang TEXT
);

CREATE TABLE embeddings(
  media_id TEXT PRIMARY KEY REFERENCES media(id) ON DELETE CASCADE,
  model TEXT NOT NULL,
  dim INTEGER NOT NULL,
  vector BLOB NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_embeddings_model ON embeddings(model);
''';

  static Future<AmberDatabase> open(String path) async {
    final db = await openDatabase(
      path,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        for (final stmt in _schemaV1.split(';')) {
          final s = stmt.trim();
          if (s.isNotEmpty) await db.execute(s);
        }
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // v1 only
      },
    );
    return AmberDatabase._(db);
  }

  Future<void> close() => _db.close();

  // ------------------------------------------------------------- media -------
  Future<void> insertMedia(MediaItem item) async {
    await _db.insert('media', item.toColumnMap(), conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> updateMedia(MediaItem item) async {
    await _db.update('media', item.toColumnMap(), where: '${Schema.colId} = ?', whereArgs: [item.id]);
  }

  Future<void> updateMediaFields(String id, Map<String, Object?> fields) async {
    await _db.update('media', fields, where: '${Schema.colId} = ?', whereArgs: [id]);
  }

  Future<List<MediaItem>> allMedia({int? limit, int? offset}) async {
    final rows = await _db.query(
      'media',
      orderBy: '(taken_at IS NULL) ASC, taken_at DESC, imported_at DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  Future<MediaItem?> mediaById(String id) async {
    final rows = await _db.query('media', where: '${Schema.colId} = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return MediaItem.fromMap(rows.first);
  }

  Future<MediaItem?> findBySha256(String sha) async {
    final rows = await _db.query('media', where: '${Schema.colSha256} = ?', whereArgs: [sha], limit: 1);
    return rows.isEmpty ? null : MediaItem.fromMap(rows.first);
  }

  Future<MediaItem?> findByUri(String uri) async {
    final rows = await _db.query('media', where: '${Schema.colUri} = ?', whereArgs: [uri], limit: 1);
    return rows.isEmpty ? null : MediaItem.fromMap(rows.first);
  }

  /// 需要 YOLO / OCR 本地处理的条目（pending 或 error）。
  Future<List<MediaItem>> pendingLocalWork({int limit = 50}) async {
    final rows = await _db.rawQuery(
      'SELECT * FROM media WHERE yolo_status IN (?,?) OR ocr_status IN (?,?) '
      'ORDER BY imported_at ASC LIMIT ?',
      [StageStatus.pending.code, StageStatus.error.code, StageStatus.pending.code, StageStatus.error.code, limit],
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  /// 把残留在 running 的状态复位成 pending：进程在处理中途被杀（ANR / 用户划掉）时，
  /// 条目会停在 running，而待办查询只取 pending/error，否则永远不会再被处理。
  Future<int> resetStaleRunning() async {
    final batch = _db.batch();
    for (final col in [Schema.colYoloStatus, Schema.colOcrStatus, Schema.colEmbedStatus]) {
      batch.update(
        'media',
        {col: StageStatus.pending.code},
        where: '$col = ?',
        whereArgs: [StageStatus.running.code],
      );
    }
    return (await batch.commit(noResult: true)).length;
  }

  /// 需要 PC 计算 embedding 的条目。
  Future<List<MediaItem>> pendingEmbeddings({int limit = 50}) async {
    final rows = await _db.rawQuery(
      'SELECT * FROM media WHERE embed_status IN (?,?) ORDER BY imported_at ASC LIMIT ?',
      [StageStatus.pending.code, StageStatus.error.code, limit],
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  Future<int> countWhere(String column, String value) async {
    final r = await _db.rawQuery('SELECT COUNT(*) AS c FROM media WHERE $column = ?', [value]);
    return Sqflite.firstIntValue(r) ?? 0;
  }

  Future<int> countAll() async {
    final r = await _db.rawQuery('SELECT COUNT(*) AS c FROM media');
    return Sqflite.firstIntValue(r) ?? 0;
  }

  Future<Map<String, int>> counts() async {
    final rows = await _db.rawQuery(
      'SELECT '
      'SUM(CASE WHEN yolo_status = ? THEN 1 ELSE 0 END) AS yolo_pending, '
      'SUM(CASE WHEN ocr_status = ? THEN 1 ELSE 0 END) AS ocr_pending, '
      'SUM(CASE WHEN embed_status = ? THEN 1 ELSE 0 END) AS embed_pending, '
      'SUM(CASE WHEN original_available = 0 THEN 1 ELSE 0 END) AS unavailable, '
      'COUNT(*) AS total '
      'FROM media',
      [StageStatus.pending.code, StageStatus.pending.code, StageStatus.pending.code],
    );
    final m = rows.first;
    int f(String k) => ((m[k] as num?) ?? 0).toInt();
    return {
      'yolo_pending': f('yolo_pending'),
      'ocr_pending': f('ocr_pending'),
      'embed_pending': f('embed_pending'),
      'unavailable': f('unavailable'),
      'total': f('total'),
    };
  }

  /// 删除条目（只删 App 自己的引用/缩略图/索引，不碰系统相册原图）。
  Future<void> deleteMedia(String id) async {
    await _db.transaction((txn) async {
      await txn.delete('objects', where: 'media_id = ?', whereArgs: [id]);
      await txn.delete('ocr', where: 'media_id = ?', whereArgs: [id]);
      await txn.delete('embeddings', where: 'media_id = ?', whereArgs: [id]);
      await txn.delete('media', where: '${Schema.colId} = ?', whereArgs: [id]);
    });
  }

  /// 清空整个图库（设置页「清空图库」）。
  Future<void> clearAll() async {
    await _db.transaction((txn) async {
      await txn.delete('objects');
      await txn.delete('ocr');
      await txn.delete('embeddings');
      await txn.delete('media');
    });
  }

  // ------------------------------------------------------------ objects ------
  Future<void> replaceObjects(String mediaId, Map<String, double> labelConfidence) async {
    await _db.transaction((txn) async {
      await txn.delete('objects', where: 'media_id = ?', whereArgs: [mediaId]);
      for (final e in labelConfidence.entries) {
        await txn.insert('objects', {
          'media_id': mediaId,
          'label': e.key,
          'confidence': e.value,
        });
      }
    });
  }

  Future<Map<String, List<String>>> labelsFor(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return {};
    final placeholders = List.filled(list.length, '?').join(',');
    final rows = await _db.rawQuery(
      'SELECT media_id, label FROM objects WHERE media_id IN ($placeholders) ORDER BY confidence DESC',
      list,
    );
    final out = <String, List<String>>{};
    for (final r in rows) {
      out.putIfAbsent(r['media_id']! as String, () => []).add(r['label']! as String);
    }
    return out;
  }

  Future<List<Map<String, Object?>>> labelsWithConfidence(String mediaId) async {
    return _db.query('objects', where: 'media_id = ?', whereArgs: [mediaId], orderBy: 'confidence DESC');
  }

  // --------------------------------------------------------------- ocr -------
  Future<void> upsertOcr(String mediaId, String text, [String? lang]) async {
    await _db.insert(
      'ocr',
      {'media_id': mediaId, 'text': text, 'lang': lang},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, String>> ocrTextFor(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return {};
    final placeholders = List.filled(list.length, '?').join(',');
    final rows = await _db.rawQuery('SELECT media_id, text FROM ocr WHERE media_id IN ($placeholders)', list);
    return {for (final r in rows) r['media_id']! as String: r['text']! as String};
  }

  // --------------------------------------------------------- embeddings ------
  Future<void> upsertEmbedding(String mediaId, String model, int dim, Uint8List vector) async {
    await _db.insert(
      'embeddings',
      {
        'media_id': mediaId,
        'model': model,
        'dim': dim,
        'vector': vector,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, Object?>>> embeddingsForModel(String model) async {
    return _db.query('embeddings', columns: ['media_id', 'vector', 'dim'], where: 'model = ?', whereArgs: [model]);
  }

  Future<void> deleteEmbeddingsNotForModel(String model) async {
    await _db.delete('embeddings', where: 'model <> ?', whereArgs: [model]);
  }

  Future<void> clearEmbeddings() async {
    await _db.delete('embeddings');
  }

  /// 把所有条目的 embed_status 置回 pending（重新同步 embedding 用）。
  Future<void> resetEmbedStatus() async {
    await _db.update('media', {Schema.colEmbedStatus: StageStatus.pending.code});
  }

  Future<int> countEmbeddings(String model) async {
    final r = await _db.rawQuery('SELECT COUNT(*) AS c FROM embeddings WHERE model = ?', [model]);
    return Sqflite.firstIntValue(r) ?? 0;
  }

  Future<String?> embeddingModelInUse() async {
    final r = await _db.rawQuery('SELECT model FROM embeddings LIMIT 1');
    return r.isEmpty ? null : r.first['model'] as String?;
  }

  // ------------------------------------------------------------- search ------
  static String escapeLike(String s) => s.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

  Future<List<MediaItem>> searchByLabels(
    List<String> labels, {
    DateRange? range,
    int limit = 200,
  }) async {
    if (labels.isEmpty) return [];
    final placeholders = List.filled(labels.length, '?').join(',');
    final where = StringBuffer('m.id IN (SELECT media_id FROM objects WHERE label IN ($placeholders))');
    final args = <Object?>[...labels];
    _appendDate(where, args, range);
    final rows = await _db.rawQuery(
      'SELECT DISTINCT m.* FROM media m WHERE $where ORDER BY (m.taken_at IS NULL) ASC, m.taken_at DESC LIMIT ?',
      [...args, limit],
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  Future<List<MediaItem>> searchByOcr(
    List<String> keywords, {
    DateRange? range,
    int limit = 200,
  }) async {
    if (keywords.isEmpty) return [];
    final where = StringBuffer('m.id IN (SELECT media_id FROM ocr WHERE ');
    final args = <Object?>[];
    for (var i = 0; i < keywords.length; i++) {
      if (i > 0) where.write(' OR ');
      where.write("text LIKE ? ESCAPE '\\'");
      args.add('%${escapeLike(keywords[i])}%');
    }
    where.write(')');
    _appendDate(where, args, range);
    final rows = await _db.rawQuery(
      'SELECT DISTINCT m.* FROM media m WHERE $where ORDER BY (m.taken_at IS NULL) ASC, m.taken_at DESC LIMIT ?',
      [...args, limit],
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  /// 只按日期筛选（无关键词）。
  Future<List<MediaItem>> searchByDate(DateRange range, {int limit = 500}) async {
    final where = StringBuffer();
    final args = <Object?>[];
    _appendDate(where, args, range);
    if (where.isEmpty) return allMedia(limit: limit);
    final rows = await _db.rawQuery(
      'SELECT * FROM media m WHERE $where ORDER BY (m.taken_at IS NULL) ASC, m.taken_at DESC LIMIT ?',
      [...args, limit],
    );
    return rows.map(MediaItem.fromMap).toList();
  }

  void _appendDate(StringBuffer where, List<Object?> args, DateRange? range) {
    if (range == null) return;
    if (where.isNotEmpty) where.write(' AND ');
    if (range.startMs != null && range.endMs != null) {
      where.write('COALESCE(m.taken_at, m.imported_at) BETWEEN ? AND ?');
      args..add(range.startMs)..add(range.endMs);
    } else if (range.startMs != null) {
      where.write('COALESCE(m.taken_at, m.imported_at) >= ?');
      args.add(range.startMs);
    } else if (range.endMs != null) {
      where.write('COALESCE(m.taken_at, m.imported_at) <= ?');
      args.add(range.endMs);
    }
  }
}
