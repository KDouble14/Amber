import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';
import '../providers/app_providers.dart';
import '../services/import_service.dart';
import '../services/indexing_service.dart';
import '../services/media_channel.dart' show FolderRef;
import 'detail_page.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    final counts = ref.watch(libraryCountsProvider).value;
    final indexing = ref.watch(indexingProvider);
    final sync = ref.watch(embedSyncProvider);
    final theme = Theme.of(context);
    final total = counts?['total'] ?? 0;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: Text(total == 0 ? '' : '$total 张照片', style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        actions: [
          IconButton(
            tooltip: '关于',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: '琥珀 Amber',
              applicationLegalese: '把想留下的瞬间封进琥珀，之后一句话找回来。\nAGPL-3.0 · 个人自用',
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: ref.watch(importProvider).busy ? null : () => _showAddSheet(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('添加照片'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      body: library.when(
        skipLoadingOnRefresh: false,
        data: (items) => items.isEmpty
            ? const _EmptyLibrary()
            : RefreshIndicator(
                onRefresh: () async {
                  await ref.read(libraryProvider.notifier).reload();
                  ref.invalidate(libraryCountsProvider);
                },
                child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: _ProgressBanner(
                      indexing: indexing,
                      sync: sync,
                      counts: counts,
                      onRetryLocal: () => ref.read(indexingProvider.notifier).run(),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => _ThumbTile(item: items[i]),
                        childCount: items.length,
                      ),
                    ),
                  ),
                ],
                ),
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('读取图库失败：$e', style: theme.textTheme.bodyMedium)),
      ),
    );
  }
}

/// 「添加照片」底部菜单：逐张选 / 导入整个文件夹（相册分类）/ 重新扫描已导入的文件夹。
void _showAddSheet(BuildContext context, WidgetRef ref) {
  final settings = ref.read(settingsProvider).value;
  final useSaf = settings?.useSafPicker ?? false;
  final folders = settings?.folders ?? <FolderRef>[];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('添加照片', style: theme.textTheme.titleMedium),
            ),
            ListTile(
              leading: const IconTile(pastel: Pastel.sky, icon: Icons.photo_library_outlined, size: 40, iconSize: 20),
              title: Text(useSaf ? '从文件选择器选照片' : '选择照片'),
              subtitle: Text(useSaf ? '通过文件管理器多选' : '系统照片选择器，每次最多 100 张'),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(importProvider.notifier).pickAndImport();
              },
            ),
            ListTile(
              leading: const IconTile(pastel: Pastel.mint, icon: Icons.drive_folder_upload_rounded, size: 40, iconSize: 20),
              title: const Text('导入整个文件夹（相册分类）'),
              subtitle: const Text('在「文件」里选一个文件夹，里面的照片全部导入；只占 1 条授权，之后可重新扫描'),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(importProvider.notifier).importFromFolder();
              },
            ),
            for (final f in folders)
              ListTile(
                leading: const IconTile(pastel: Pastel.lavender, icon: Icons.refresh_rounded, size: 40, iconSize: 20),
                title: Text('重新扫描「${f.name}」'),
                subtitle: const Text('只导入文件夹里新增的照片'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref.read(importProvider.notifier).rescanFolder(f);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// 状态条：白色圆角卡片 + 粉彩图标块；同一段时间只显示最要紧的一件事。
/// 导入成功只用 SnackBar 提示 2 秒；失败才显示需要手动关闭的卡片。
class _ProgressBanner extends ConsumerStatefulWidget {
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
  ConsumerState<_ProgressBanner> createState() => _ProgressBannerState();
}

class _ProgressBannerState extends ConsumerState<_ProgressBanner> {
  ImportReport? _announced;

  @override
  Widget build(BuildContext context) {
    final importState = ref.watch(importProvider);

    if (importState.report != null && !importState.importing) {
      final r = importState.report!;
      if (!r.hasFailure) {
        // 成功：只弹 2 秒 SnackBar，然后清掉报告，不占页面
        if (!identical(_announced, r)) {
          _announced = r;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(r.added == 0 ? '没有新照片（已跳过 ${r.skipped} 张已有的）' : r.summary()), duration: const Duration(seconds: 2)),
            );
            ref.read(importProvider.notifier).dismissReport();
          });
        }
        return const SizedBox.shrink();
      }
      return _Banner(
        pastel: Pastel.rose,
        icon: Icons.error_outline_rounded,
        title: r.summary(),
        subtitle: [...r.warnings, '点「详情」查看失败原因'].join('\n'),
        action: TextButton(
          onPressed: () => showDialog<void>(context: context, builder: (_) => _ImportReportDialog(report: r)),
          child: const Text('详情'),
        ),
        onDismiss: () => ref.read(importProvider.notifier).dismissReport(),
      );
    }
    if (importState.error != null && !importState.importing) {
      return _Banner(
        pastel: Pastel.rose,
        icon: Icons.error_outline_rounded,
        title: importState.error!,
        onDismiss: () => ref.read(importProvider.notifier).dismissReport(),
      );
    }
    if (importState.importing) {
      return _Banner(
        pastel: Pastel.sky,
        icon: Icons.add_photo_alternate_outlined,
        title: '正在导入 ${importState.done}/${importState.total}',
        progress: importState.fraction,
      );
    }
    final indexing = widget.indexing;
    final sync = widget.sync;
    final counts = widget.counts;
    final onRetryLocal = widget.onRetryLocal;
    if (indexing.running) {
      final pct = indexing.total > 0 ? indexing.done / indexing.total : null;
      return _Banner(
        pastel: Pastel.amber,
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
        pastel: Pastel.lavender,
        icon: Icons.cloud_sync_rounded,
        title: '正在同步语义向量 ${sync.done}${sync.total > 0 ? '/${sync.total}' : ''}',
        progress: sync.total > 0 ? sync.done / sync.total : null,
      );
    }
    final localPending = (counts?['yolo_pending'] ?? 0) + (counts?['ocr_pending'] ?? 0);
    final embedPending = counts?['embed_pending'] ?? 0;
    if (localPending > 0) {
      return _Banner(
        pastel: Pastel.peach,
        icon: Icons.hourglass_top_rounded,
        title: '还有 $localPending 项待本地索引',
        action: TextButton(onPressed: onRetryLocal, child: const Text('继续')),
      );
    }
    if (sync.error != null) {
      return _Banner(
        pastel: Pastel.rose,
        icon: Icons.cloud_off_outlined,
        title: 'PC 同步失败',
        subtitle: sync.error,
        action: TextButton(onPressed: () => ref.read(embedSyncProvider.notifier).sync(), child: const Text('重试')),
        onDismiss: () => ref.read(embedSyncProvider.notifier).dismiss(),
      );
    }
    if (embedPending > 0) {
      return _Banner(
        pastel: Pastel.lavender,
        icon: Icons.cloud_queue_rounded,
        title: '$embedPending 项等待 PC 计算语义向量',
        subtitle: '电脑开机后自动同步',
      );
    }
    return const SizedBox.shrink();
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.pastel,
    required this.icon,
    required this.title,
    this.subtitle,
    this.progress,
    this.action,
    this.onDismiss,
  });

  final Pastel pastel;
  final IconData icon;
  final String title;
  final String? subtitle;
  final double? progress;
  final Widget? action;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = pastelOf(context, pastel);
    return SoftCard(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                IconTile(pastel: pastel, icon: icon),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                ?action,
                if (onDismiss != null) IconButton(icon: const Icon(Icons.close_rounded), onPressed: onDismiss),
                const SizedBox(width: 8),
              ],
            ),
          ),
          if (progress != null)
            ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: p.tint,
                color: p.color,
              ),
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
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('导入结果'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(report.summary(), style: theme.textTheme.bodyLarge),
            for (final w in report.warnings) Padding(padding: const EdgeInsets.only(top: 8), child: PillTag(w, pastel: Pastel.peach)),
            if (report.errors.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('失败（${report.errors.length}）', style: theme.textTheme.titleSmall),
              for (final e in report.errors) Padding(padding: const EdgeInsets.only(top: 6), child: Text(e, style: theme.textTheme.bodyMedium)),
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('好'))],
    );
  }
}

class _EmptyLibrary extends ConsumerWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final importing = ref.watch(importProvider).busy;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EmptyGlyph(pastel: Pastel.amber, icon: Icons.auto_awesome_rounded),
            const SizedBox(height: 28),
            Text('把想留下的照片封进琥珀', style: theme.textTheme.headlineMedium, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(
              '只添加你选中的照片，不扫描整个相册。\n不复制原图，只保存引用、缩略图和索引。\n之后一句话找回来，离线也能搜。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.6),
            ),
            const SizedBox(height: 32),
            PrimaryButton(
              label: '选择照片',
              icon: Icons.add_rounded,
              expanded: true,
              onPressed: importing ? null : () => ref.read(importProvider.notifier).pickAndImport(),
            ),
          ],
        ),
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
      borderRadius: BorderRadius.circular(12),
      child: Image(
        image: thumbProvider(item),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: cs.surfaceContainerHighest,
          child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
        ),
      ),
    );
    final badges = <Widget>[
      if (!item.originalAvailable) _Badge(icon: Icons.link_off_rounded, color: cs.error, tooltip: '原图不可读'),
      if (item.needsLocalWork) _Badge(icon: Icons.hourglass_top_rounded, color: cs.onSurface, tooltip: '待索引'),
      if (!item.needsLocalWork && item.needsEmbedding) _Badge(icon: Icons.cloud_queue_rounded, color: cs.onSurface, tooltip: '待同步语义向量'),
    ];
    if (badges.isNotEmpty) {
      tile = Stack(children: [
        Positioned.fill(child: tile),
        Positioned(top: 6, right: 6, child: Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(color: cs.surface.withValues(alpha: 0.85), shape: BoxShape.circle), child: Row(mainAxisSize: MainAxisSize.min, children: badges))),
      ]);
    }
    tile = GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetailPage(item: item))),
      onLongPress: () => _confirmDelete(context, ref, item),
      child: tile,
    );
    return Semantics(label: item.originalName ?? '照片', child: tile);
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
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Icon(icon, size: 13, color: color),
        ),
      );
}

/// 让 unawaited 的 Future 不触发 lint（页面里直接调用 notifier 方法）。
void fireAndForget(Future<void> f) => unawaited(f);
