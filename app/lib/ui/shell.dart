import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/app_providers.dart';
import 'library_page.dart';
import 'search_page.dart';
import 'settings_page.dart';

/// 底部三 Tab：图库 / 搜索 / 设置。用 IndexedStack 保留各页状态。
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  static const _pages = <Widget>[
    LibraryPage(),
    SearchPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(shellIndexProvider);
    // 后台索引 / 同步运行时，在「设置」图标上显示一个小点
    final indexing = ref.watch(indexingProvider.select((p) => p.running));
    final syncing = ref.watch(embedSyncProvider.select((s) => s.syncing));
    return Scaffold(
      body: IndexedStack(index: index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => ref.read(shellIndexProvider.notifier).set(i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library_rounded),
            label: '图库',
          ),
          const NavigationDestination(
            icon: Icon(Icons.search_rounded),
            label: '搜索',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: indexing || syncing,
              smallSize: 8,
              child: const Icon(Icons.settings_outlined),
            ),
            selectedIcon: const Icon(Icons.settings_rounded),
            label: '设置',
          ),
        ],
      ),
    );
  }
}
