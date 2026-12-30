import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';
import '../providers/app_providers.dart';
import '../services/label_aliases.dart';
import '../services/media_channel.dart';
import 'format.dart';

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
    // 大图查看：一次性临时文件（≤2048），离开页面即删
    if (again.originalAvailable) {
      setState(() {
        _loadingView = true;
      });
      try {
        final cache = await ref.read(cacheDirProvider.future);
        // 放在 amber-tmp/ 里：进程被杀来不及 dispose 时，下次启动 clearTempDir 会兜底清掉
        final tmpDir = await MediaChannel.tempDir(cache);
        final tmp = '${tmpDir.path}${Platform.pathSeparator}view_${again.id}.jpg';
        await channel.decodeSampled(again.uri, tmp, maxEdge: 2048, quality: 92);
        if (!mounted) return;
        setState(() {
          _viewFile = File(tmp);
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
      appBar: AppBar(
        title: Text(it.originalName ?? '照片'),
        actions: [
          IconButton(
            tooltip: '重新索引',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.read(indexingProvider.notifier).reindex(it),
          ),
          IconButton(
            tooltip: '从琥珀移除',
            icon: const Icon(Icons.delete_outline),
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
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AspectRatio(
            aspectRatio: (it.width != null && it.height != null && it.height! > 0)
                ? it.width! / it.height!
                : 4 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: _buildImage(theme),
            ),
          ),
          const SizedBox(height: 16),
          if (!it.originalAvailable) _Notice(color: theme.colorScheme.errorContainer, icon: Icons.link_off, text: '原图已不可读（被删除、移动或授权失效）。缩略图、标签和语义向量仍可用；OCR 与大图查看不可用。'),
          if (_viewError != null) _Notice(color: theme.colorScheme.errorContainer, icon: Icons.broken_image_outlined, text: '无法解码原图：$_viewError'),
          _Section(
            title: '信息',
            rows: [
              ('拍摄时间', formatDateTime(it.takenAt)),
              ('添加时间', formatDateTime(it.importedAt)),
              ('尺寸', it.width != null && it.height != null ? '${it.width} × ${it.height}' : '未知'),
              ('大小', formatBytes(it.sizeBytes)),
              ('来源', it.source == 'saf' ? '文件选择器（SAF）' : '系统照片选择器'),
              ('存储', '只保存引用 + 缩略图，不复制原图'),
            ],
          ),
          _Section(
            title: '索引状态',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StageRow(label: '物体标签（YOLO26n）', status: it.yoloStatus, detail: _labels.isEmpty ? null : '${_labels.length} 个标签'),
                _StageRow(label: '文字识别（中文 OCR）', status: it.ocrStatus, detail: _ocr == null ? null : (_ocr!.isEmpty ? '未识别到文字' : '${_ocr!.length} 字')),
                _StageRow(label: '语义向量（PC Chinese-CLIP）', status: it.embedStatus, detail: '用于「一句话搜索」'),
                if (it.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('最近错误：${it.error}', style: TextStyle(color: theme.colorScheme.error)),
                  ),
              ],
            ),
          ),
          if (_labels.isNotEmpty)
            _Section(
              title: '识别到的物体',
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final l in _labels)
                    Chip(
                      label: Text(labelZh((l['label'] as String?) ?? '')),
                      avatar: Tooltip(
                        message: '${(l['label'] as String?) ?? ''} · 置信度 ${(((l['confidence'] as num?)?.toDouble() ?? 0) * 100).toStringAsFixed(0)}%',
                        child: const Icon(Icons.label_outline, size: 18),
                      ),
                    ),
                ],
              ),
            ),
          if (_ocr != null && _ocr!.isNotEmpty)
            _Section(
              title: '识别到的文字',
              child: SelectableText(_ocr!, style: theme.textTheme.bodyMedium),
            ),
          if (_ocr != null && _ocr!.isEmpty)
            const _Section(title: '识别到的文字', child: Text('（无）', style: TextStyle(fontStyle: FontStyle.italic))),
        ],
      ),
    );
  }

  Widget _buildImage(ThemeData theme) {
    final f = _viewFile;
    if (f != null && f.existsSync()) {
      return InteractiveViewer(
        maxScale: 4,
        child: Image.file(f, fit: BoxFit.contain, gaplessPlayback: true),
      );
    }
    final thumb = Image(
      image: thumbProvider(item),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );
    if (_loadingView) {
      return Stack(
        children: [
          Positioned.fill(child: thumb),
          const Center(child: CircularProgressIndicator()),
        ],
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: thumb),
        if (!item.originalAvailable)
          Positioned(
            left: 8,
            bottom: 8,
            child: Chip(
              avatar: const Icon(Icons.link_off, size: 16),
              label: const Text('原图不可用，显示缩略图'),
              visualDensity: VisualDensity.compact,
            ),
          ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.color, required this.icon, required this.text});
  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
          ],
        ),
      );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.child, this.rows});
  final String title;
  final Widget? child;
  final List<(String, String)>? rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (rows != null)
              Table(
                columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                children: [
                  for (final (k, v) in rows!)
                    TableRow(children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 12, bottom: 4),
                        child: Text(k, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                      ),
                      Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(v)),
                    ]),
                ],
              ),
            ?child,
          ],
        ),
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  const _StageRow({required this.label, required this.status, this.detail});
  final String label;
  final StageStatus status;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            switch (status) {
              StageStatus.done => Icons.check_circle,
              StageStatus.error => Icons.error,
              StageStatus.running => Icons.sync,
              _ => Icons.remove_circle_outline,
            },
            size: 18,
            color: stageColor(status, context),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
          Text(stageLabel(status), style: Theme.of(context).textTheme.bodySmall),
          if (detail != null) ...[
            const SizedBox(width: 8),
            Text(detail!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}
