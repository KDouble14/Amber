import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/diag_log.dart';
import 'ui/about_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerAmberLicense();

  // 没被任何 catch 接住的异常也记进诊断日志（设置页可复制），然后再交回给框架照常处理
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    DiagLog.error('flutter', details.exceptionAsString(), null, details.stack);
    prevOnError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    DiagLog.error('uncaught', '$error', null, stack);
    return false; // 不吞掉：让它在调试台里照样炸出来
  };
  DiagLog.info('app', '启动');

  runApp(const ProviderScope(child: AmberApp()));
}
