import 'media_item.dart';

/// 搜索模式。
enum SearchMode { local, semantic }

/// 日期筛选范围（按拍摄时间 takenAt；缺失时回退到 importedAt）。
class DateRange {
  const DateRange({this.startMs, this.endMs});

  /// 可为 null 表示不限。
  final int? startMs;
  final int? endMs;

  bool get isUnbounded => startMs == null && endMs == null;

  static DateRange day(DateTime d) {
    final s = DateTime(d.year, d.month, d.day);
    final e = s.add(const Duration(days: 1));
    return DateRange(startMs: s.millisecondsSinceEpoch, endMs: e.millisecondsSinceEpoch - 1);
  }

  static DateRange month(int year, int month) {
    final s = DateTime(year, month);
    final e = (month == 12) ? DateTime(year + 1) : DateTime(year, month + 1);
    return DateRange(startMs: s.millisecondsSinceEpoch, endMs: e.millisecondsSinceEpoch - 1);
  }

  static DateRange year(int year) =>
      DateRange(startMs: DateTime(year).millisecondsSinceEpoch, endMs: DateTime(year + 1).millisecondsSinceEpoch - 1);
}

/// 一次本地查询：解析后的标签 + OCR 关键词 + 日期范围。
class LocalQuery {
  const LocalQuery({
    required this.raw,
    this.labels = const [],
    this.keywords = const [],
    this.dateRange,
  });

  final String raw;
  final List<String> labels; // COCO 英文标签
  final List<String> keywords; // 其余词，用于 OCR LIKE
  final DateRange? dateRange;

  bool get isEmpty => labels.isEmpty && keywords.isEmpty && (dateRange == null || dateRange!.isUnbounded);
}

/// 命中原因。
class HitReason {
  const HitReason({this.label, this.ocrSnippet, this.score});

  final String? label; // 命中的标签（中文名）
  final String? ocrSnippet; // OCR 命中片段
  final double? score; // 语义相似度

  String describe() {
    if (label != null) return '标签：$label';
    if (ocrSnippet != null) return '文字：$ocrSnippet';
    if (score != null) return '相似度 ${(score! * 100).toStringAsFixed(0)}%';
    return '';
  }
}

class SearchHit {
  const SearchHit({required this.item, required this.reasons});

  final MediaItem item;
  final List<HitReason> reasons;
}
