import 'dart:convert';
import 'dart:io';

import 'package:amber/core/bert_tokenizer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 与 Python `BertTokenizer` 的对拍：样本由 server/export_text_encoder.py 生成，token id 必须逐个一致。
void main() {
  final vocabJson = jsonDecode(File('assets/models/text_tokenizer.json').readAsStringSync()) as Map<String, dynamic>;
  final tok = BertWordPieceTokenizer.fromJson(vocabJson);
  final cases = (jsonDecode(File('test/fixtures/tokenizer_cases.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();

  test('vocab / special ids match the exported tokenizer', () {
    expect(tok.vocab.length, 21128);
    expect(tok.clsId, 101);
    expect(tok.sepId, 102);
    expect(tok.padId, 0);
    expect(tok.unkId, 100);
    expect(tok.vocab['粉'], 5106);
    expect(tok.vocab['##4'], 8159);
  });

  for (final c in cases) {
    final text = c['text'] as String;
    final ids = (c['ids'] as List).cast<int>();
    test('tokenize ${jsonEncode(text)}', () {
      expect(tok.encode(text), ids, reason: 'tokens: ${tok.tokenize(text).join(' ')}');
    });
  }

  test('truncation keeps [CLS] and ends with [SEP]', () {
    final short = BertWordPieceTokenizer.fromJson({...vocabJson, 'max_length': 6});
    final ids = short.encode('一只戴着红色围巾的柯基犬在雪地里奔跑');
    expect(ids.length, 6);
    expect(ids.first, tok.clsId);
    expect(ids.last, tok.sepId);
  });

  test('accented Latin is folded to the base letter', () {
    expect(BertWordPieceTokenizer.normalize('Café'), 'cafe');
    expect(BertWordPieceTokenizer.normalize('Ünïcödé'), 'unicode');
  });

  test('control characters are dropped (not turned into spaces), tabs become spaces', () {
    expect(BertWordPieceTokenizer.normalize('a\u0000b\u200bc\u0007'), 'abc');
    expect(BertWordPieceTokenizer.normalize('猫\t狗'), ' 猫   狗 '); // 制表符→空格，再加中文两侧的空格
  });

  test('emoji outside vocab become [UNK]', () {
    expect(tok.tokenize('emoji😁test'), ['[UNK]']);
    expect(tok.encode('猫'), [101, 4344, 102]);
  });
}
