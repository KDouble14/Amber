import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'providers/app_providers.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

class AmberApp extends ConsumerStatefulWidget {
  const AmberApp({super.key});

  @override
  ConsumerState<AmberApp> createState() => _AmberAppState();
}

class _AmberAppState extends ConsumerState<AmberApp> {
  @override
  void initState() {
    super.initState();
    // 首帧后做启动任务：清缓存、续跑 pending 索引、PC 可达则同步 embedding
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(bootstrap(ref));
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '琥珀',
      debugShowCheckedModeBanner: false,
      theme: buildAmberTheme(Brightness.light),
      darkTheme: buildAmberTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeShell(),
    );
  }
}
