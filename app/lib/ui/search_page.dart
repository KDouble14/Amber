import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/search.dart';
import '../providers/app_providers.dart';
import 'detail_page.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(searchProvider);
    final settings = ref.watch(settingsProvider).value;
    final hasPc = settings?.hasPcConfig ?? false;
    final semantic = state.mode == SearchMode.semantic;

    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SearchBar(
                  controller: _controller,
                  hintText: semantic ? '一句话描述：去年夏天的海边、生日蛋糕…' : '猫、蛋糕、红绿灯、截图里的文字…',
                  leading: const Icon(Icons.search_rounded),
                  trailing: [
                    if (_controller.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _controller.clear();
                          setState(() {});
                          ref.read(searchProvider.notifier).run('');
                        },
                      ),
                  ],
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (q) => ref.read(searchProvider.notifier).run(q),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _ModeChip(
                      label: '本地',
                      icon: Icons.phone_android_rounded,
                      selected: !semantic,
                      onTap: () => ref.read(searchProvider.notifier).setMode(SearchMode.local),
                    ),
                    const SizedBox(width: 8),
                    _ModeChip(
                      label: '语义',
                      icon: Icons.auto_awesome_rounded,
                      selected: semantic,
                      onTap: () => ref.read(searchProvider.notifier).setMode(SearchMode.semantic),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: semantic && !hasPc
                          ? InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => ref.read(shellIndexProvider.notifier).set(2),
                              child: Text('先去设置里填 PC 服务 →', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface, decoration: TextDecoration.underline)),
                            )
                          : Text(
                              semantic ? '电脑开机、同一网络即可用' : '离线可用 · 物体 / 文字 / 日期',
                              style: theme.textTheme.bodySmall,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _DateChips(state: state),
              ],
            ),
          ),
          if (state.loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: state.error != null
                ? _ErrorBox(message: state.error!, hintResync: state.noEmbeddingsHint)
                : state.hits.isEmpty && !state.loading
                    ? _EmptyHint(state: state, onExample: (q) {
                        _controller.text = q;
                        setState(() {});
                        ref.read(searchProvider.notifier).run(q);
                      })
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                        itemCount: state.hits.length,
                        itemBuilder: (_, i) => _HitTile(hit: state.hits[i]),
                      ),
          ),
        ],
      ),
    );
  }
}

/// 本地 / 语义 切换：选中 = 淡琥珀底深字，未选 = 浅灰底。
class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = pastelOf(context, Pastel.amber);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: selected ? p.tint : theme.colorScheme.surface, borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: selected ? p.deep : theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? p.deep : theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateChips extends ConsumerWidget {
  const _DateChips({required this.state});
  final SearchState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final isToday = _sameRange(state.range, DateRange.day(now));
    final isMonth = state.range?.startMs == DateRange.month(now.year, now.month).startMs;
    final isYear = state.range?.startMs == DateRange.year(now.year).startMs;
    final isCustom = state.range != null && !isToday && !isMonth && !isYear;

    Widget chip(String label, bool selected, VoidCallback onTap) => FilterChip(
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          labelStyle: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? pastelOf(context, Pastel.amber).deep : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onSelected: (_) => onTap(),
        );

    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          chip('不限', state.range == null, () => ref.read(searchProvider.notifier).setRange(null)),
          const SizedBox(width: 8),
          chip('今天', isToday, () => ref.read(searchProvider.notifier).setRange(DateRange.day(now))),
          const SizedBox(width: 8),
          chip('本月', isMonth, () => ref.read(searchProvider.notifier).setRange(DateRange.month(now.year, now.month))),
          const SizedBox(width: 8),
          chip('今年', isYear, () => ref.read(searchProvider.notifier).setRange(DateRange.year(now.year))),
          const SizedBox(width: 8),
          chip(
            isCustom ? _describeRange(state.range!) : '自定义…',
            isCustom,
            () async {
              final picked = await showDateRangePicker(
                context: context,
                firstDate: DateTime(1990),
                lastDate: DateTime.now().add(const Duration(days: 1)),
              );
              if (picked != null) {
                final start = DateTime(picked.start.year, picked.start.month, picked.start.day);
                final end = DateTime(picked.end.year, picked.end.month, picked.end.day).add(const Duration(days: 1)).subtract(const Duration(milliseconds: 1));
                ref.read(searchProvider.notifier).setRange(DateRange(startMs: start.millisecondsSinceEpoch, endMs: end.millisecondsSinceEpoch));
              }
            },
          ),
        ],
      ),
    );
  }

  static bool _sameRange(DateRange? a, DateRange b) => a != null && a.startMs == b.startMs && a.endMs == b.endMs;

  static String _describeRange(DateRange r) {
    final s = DateTime.fromMillisecondsSinceEpoch(r.startMs!);
    final e = DateTime.fromMillisecondsSinceEpoch(r.endMs!);
    return '${s.year}/${s.month}/${s.day}–${e.year}/${e.month}/${e.day}';
  }
}

class _ErrorBox extends ConsumerWidget {
  const _ErrorBox({required this.message, required this.hintResync});
  final String message;
  final bool hintResync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SoftCard(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: IconRow(
              icon: Icons.info_outline_rounded,
              pastel: Pastel.rose,
              title: message,
              iconTileSize: 36,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: hintResync ? SoftButton(label: '立即同步', icon: Icons.sync_rounded, onPressed: () => ref.read(embedSyncProvider.notifier).sync()) : null,
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.state, required this.onExample});
  final SearchState state;
  final ValueChanged<String> onExample;

  static const _localExamples = ['猫', '蛋糕', '截图', '红绿灯'];
  static const _semanticExamples = ['海边的日落', '生日蛋糕', '一只猫'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = state.mode == SearchMode.semantic;
    final String text;
    if (state.query.isEmpty && state.range == null) {
      text = semantic ? '用一句话描述画面，PC 上的 Chinese-CLIP 帮你找相似的照片' : '搜物体标签、图片里的文字或日期，完全离线';
    } else {
      text = semantic ? '没有找到相似的照片' : '没有匹配的照片';
    }
    final examples = state.query.isEmpty && state.range == null ? (semantic ? _semanticExamples : _localExamples) : const <String>[];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyGlyph(pastel: semantic ? Pastel.lavender : Pastel.sky, icon: semantic ? Icons.auto_awesome_rounded : Icons.phonelink_setup_rounded, size: 84),
            const SizedBox(height: 24),
            Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.6)),
            if (examples.isNotEmpty) ...[
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final q in examples)
                    ActionChip(
                      label: Text(q),
                      avatar: const Icon(Icons.north_west_rounded, size: 14),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onExample(q),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HitTile extends ConsumerWidget {
  const _HitTile({required this.hit});
  final SearchHit hit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final it = hit.item;
    // 命中原因 → (文案, 粉彩)：标签 → 鼠尾草，文字 → 天蓝；语义相似度单独放右上角
    final reasonTags = <(String, Pastel)>[
      for (final r in hit.reasons)
        if (r.label != null) ('标签：${r.label}', Pastel.sage)
        else if (r.ocrSnippet != null) ('文字：${r.ocrSnippet}', Pastel.sky),
    ];
    final similarity = hit.reasons.map((r) => r.score).whereType<double>().fold<double?>(null, (a, b) => a == null ? b : (a > b ? a : b));
    final hasOcr = hit.reasons.any((r) => r.ocrSnippet != null) && it.ocrText != null && it.ocrText!.isNotEmpty;

    return SoftCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetailPage(item: it))),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 84,
                  height: 84,
                  child: Image(
                    image: thumbProvider(it),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              it.originalName ?? '照片',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (similarity != null)
                            PillTag('相似度 ${(similarity * 100).toStringAsFixed(0)}%', pastel: Pastel.amber, dense: true),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(formatDateTime(it.takenAt ?? it.importedAt), style: theme.textTheme.bodySmall),
                      if (reasonTags.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [for (final (text, pastel) in reasonTags) PillTag(text, pastel: pastel, dense: true)],
                        ),
                      ],
                      if (hasOcr) ...[
                        const SizedBox(height: 8),
                        Text(it.ocrText!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(height: 1.45)),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              const Padding(padding: EdgeInsets.only(top: 30), child: Chevron()),
            ],
          ),
        ),
      ),
    );
  }
}
