import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';
import '../providers/app_providers.dart';
import '../services/label_aliases.dart';
import '../services/media_channel.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.item});
  final MediaItem item;

  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  MediaItem? _fresh;
  File? _viewFile;
  bool _loadingView = false;
  String? _viewError;
  bool _sharing = false;
  List<Map<String, Object?>> _labels = const [];
  String? _ocr;

  MediaItem get item => _fresh ?? widget.item;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final db = await ref.read(dbProvider.future);
    final channel = ref.read(mediaChannelProvider);
    final fresh = await db.mediaById(widget.item.id);
    if (!mounted) return;
    if (fresh == null) {
      setState(() {
        _fresh = widget.item;
        _labels = const [];
      });
      return;
    }
    final labels0 = await db.labelsWithConfidence(fresh.id);
    if (!mounted) return;
    setState(() {
      _fresh = fresh;
      _labels = labels0;
    });
    // 懒检查原图可读性
    final importer = await ref.read(importServiceProvider.future);
    await importer.refreshAvailability(fresh);
    final again = await db.mediaById(widget.item.id);
    if (again == null || !mounted) return;
    final labels = await db.labelsWithConfidence(again.id);
    final ocrMap = await db.ocrTextFor([again.id]);
    if (!mounted) return;
    setState(() {
      _fresh = again;
      _labels = labels;
      _ocr = ocrMap[again.id];
    });
    // 大图查看：一次性临时文件（≤ 原图尺寸，上限 4096），离开页面即删
    if (again.originalAvailable) {
      setState(() {
        _loadingView = true;
      });
      try {
        final cache = await ref.read(cacheDirProvider.future);
        // 放在 amber-tmp/ 里：进程被杀来不及 dispose 时，下次启动 clearTempDir 会兜底清掉
        final tmpDir = await MediaChannel.tempDir(cache);
        final tmp = '${tmpDir.path}${Platform.pathSeparator}view_${again.id}.jpg';
        // 12 MP 的照片 4032px 就是无损的全尺寸；更大的（50 MP）压到 4096，内存约 48 MB
        final longest = (again.width != null && again.height != null) ? (again.width! > again.height! ? again.width! : again.height!) : 4096;
        await channel.decodeSampled(again.uri, tmp, maxEdge: longest.clamp(64, 4096), quality: 94);
        if (!mounted) return;
        setState(() {
          _viewFile = File(tmp);
          _viewError = null;
          _loadingView = false;
        });
      } on MediaChannelException catch (e) {
        if (!mounted) return;
        setState(() {
          _loadingView = false;
          _viewError = e.message;
        });
      }
    }
  }

  /// 分享：先把原图准备成可分享文件（复制到 cache；HEIC / > 10 MB 转 JPEG），再弹系统分享。
  Future<void> _share(BuildContext context, {required bool toWeChat}) async {
    if (_sharing) return;
    final it = item;
    if (!it.originalAvailable) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('原图已不可读，无法分享')));
      return;
    }
    setState(() => _sharing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final channel = ref.read(mediaChannelProvider);
      final file = await channel.prepareShare(it.uri, it.originalName);
      await channel.shareImage(file.path, file.mime, toWeChat: toWeChat);
      if (!mounted) return;
      if (file.compressed) {
        messenger.showSnackBar(SnackBar(content: Text('原图超过 10 MB 或是 HEIC，已转成 ≤ 4096px 的 JPEG 发送（${formatBytes(file.size)}）')));
      }
    } on MediaChannelException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('分享失败：${e.message}')));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _shareSheet(BuildContext context) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('分享「${item.originalName ?? '这张照片'}」', style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            ListTile(
              leading: const IconTile(pastel: Pastel.mint, icon: Icons.chat_rounded, size: 40, iconSize: 20),
              title: const Text('发送到微信'),
              subtitle: const Text('直接打开微信，选好友或群'),
              onTap: () {
                Navigator.pop(ctx);
                _share(context, toWeChat: true);
              },
            ),
            ListTile(
              leading: const IconTile(pastel: Pastel.sky, icon: Icons.ios_share_rounded, size: 40, iconSize: 20),
              title: const Text('更多分享…'),
              subtitle: const Text('系统分享面板：朋友圈、QQ、保存到…'),
              onTap: () {
                Navigator.pop(ctx);
                _share(context, toWeChat: false);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    final f = _viewFile;
    if (f != null && f.existsSync()) {
      try {
        f.deleteSync();
      } on FileSystemException {
        // 启动时清空 amber-tmp
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final it = item;
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        backgroundColor: theme.colorScheme.surface,
        title: Text(it.originalName ?? '照片', style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '分享',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: item.originalAvailable && !_sharing ? () => _shareSheet(context) : null,
          ),
          IconButton(
            tooltip: '重新索引',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.read(indexingProvider.notifier).reindex(it),
          ),
          IconButton(
            tooltip: '从琥珀移除',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () async {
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
                await ref.read(libraryProvider.notifier).remove(it);
                ref.invalidate(libraryCountsProvider);
                if (context.mounted) Navigator.of(context).pop();
              }
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          AspectRatio(
            aspectRatio: (it.width != null && it.height != null && it.height! > 0) ? it.width! / it.height! : 4 / 3,
            child: ClipRRect(borderRadius: BorderRadius.circular(20), child: _buildImage(theme)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(formatDateTime(it.takenAt ?? it.importedAt), style: theme.textTheme.bodySmall)),
              if (it.labels.isNotEmpty)
                Text('${it.labels.length} 个标签', style: theme.textTheme.bodySmall),
            ],
          ),
          if (!it.originalAvailable) ...[
            const SizedBox(height: 12),
            const _Notice(pastel: Pastel.rose, icon: Icons.link_off_rounded, text: '原图已不可读（被删除、移动或授权失效）。缩略图、标签和语义向量仍可用；OCR 与大图查看不可用。'),
          ],
          if (_viewError != null) ...[
            const SizedBox(height: 12),
            _Notice(pastel: Pastel.rose, icon: Icons.broken_image_outlined, text: '无法解码原图：$_viewError'),
          ],
          const _SectionTitle('索引'),
          _StageRow(
            pastel: Pastel.sage,
            icon: Icons.category_rounded,
            label: '物体标签',
            sublabel: 'YOLO26n',
            status: it.yoloStatus,
            detail: _labels.isEmpty ? null : '${_labels.length} 个标签',
          ),
          _StageRow(
            pastel: Pastel.sky,
            icon: Icons.text_fields_rounded,
            label: '文字识别',
            sublabel: '中文 OCR',
            status: it.ocrStatus,
            detail: _ocr == null ? null : (_ocr!.isEmpty ? '未识别到文字' : '${_ocr!.length} 字'),
          ),
          _StageRow(
            pastel: Pastel.lavender,
            icon: Icons.auto_awesome_rounded,
            label: '语义向量',
            sublabel: 'PC Chinese-CLIP',
            status: it.embedStatus,
            detail: '用于「一句话搜索」',
            last: it.error == null,
          ),
          if (it.error != null)
            Padding(
              padding: const EdgeInsets.only(left: 50, bottom: 6),
              child: Text('最近错误：${it.error}', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
            ),
          if (_labels.isNotEmpty) ...[
            const _SectionTitle('识别到的物体'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in _labels)
                  PillTag(
                    '${labelZh((l['label'] as String?) ?? '')} ${(((l['confidence'] as num?)?.toDouble() ?? 0) * 100).toStringAsFixed(0)}%',
                    pastel: Pastel.sage,
                    icon: Icons.label_outline_rounded,
                  ),
              ],
            ),
          ],
          if (_ocr != null && _ocr!.isNotEmpty) ...[
            const _SectionTitle('识别到的文字'),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
              child: SelectableText(_ocr!, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
            ),
          ],
          const _SectionTitle('信息'),
          _InfoRows(rows: [
            ('拍摄时间', formatDateTime(it.takenAt)),
            ('添加时间', formatDateTime(it.importedAt)),
            ('尺寸', it.width != null && it.height != null ? '${it.width} × ${it.height}' : '未知'),
            ('大小', formatBytes(it.sizeBytes)),
            ('来源', switch (it.source) { 'saf' => '文件选择器', 'folder' => '文件夹', _ => '系统照片选择器' }),
            ('存储', '只保存引用 + 缩略图'),
          ]),
        ],
      ),
    );
  }

  Widget _buildImage(ThemeData theme) {
    final f = _viewFile;
    final it = item;
    if (f != null && f.existsSync()) {
      return GestureDetector(
        onTap: () => _openViewer(f),
        child: Hero(tag: 'photo-${it.id}', child: Image.file(f, fit: BoxFit.contain, gaplessPlayback: true)),
      );
    }
    final thumb = Image(
      image: thumbProvider(it),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: theme.colorScheme.onSurfaceVariant),
    );
    if (_loadingView) {
      return Stack(children: [Positioned.fill(child: Hero(tag: 'photo-${it.id}', child: thumb)), const Center(child: CircularProgressIndicator(strokeWidth: 2))]);
    }
    return Hero(tag: 'photo-${it.id}', child: thumb);
  }

  void _openViewer(File f) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) => _ViewerPage(
          file: f,
          item: item,
          onShare: (toWeChat) => _share(context, toWeChat: toWeChat),
        ),
      ),
    );
  }
}

/// 全屏看图：黑底、双指缩放 / 双击放大；底栏「发送到微信」「更多分享…」。
class _ViewerPage extends StatefulWidget {
  const _ViewerPage({required this.file, required this.item, required this.onShare});
  final File file;
  final MediaItem item;
  final void Function(bool toWeChat) onShare;

  @override
  State<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<_ViewerPage> {
  final _controller = TransformationController();
  bool _zoomed = false;
  bool _chromeVisible = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleZoom(TapDownDetails d) {
    if (_zoomed) {
      _zoomed = false;
      _controller.value = Matrix4.identity();
    } else {
      _zoomed = true;
      final size = MediaQuery.sizeOf(context);
      const scale = 2.5;
      final x = (size.width / 2 - d.localPosition.dx) * (scale - 1);
      final y = (size.height / 2 - d.localPosition.dy) * (scale - 1);
      _controller.value = Matrix4.identity()
        ..translateByDouble(x, y, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final it = widget.item;
    final info = it.width != null && it.height != null ? '${it.width} × ${it.height} · ${formatBytes(it.sizeBytes)}' : formatBytes(it.sizeBytes);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => setState(() => _chromeVisible = !_chromeVisible),
            onDoubleTapDown: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _controller,
              minScale: 1,
              maxScale: 8,
              child: Hero(tag: 'photo-${it.id}', child: Image.file(widget.file, fit: BoxFit.contain, gaplessPlayback: true)),
            ),
          ),
          if (_chromeVisible) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    BackButton(color: Colors.white, onPressed: () => Navigator.of(context).pop()),
                    Expanded(
                      child: Text(it.originalName ?? '照片', style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    IconButton(
                      tooltip: '分享',
                      color: Colors.white,
                      icon: const Icon(Icons.ios_share_rounded),
                      onPressed: () => _shareSheet(context),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$info · 双指缩放，双击放大', style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => widget.onShare(true),
                            icon: const Icon(Icons.chat_rounded, size: 18),
                            label: const Text('发送到微信'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => widget.onShare(false),
                            icon: const Icon(Icons.ios_share_rounded, size: 18),
                            label: const Text('更多分享…'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _shareSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const IconTile(pastel: Pastel.mint, icon: Icons.chat_rounded, size: 40, iconSize: 20),
              title: const Text('发送到微信'),
              onTap: () {
                Navigator.pop(ctx);
                widget.onShare(true);
              },
            ),
            ListTile(
              leading: const IconTile(pastel: Pastel.sky, icon: Icons.ios_share_rounded, size: 40, iconSize: 20),
              title: const Text('更多分享…'),
              onTap: () {
                Navigator.pop(ctx);
                widget.onShare(false);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.pastel, required this.icon, required this.text});
  final Pastel pastel;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = pastelOf(context, pastel);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.tint, borderRadius: BorderRadius.circular(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: p.deep)),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: p.deep, height: 1.5))),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 28, 4, 6),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

class _StageRow extends StatelessWidget {
  const _StageRow({
    required this.pastel,
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.status,
    this.detail,
    this.last = false,
  });
  final Pastel pastel;
  final IconData icon;
  final String label;
  final String sublabel;
  final StageStatus status;
  final String? detail;
  final bool last;

  static Pastel _statusPastel(StageStatus s) => switch (s) {
        StageStatus.done => Pastel.mint,
        StageStatus.running => Pastel.sky,
        StageStatus.error => Pastel.rose,
        _ => Pastel.peach,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              IconTile(pastel: pastel, icon: icon, size: 36, iconSize: 18),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 1),
                    Text([sublabel, ?detail].join(' · '), style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              PillTag(stageLabel(status), pastel: _statusPastel(status), dense: true),
            ],
          ),
        ),
        if (!last) const Hairline(indent: 50),
      ],
    );
  }
}

/// 平铺的键值行：左灰右深，发丝线分隔。
class _InfoRows extends StatelessWidget {
  const _InfoRows({required this.rows});
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 84, child: Text(rows[i].$1, style: theme.textTheme.bodySmall)),
                Expanded(child: Text(rows[i].$2, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500))),
              ],
            ),
          ),
          if (i != rows.length - 1) const Hairline(indent: 84),
        ],
      ],
    );
  }
}
