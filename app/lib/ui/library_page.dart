import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';
import '../providers/app_providers.dart';
import '../services/import_service.dart';
import '../services/indexing_service.dart';
import 'detail_page.dart';
import 'format.dart';

class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    final counts = ref.watch(libraryCountsProvider).value;
    final indexing = ref.watch(indexingProvider);
    final sync = ref.watch(embedSyncProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('琥珀'),
        actions: [
          IconButton(
            tooltip: '关于',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: '琥珀 Amber',
              applicationLegalese: '把想留下的瞬间封进琥珀，之后一句话找回来。\nAGPL-3.0 · 个人自用',
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: ref.watch(importProvider).busy ? null : () => ref.read(importProvider.notifier).pickAndImport(),
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('添加照片'),
      ),
      body: Column(
        children: [
          _ProgressBanner(indexing: indexing, sync: sync, counts: counts, onRetryLocal: () => ref.read(indexingProvider.notifier).run()),
          Expanded(
            child: library.when(
              skipLoadingOnRefresh: false,
              data: (items) => items.isEmpty ? const _EmptyLibrary() : _Grid(items: items),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('读取图库失败：$e')),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressBanner extends ConsumerWidget {
  const _ProgressBanner({
    required this.indexing,
    required this.sync,
    required this.counts,
    required this.onRetryLocal,
  });

  final IndexProgress indexing;
  final SyncState sync;
  final Map<String, int>? counts;
  final Future<void> Function() onRetryLocal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final importState = ref.watch(importProvider);

    // 导入报告（完成后一直显示到用户关闭）
    if (importState.report != null && !importState.importing) {
      final r = importState.report!;
      return _Banner(
        color: r.hasFailure ? theme.colorScheme.errorContainer : theme.colorScheme.secondaryContainer,
        icon: r.hasFailure ? Icons.error_outline : Icons.check_circle_outline,
        title: r.summary(),
        subtitle: [
          ...r.warnings,
          if (r.errors.isNotEmpty) '点开查看失败原因',
        ].join('\n'),
        action: TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => _ImportReportDialog(report: r),
          ),
          child: const Text('详情'),
        ),
        onDismiss: () => ref.read(importProvider.notifier).dismissReport(),
      );
    }
    if (importState.importing) {
      return _Banner(
        color: theme.colorScheme.secondaryContainer,
        icon: Icons.add_photo_alternate_outlined,
        title: '正在导入 ${importState.done}/${importState.total}',
        progress: importState.fraction,
      );
    }

    if (indexing.running) {
      final pct = indexing.total > 0 ? indexing.done / indexing.total : null;
      return _Banner(
        color: theme.colorScheme.primaryContainer,
        icon: Icons.auto_awesome_outlined,
        title: indexing.modelDownloading
            ? '首次运行：下载 YOLO26n 模型 ${(indexing.modelProgress * 100).toStringAsFixed(0)}%'
            : '正在索引 ${indexing.done}${indexing.total > 0 ? '/${indexing.total}' : ''} · ${indexing.stage == 'yolo' ? '识别物体' : '识别文字'}',
        subtitle: indexing.currentName,
        progress: indexing.modelDownloading ? indexing.modelProgress : pct,
      );
    }

    if (sync.syncing) {
      return _Banner(
        color: theme.colorScheme.tertiaryContainer,
        icon: Icons.sync,
        title: '正在同步语义向量 ${sync.done}${sync.total > 0 ? '/${sync.total}' : ''}',
        progress: sync.total > 0 ? sync.done / sync.total : null,
      );
    }

    final localPending = (counts?['yolo_pending'] ?? 0) + (counts?['ocr_pending'] ?? 0);
    final embedPending = counts?['embed_pending'] ?? 0;
    if (localPending > 0 && !indexing.running) {
      return _Banner(
        color: theme.colorScheme.surfaceContainerHighest,
        icon: Icons.hourglass_top,
        title: '还有 $localPending 项待本地索引',
        action: TextButton(onPressed: onRetryLocal, child: const Text('继续')),
      );
    }
    if (sync.error != null) {
      return _Banner(
        color: theme.colorScheme.errorContainer,
        icon: Icons.cloud_off_outlined,
        title: 'PC 同步失败',
        subtitle: sync.error,
        action: TextButton(
          onPressed: () => ref.read(embedSyncProvider.notifier).sync(),
          child: const Text('重试'),
        ),
        onDismiss: () => ref.read(embedSyncProvider.notifier).dismiss(),
      );
    }
    if (embedPending > 0) {
      return _Banner(
        color: theme.colorScheme.surfaceContainerHighest,
        icon: Icons.cloud_queue,
        title: '$embedPending 项等待 PC 计算语义向量（电脑开机后自动同步）',
      );
    }
    return const SizedBox.shrink();
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.icon,
    required this.title,
    this.subtitle,
    this.progress,
    this.action,
    this.onDismiss,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String? subtitle;
  final double? progress;
  final Widget? action;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: cs.onSurface),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.bodyMedium),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              ?action,
              if (onDismiss != null)
                IconButton(icon: const Icon(Icons.close), onPressed: onDismiss),
            ],
          ),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 4),
              child: LinearProgressIndicator(value: progress),
            ),
        ],
      ),
    );
  }
}

class _ImportReportDialog extends StatelessWidget {
  const _ImportReportDialog({required this.report});
  final ImportReport report;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入结果'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(report.summary()),
            for (final w in report.warnings) ...[
              const SizedBox(height: 8),
              Text(w, style: TextStyle(color: Theme.of(context).colorScheme.tertiary)),
            ],
            if (report.errors.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('失败（${report.errors.length}）：', style: Theme.of(context).textTheme.titleSmall),
              for (final e in report.errors) Padding(padding: const EdgeInsets.only(top: 4), child: Text(e)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('好')),
      ],
    );
  }
}

class _EmptyLibrary extends ConsumerWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome, size: 72, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('把想留下的照片封进琥珀', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '只添加你选中的照片，不扫描整个相册。\n'
              '不复制原图，只保存引用、缩略图和本地索引。\n'
              '之后用一句话找回来 —— 离线也能搜标签、文字和日期。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => ref.read(importProvider.notifier).pickAndImport(),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('选择照片'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Grid extends ConsumerWidget {
  const _Grid({required this.items});
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      onRefresh: () async {
        await ref.read(libraryProvider.notifier).reload();
        ref.invalidate(libraryCountsProvider);
      },
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 160,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => _ThumbTile(item: items[i]),
                childCount: items.length,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThumbTile extends ConsumerWidget {
  const _ThumbTile({required this.item});
  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    Widget tile = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image(
        image: thumbProvider(item),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: cs.surfaceContainerHighest,
          child: const Icon(Icons.broken_image_outlined),
        ),
      ),
    );
    // 状态角标：未完成/出错/原图不可用
    final badges = <Widget>[
      if (!item.originalAvailable)
        _Badge(icon: Icons.link_off, color: cs.error, tooltip: '原图不可读'),
      if (item.needsLocalWork)
        _Badge(icon: Icons.hourglass_top, color: cs.outline, tooltip: '待索引'),
      if (!item.needsLocalWork && item.needsEmbedding)
        _Badge(icon: Icons.cloud_queue, color: cs.outline, tooltip: '待同步语义向量'),
    ];
    if (badges.isNotEmpty) {
      tile = Stack(children: [Positioned.fill(child: tile), Positioned(top: 4, right: 4, child: Row(mainAxisSize: MainAxisSize.min, children: badges))]);
    }
    tile = GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => DetailPage(item: item)),
      ),
      onLongPress: () => _confirmDelete(context, ref, item),
      child: tile,
    );
    return Semantics(
      label: item.originalName ?? '照片',
      child: tile,
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, MediaItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从琥珀中移除？'),
        content: const Text('只删除琥珀里的引用、缩略图和索引，不会删除系统相册里的原图。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('移除')),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await ref.read(libraryProvider.notifier).remove(item);
      ref.invalidate(libraryCountsProvider);
    }
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.color, required this.tooltip});
  final IconData icon;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        margin: const EdgeInsets.only(left: 2),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.85), shape: BoxShape.circle),
        child: Icon(icon, size: 12, color: Colors.white),
      ),
    );
  }
}

/// 让 unawaited 的 Future 不触发 lint（页面里直接调用 notifier 方法）。
void fireAndForget(Future<void> f) => unawaited(f);
