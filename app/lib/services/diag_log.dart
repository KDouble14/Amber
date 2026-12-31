import 'package:flutter/foundation.dart';

/// 诊断日志：进程内的环形缓冲，只留最近 [max] 条，不落盘、不含照片内容。
///
/// 设置页「复制诊断信息」把 [dump] 整段复制到剪贴板，用来排查"为什么索引 / 同步 / 分享失败"。
/// 写入点：`MediaChannelException.fromPlatform`、`PcException`、索引 / 导入 / 同步的 catch、
/// 以及 `main.dart` 里接住的未处理异常。
class DiagLog {
  DiagLog._();

  static const int max = 300;
  static final List<String> _lines = <String>[];
  static int _dropped = 0;

  /// 条数变化时 +1；设置页用它显示"最近 N 条"。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static void info(String tag, String msg) => _add('I', tag, msg);
  static void warn(String tag, String msg) => _add('W', tag, msg);

  static void error(String tag, String msg, [Object? error, StackTrace? stack]) {
    var line = msg;
    if (error != null) line += ' · $error';
    _add('E', tag, line);
    if (stack != null) {
      // 未处理异常才带栈，而且只留前 4 帧——够定位，又不把缓冲撑爆
      final frames = stack.toString().split('\n').where((l) => l.startsWith('#')).take(4);
      for (final f in frames) {
        _add('E', tag, '  ${f.trim()}');
      }
    }
  }

  static void _add(String level, String tag, String msg) {
    final n = DateTime.now();
    final ts = '${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')} '
        '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}:'
        '${n.second.toString().padLeft(2, '0')}';
    _lines.add('$ts $level/$tag: $msg');
    if (_lines.length > max) {
      _lines.removeAt(0);
      _dropped++;
    }
    revision.value++;
  }

  static int get length => _lines.length;
  static int get dropped => _dropped;

  /// 整段导出；[header] 放版本 / 系统信息。
  static String dump({String header = ''}) {
    final b = StringBuffer();
    if (header.isNotEmpty) b.writeln(header);
    if (_dropped > 0) b.writeln('（更早的 $_dropped 条已丢弃）');
    if (_lines.isEmpty) b.writeln('（还没有记录到任何事件）');
    b.writeAll(_lines, '\n');
    return b.toString();
  }

  static void clear() {
    _lines.clear();
    _dropped = 0;
    revision.value++;
  }
}
