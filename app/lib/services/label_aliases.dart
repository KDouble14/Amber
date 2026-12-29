/// COCO 80 类标签 ↔ 中文别名，以及把用户输入解析成标签的辅助函数。
///
/// YOLO 输出的是英文 COCO 标签（cat / dog / car ...）；本地搜索时把中文查询映射回英文标签，
/// 再去 objects 表精确匹配。一个标签可以有多个别名；「夏天」「海边」这类语义词不在这里，归 CLIP。
library;

const Map<String, List<String>> kLabelAliases = {
  'person': ['人', '人物', '有人', '人像', '合影'],
  'bicycle': ['自行车', '单车', '脚踏车'],
  'car': ['汽车', '车', '轿车', '小汽车'],
  'motorcycle': ['摩托车', '机车'],
  'airplane': ['飞机', '航班', '航空'],
  'bus': ['公共汽车', '公交车', '巴士', '大巴'],
  'train': ['火车', '列车', '高铁', '地铁'],
  'truck': ['卡车', '货车', '大卡车'],
  'boat': ['船', '小船', '游艇', '轮船', '帆船'],
  'traffic light': ['红绿灯', '交通灯', '信号灯'],
  'fire hydrant': ['消防栓', '消火栓'],
  'stop sign': ['停车标志', '停牌'],
  'parking meter': ['停车计时器', '停车表'],
  'bench': ['长椅', '长凳', '公园椅'],
  'bird': ['鸟', '小鸟'],
  'cat': ['猫', '猫咪', '小猫'],
  'dog': ['狗', '狗狗', '小狗', '犬'],
  'horse': ['马', '马匹'],
  'sheep': ['羊', '绵羊'],
  'cow': ['牛', '奶牛'],
  'elephant': ['大象'],
  'bear': ['熊'],
  'zebra': ['斑马'],
  'giraffe': ['长颈鹿'],
  'backpack': ['背包', '双肩包', '书包'],
  'umbrella': ['雨伞', '伞'],
  'handbag': ['手提包', '手袋', '拎包'],
  'tie': ['领带'],
  'suitcase': ['行李箱', '箱子', '行李'],
  'frisbee': ['飞盘'],
  'skis': ['滑雪板', '滑雪', '双板'],
  'snowboard': ['单板', '滑雪单板'],
  'sports ball': ['球', '皮球', '足球', '篮球', '排球'],
  'kite': ['风筝'],
  'baseball bat': ['棒球棒', '球棒'],
  'baseball glove': ['棒球手套'],
  'skateboard': ['滑板'],
  'surfboard': ['冲浪板', '冲浪'],
  'tennis racket': ['网球拍', '球拍', '羽毛球拍'],
  'bottle': ['瓶子', '饮料瓶', '水瓶', '水杯'],
  'wine glass': ['酒杯', '红酒杯', '葡萄酒杯'],
  'cup': ['杯子', '茶杯', '咖啡杯', '马克杯'],
  'fork': ['叉子', '餐叉'],
  'knife': ['刀', '刀具', '餐刀'],
  'spoon': ['勺子', '汤匙', '调羹'],
  'bowl': ['碗', '饭碗'],
  'banana': ['香蕉'],
  'apple': ['苹果'],
  'sandwich': ['三明治', '汉堡'],
  'orange': ['橙子', '橙', '橘子', '桔子', '橙汁'],
  'broccoli': ['西兰花', '西蓝花', '花椰菜'],
  'carrot': ['胡萝卜', '萝卜'],
  'hot dog': ['热狗'],
  'pizza': ['披萨', '比萨', '匹萨'],
  'donut': ['甜甜圈', '多拿滋'],
  'cake': ['蛋糕', '糕点', '生日蛋糕', '慕斯'],
  'chair': ['椅子', '座椅'],
  'couch': ['沙发'],
  'potted plant': ['盆栽', '盆景', '绿植', '植物'],
  'bed': ['床', '床铺'],
  'dining table': ['餐桌', '桌子', '饭桌', '餐桌上的'],
  'toilet': ['马桶', '厕所', '卫生间', '洗手间'],
  'tv': ['电视', '电视机', '显示器', '屏幕'],
  'laptop': ['笔记本电脑', '笔记本', '电脑'],
  'mouse': ['鼠标'],
  'remote': ['遥控器'],
  'keyboard': ['键盘'],
  'cell phone': ['手机', '电话', '手机屏幕'],
  'microwave': ['微波炉'],
  'oven': ['烤箱'],
  'toaster': ['烤面包机', '吐司机'],
  'sink': ['水槽', '洗手池', '水池'],
  'refrigerator': ['冰箱', '冰柜'],
  'book': ['书', '书本', '图书', '书籍'],
  'clock': ['时钟', '钟', '挂钟', '闹钟', '手表'],
  'vase': ['花瓶'],
  'scissors': ['剪刀'],
  'teddy bear': ['泰迪熊', '玩偶', '毛绒玩具', '玩具熊', '布娃娃'],
  'hair drier': ['吹风机', '电吹风'],
  'toothbrush': ['牙刷'],
};

/// 标签的默认中文名（取第一个别名），用于 UI 展示。
final Map<String, String> _labelZh = {
  for (final e in kLabelAliases.entries) e.key: e.value.first,
};

String labelZh(String label) => _labelZh[label] ?? label;

/// 别名 → 标签 的反向索引（别名小写）。
final Map<String, String> _aliasToLabel = () {
  final m = <String, String>{};
  for (final e in kLabelAliases.entries) {
    m[e.key.toLowerCase()] = e.key; // 英文标签本身也能搜
    for (final a in e.value) {
      m[a.toLowerCase()] = e.key;
    }
  }
  return m;
}();

final RegExp _splitRe = RegExp(r'''[\s,，。、；;！!？?：:（）()\[\]【】「」“”"'’]+''');

/// 把查询切成词：中英文混排也能切（中文整段作为一个 token，后面用包含匹配）。
List<String> tokenize(String query) {
  return query
      .split(_splitRe)
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toList();
}

/// 从查询里识别出的 COCO 标签（去重）。
///
/// 规则：token 等于别名、或 token 包含长度 ≥2 的别名（如「小猫咪」→ cat）。优先最长匹配。
List<String> parseLabels(String query) {
  final labels = <String>{};
  for (final tok in tokenize(query)) {
    final direct = _aliasToLabel[tok] ?? _aliasToLabel[tok.replaceAll(RegExp(r's$'), '')];
    if (direct != null) {
      labels.add(direct);
      continue;
    }
    // 包含匹配：找 token 里出现过的最长别名
    String? best;
    var bestLen = 0;
    for (final e in _aliasToLabel.entries) {
      final a = e.key;
      if (a.length >= 2 && a.length > bestLen && tok.contains(a)) {
        best = e.value;
        bestLen = a.length;
      }
    }
    if (best != null) labels.add(best);
  }
  return labels.toList();
}
