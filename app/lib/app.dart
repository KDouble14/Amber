import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'providers/app_providers.dart';
import 'ui/shell.dart';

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
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeShell(),
    );
  }
}

ThemeData _buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFFB7791F), // 琥珀色
    brightness: brightness,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    appBarTheme: AppBarTheme(centerTitle: false, elevation: 0),
    cardTheme: CardThemeData(elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    navigationBarTheme: const NavigationBarThemeData(labelBehavior: NavigationDestinationLabelBehavior.alwaysShow),
  );
}
