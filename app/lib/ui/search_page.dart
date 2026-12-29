import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/search.dart';
import '../providers/app_providers.dart';
import '../services/label_aliases.dart';
import 'detail_page.dart';
import 'format.dart';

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

    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SearchBar(
                  controller: _controller,
                  hintText: state.mode == SearchMode.local ? '猫、蛋糕、红绿灯、截图里的文字…' : '一句话描述：去年夏天的海边、生日蛋糕…',
                  leading: const Icon(Icons.search),
                  onSubmitted: (q) => ref.read(searchProvider.notifier).run(q),
                  trailing: [
                    if (_controller.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _controller.clear();
                          ref.read(searchProvider.notifier).run('');
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SegmentedButton<SearchMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: SearchMode.local, label: Text('本地'), icon: Icon(Icons.phone_android, size: 16)),
                        ButtonSegment(value: SearchMode.semantic, label: Text('语义'), icon: Icon(Icons.auto_awesome, size: 16)),
                      ],
                      selected: {state.mode},
                      onSelectionChanged: (s) => ref.read(searchProvider.notifier).setMode(s.first),
                    ),
                    const SizedBox(width: 8),
                    if (state.mode == SearchMode.semantic && !hasPc)
                      Expanded(
                        child: ActionChip(
                          avatar: const Icon(Icons.settings_outlined, size: 16),
                          label: const Text('先配置 PC 服务'),
                          onPressed: () => _openSettings(context),
                        ),
                      )
                    else
                      Expanded(
                        child: Text(
                          state.mode == SearchMode.local ? '离线可用：物体标签、图片里的文字、日期' : '需要电脑开机并在同一网络',
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _DateChips(state: state),
              ],
            ),
          ),
          if (state.loading) const LinearProgressIndicator(),
          if (state.error != null)
            _ErrorBox(message: state.error!, hintResync: state.noEmbeddingsHint),
          Expanded(
            child: state.hits.isEmpty && !state.loading
                ? _EmptyHint(state: state)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: state.hits.length,
                    itemBuilder: (_, i) => _HitTile(hit: state.hits[i]),
                  ),
          ),
        ],
      ),
    );
  }

  void _openSettings(BuildContext context) {
    ref.read(shellIndexProvider.notifier).set(2);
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
          onSelected: (_) => onTap(),
        );

    return Wrap(
      spacing: 8,
      children: [
        chip('不限', state.range == null, () => ref.read(searchProvider.notifier).setRange(null)),
        chip('今天', isToday, () => ref.read(searchProvider.notifier).setRange(DateRange.day(now))),
        chip('本月', isMonth, () => ref.read(searchProvider.notifier).setRange(DateRange.month(now.year, now.month))),
        chip('今年', isYear, () => ref.read(searchProvider.notifier).setRange(DateRange.year(now.year))),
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
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: cs.errorContainer,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: cs.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: TextStyle(color: cs.onErrorContainer))),
          if (hintResync)
            TextButton(
              onPressed: () => ref.read(embedSyncProvider.notifier).sync(),
              child: const Text('立即同步'),
            ),
        ],
      ),
    );
  }
}

class _EmptyHint extends ConsumerWidget {
  const _EmptyHint({required this.state});
  final SearchState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final String text;
    if (state.query.isEmpty && state.range == null) {
      text = state.mode == SearchMode.local
          ? '试试：猫、狗狗、车、蛋糕、红绿灯、生日、截图里的文字…\n\n离线可用，不需要电脑。'
          : '试试：去年夏天的海边、生日蛋糕、下雨天的街道…\n\n语义搜索需要 PC 上的编码服务在线。';
    } else {
      text = state.mode == SearchMode.local ? '没有匹配的照片' : '没有找到相似的照片';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(state.mode == SearchMode.local ? Icons.phonelink_setup_outlined : Icons.auto_awesome_outlined, size: 56, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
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
    final reasons = hit.reasons.map((r) => r.describe()).where((s) => s.isNotEmpty).toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetailPage(item: it))),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      it.originalName ?? '照片',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatDateTime(it.takenAt ?? it.importedAt),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    if (reasons.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final r in reasons)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(r, style: theme.textTheme.bodySmall),
                            ),
                        ],
                      ),
                    ],
                    if (it.labels.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        it.labels.map(labelZh).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                    if (hit.reasons.any((r) => r.ocrSnippet != null) && it.ocrText != null && it.ocrText!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        it.ocrText!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
