import 'unicode_tables.dart';

/// 与 HuggingFace `BertTokenizer`（Chinese-CLIP 用的那个）逐 token 对齐的分词器：
/// BertNormalizer（清控制符 / 中文按字切 / 去重音 / 小写）→ BertPreTokenizer（按空白切）
/// → WordPiece（最长匹配，`##` 前缀，标点单独成段）→ `[CLS] … [SEP]`。
///
/// 对拍样本在 `test/fixtures/tokenizer_cases.json`（由 server/export_text_encoder.py 生成），
/// `test/bert_tokenizer_test.dart` 保证 token id 完全一致。
class BertWordPieceTokenizer {
  BertWordPieceTokenizer({
    required this.vocab,
    required this.clsId,
    required this.sepId,
    required this.padId,
    required this.unkId,
    this.maxLength = 64,
  });

  factory BertWordPieceTokenizer.fromJson(Map<String, dynamic> json) {
    final vocab = <String, int>{
      for (final e in (json['vocab'] as Map<String, dynamic>).entries) e.key: (e.value as num).toInt(),
    };
    return BertWordPieceTokenizer(
      vocab: vocab,
      clsId: (json['cls_id'] as num).toInt(),
      sepId: (json['sep_id'] as num).toInt(),
      padId: (json['pad_id'] as num).toInt(),
      unkId: (json['unk_id'] as num).toInt(),
      maxLength: (json['max_length'] as num?)?.toInt() ?? 64,
    );
  }

  final Map<String, int> vocab;
  final int clsId;
  final int sepId;
  final int padId;
  final int unkId;
  final int maxLength;

  static const int maxInputCharsPerWord = 100;
  static const String unkToken = '[UNK]';

  static final RegExp _whitespace = RegExp(r'[\s\u0085\u2028\u2029]');
  static final RegExp _cjk = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF]');

  /// 编码成 token ids：`[CLS] + 词 + [SEP]`，超过 [maxLength] 时截到 maxLength（末尾保留 [SEP]）。
  List<int> encode(String text) {
    final ids = <int>[clsId, for (final t in tokenize(text)) vocab[t] ?? unkId, sepId];
    if (ids.length > maxLength) {
      ids.removeRange(maxLength - 1, ids.length);
      ids.add(sepId);
    }
    return ids;
  }

  /// 只分词，不加特殊符号。
  List<String> tokenize(String text) {
    final out = <String>[];
    for (final word in _preTokenize(normalize(text))) {
      for (final piece in _splitPunctuation(word)) {
        out.addAll(_wordPiece(piece));
      }
    }
    return out;
  }

  // ------------------------------------------------------------------ normalizer
  static String normalize(String text) {
    final buf = StringBuffer();
    for (final rune in text.runes) {
      if (rune == 0x09 || rune == 0x0A || rune == 0x0D) {
        buf.write(' ');
      } else if (_isWhitespace(rune)) {
        buf.write(' ');
      } else if (_inRanges(rune, kControlRanges)) {
        // 丢掉控制符 / 格式符
      } else {
        buf.writeCharCode(rune);
      }
    }
    var s = buf.toString();
    // 中文按字切：两侧加空格
    s = s.replaceAllMapped(_cjk, (m) => ' ${m[0]} ');
    // 去重音：预组成拉丁字母换回基底，孤立的组合标记直接丢
    final sb = StringBuffer();
    for (final rune in s.runes) {
      final base = kLatinDecomp[rune];
      if (base != null) {
        sb.writeCharCode(base);
      } else if (!_inRanges(rune, kMarkRanges)) {
        sb.writeCharCode(rune);
      }
    }
    return sb.toString().toLowerCase();
  }

  static List<String> _preTokenize(String s) => s.split(_whitespace).where((w) => w.isNotEmpty).toList();

  // ------------------------------------------------------------------ wordpiece
  /// 每个标点单独成段，连续的非标点归一段（与 HF WordPiece 的切分一致：`，，。。` → 4 段）。
  static List<String> _splitPunctuation(String word) {
    final runes = word.runes.toList();
    final out = <String>[];
    var start = 0;
    for (var i = 1; i < runes.length; i++) {
      if (_isPunct(runes[i]) || _isPunct(runes[i - 1])) {
        out.add(String.fromCharCodes(runes.sublist(start, i)));
        start = i;
      }
    }
    out.add(String.fromCharCodes(runes.sublist(start)));
    return out;
  }

  List<String> _wordPiece(String piece) {
    final runes = piece.runes.toList();
    if (runes.length > maxInputCharsPerWord) return const [unkToken];
    final out = <String>[];
    var start = 0;
    while (start < runes.length) {
      String? hit;
      var end = runes.length;
      while (start < end) {
        final cand = (start > 0 ? '##' : '') + String.fromCharCodes(runes.sublist(start, end));
        if (vocab.containsKey(cand)) {
          hit = cand;
          break;
        }
        end--;
      }
      if (hit == null) return const [unkToken];
      out.add(hit);
      start = end;
    }
    return out;
  }

  // ------------------------------------------------------------------ unicode
  static bool _isWhitespace(int r) =>
      (r >= 0x09 && r <= 0x0D) || r == 0x20 || r == 0x85 || r == 0xA0 || r == 0x1680 || (r >= 0x2000 && r <= 0x200A) || r == 0x202F || r == 0x205F || r == 0x3000;

  static bool _isPunct(int r) => (r >= 0x21 && r <= 0x2F) || (r >= 0x3A && r <= 0x40) || (r >= 0x5B && r <= 0x60) || (r >= 0x7B && r <= 0x7E) || _inRanges(r, kPunctRanges);

  /// [ranges] 是 `[起0, 止0, 起1, 止1, …]` 的扁平表（起止交替，已排序、互不相交）。
  static bool _inRanges(int r, List<int> ranges) {
    var lo = 0;
    var hi = ranges.length ~/ 2 - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final start = ranges[mid * 2];
      final end = ranges[mid * 2 + 1];
      if (r < start) {
        hi = mid - 1;
      } else if (r > end) {
        lo = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }
}
