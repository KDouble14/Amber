import 'package:amber/core/query_expand.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('QueryExpand.expand', () {
    test('空串不扩展', () {
      expect(QueryExpand.expand(''), isEmpty);
      expect(QueryExpand.expand('  '), isEmpty);
    });

    test('不在同组里的词只有它自己（去空格）', () {
      expect(QueryExpand.expand(' 海边的日落 '), ['海边的日落']);
    });

    test('整词命中同组时带上同组其它词，原词在首位', () {
      final out = QueryExpand.expand('卡通');
      expect(out.first, '卡通');
      expect(out, containsAll(['动漫', '动画', '二次元', '漫画']));
      expect(out.toSet().length, out.length, reason: '不能有重复');
    });

    test('不做子串匹配：「猫咪表情包」不该展开成猫和表情包', () {
      expect(QueryExpand.expand('猫咪表情包'), ['猫咪表情包']);
    });

    test('同组词互为扩展', () {
      expect(QueryExpand.expand('狗'), containsAll(['小狗', '狗狗']));
      expect(QueryExpand.expand('狗狗'), contains('狗'));
    });
  });
}
