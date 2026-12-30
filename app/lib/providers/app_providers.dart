import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/database.dart';
import '../models/media_item.dart';
import '../models/search.dart';
import '../services/embedding_sync_service.dart';
import '../services/import_service.dart';
import '../services/indexing_service.dart';
import '../services/media_channel.dart';
import '../services/ocr_service.dart';
import '../services/pc_client.dart';
import '../services/search_service.dart';
import '../services/settings.dart';
import '../services/yolo_service.dart';

// ============================================================ 基础设施 ============

/// 当前选中的底部 Tab（0 图库 / 1 搜索 / 2 设置），页面之间可以互相跳转。
class ShellIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void set(int i) => state = i;
}

final shellIndexProvider = NotifierProvider<ShellIndexNotifier, int>(ShellIndexNotifier.new);

final settingsProvider = FutureProvider<Settings>((ref) => Settings.load());

final mediaChannelProvider = Provider<MediaChannel>((ref) => MediaChannel());

final appSupportDirProvider = FutureProvider<Directory>((ref) => getApplicationSupportDirectory());

final cacheDirProvider = FutureProvider<Directory>((ref) => getTemporaryDirectory());

final thumbsDirProvider = FutureProvider<Directory>((ref) async {
  final support = await ref.watch(appSupportDirProvider.future);
  return MediaChannel.thumbsDir(support);
});

final dbProvider = FutureProvider<AmberDatabase>((ref) async {
  final dir = await ref.watch(appSupportDirProvider.future);
  final db = await AmberDatabase.open(p.join(dir.path, 'amber.db'));
  ref.onDispose(db.close);
  return db;
});

final yoloServiceProvider = Provider<YoloService>((ref) {
  final s = ref.watch(settingsProvider).value;
  final svc = YoloService(modelId: s?.yoloModel ?? 'yolo26n', useGpu: s?.yoloUseGpu ?? false);
  ref.onDispose(svc.dispose);
  return svc;
});

final ocrServiceProvider = Provider<OcrService>((ref) {
  final svc = OcrService();
  ref.onDispose(svc.dispose);
  return svc;
});

final importServiceProvider = FutureProvider<ImportService>((ref) async {
  final db = await ref.watch(dbProvider.future);
  final thumbs = await ref.watch(thumbsDirProvider.future);
  final settings = await ref.watch(settingsProvider.future);
  return ImportService(
    db: db,
    channel: ref.watch(mediaChannelProvider),
    settings: settings,
    thumbsDir: thumbs,
  );
});

final indexingServiceProvider = FutureProvider<IndexingService>((ref) async {
  final db = await ref.watch(dbProvider.future);
  final settings = await ref.watch(settingsProvider.future);
  final cache = await ref.watch(cacheDirProvider.future);
  return IndexingService(
    db: db,
    channel: ref.watch(mediaChannelProvider),
    yolo: ref.watch(yoloServiceProvider),
    ocr: ref.watch(ocrServiceProvider),
    settings: settings,
    cacheDir: cache,
  );
});

final embeddingSyncServiceProvider = FutureProvider<EmbeddingSyncService>((ref) async {
  final db = await ref.watch(dbProvider.future);
  final settings = await ref.watch(settingsProvider.future);
  return EmbeddingSyncService(db: db, settings: settings);
});

final searchServiceProvider = FutureProvider<SearchService>((ref) async {
  final db = await ref.watch(dbProvider.future);
  final settings = await ref.watch(settingsProvider.future);
  return SearchService(db, settings);
});

/// 当前配置下的 PC 客户端；未配置时为 null。
final pcClientProvider = Provider<PcClient?>((ref) {
  final s = ref.watch(settingsProvider).value;
  if (s == null || !s.hasPcConfig) return null;
  final c = PcClient(s.pcBaseUrl, s.pcToken);
  ref.onDispose(c.close);
  return c;
});

// ============================================================ 图库 ================

class LibraryNotifier extends AsyncNotifier<List<MediaItem>> {
  @override
  Future<List<MediaItem>> build() async {
    final db = await ref.watch(dbProvider.future);
    return db.allMedia();
  }

  Future<void> reload() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async => (await ref.read(dbProvider.future)).allMedia());
  }

  Future<void> remove(MediaItem item) async {
    final importer = await ref.read(importServiceProvider.future);
    await importer.removeMedia(item);
    await reload();
  }

  Future<void> clearLibrary() async {
    final importer = await ref.read(importServiceProvider.future);
    await importer.clearLibrary();
    await reload();
  }

  /// 懒检查原图可读性（详情页打开时调用）；有变化就刷新列表。
  Future<void> refreshAvailability(MediaItem item) async {
    final importer = await ref.read(importServiceProvider.future);
    if (await importer.refreshAvailability(item)) await reload();
  }
}

final libraryProvider = AsyncNotifierProvider<LibraryNotifier, List<MediaItem>>(LibraryNotifier.new);

/// 统计：待处理数、待同步数、原图不可用数。
final libraryCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  // 依赖 library 以便图库刷新时一起刷新
  await ref.watch(libraryProvider.future);
  final db = await ref.read(dbProvider.future);
  return db.counts();
});

// ============================================================ 导入 ================

class ImportState {
  const ImportState({
    this.picking = false,
    this.importing = false,
    this.done = 0,
    this.total = 0,
    this.report,
    this.error,
  });

  final bool picking;
  final bool importing;
  final int done;
  final int total;
  final ImportReport? report;
  final String? error;

  bool get busy => picking || importing;
  double? get fraction => total == 0 ? null : done / total;
}

class ImportNotifier extends Notifier<ImportState> {
  @override
  ImportState build() => const ImportState();

  /// 打开系统选择器 → 导入 → 触发本地索引。返回导入报告（取消时为 null）。
  Future<ImportReport?> pickAndImport() async {
    if (state.busy) return null;
    final settings = await ref.read(settingsProvider.future);
    final channel = ref.read(mediaChannelProvider);
    state = const ImportState(picking: true);
    final List<PickedRef> refs;
    try {
      refs = await channel.pickImages(useSaf: settings.useSafPicker);
    } on MediaChannelException catch (e) {
      state = ImportState(error: '打开选择器失败：${e.message}');
      return null;
    }
    if (refs.isEmpty) {
      state = const ImportState();
      return null;
    }
    state = ImportState(importing: true, total: refs.length);
    final importer = await ref.read(importServiceProvider.future);
    final report = await importer.importRefs(refs, onProgress: (done, total) {
      state = state.copyWith(done: done, total: total);
    });
    state = state.copyWith(importing: false, report: report);
    ref.invalidate(libraryProvider);
    // 新增的照片立刻开始本地索引（前台串行）
    if (report.added > 0) {
      await ref.read(indexingProvider.notifier).run();
    }
    // 如果配了 PC，顺手尝试同步 embedding（失败不打扰：状态留在 pending）
    if (report.added > 0 && settings.hasPcConfig) {
      await ref.read(embedSyncProvider.notifier).sync(quiet: true);
    }
    ref.invalidate(libraryProvider);
    return report;
  }

  void dismissReport() {
    state = const ImportState();
  }
}

extension on ImportState {
  ImportState copyWith({bool? importing, int? done, int? total, ImportReport? report, String? error}) => ImportState(
        picking: picking,
        importing: importing ?? this.importing,
        done: done ?? this.done,
        total: total ?? this.total,
        report: report ?? this.report,
        error: error ?? this.error,
      );
}

final importProvider = NotifierProvider<ImportNotifier, ImportState>(ImportNotifier.new);

// ============================================================ 索引流水线 ===========

class IndexingNotifier extends Notifier<IndexProgress> {
  @override
  IndexProgress build() => IndexProgress.idle;

  /// 处理所有待办；已在运行则直接返回。
  Future<void> run() async {
    if (state.running) return;
    state = state.copyWith(running: true);
    try {
      final svc = await ref.read(indexingServiceProvider.future);
      if (svc.isRunning) return;
      await svc.runPendingWork(onProgress: (p) => state = p);
    } finally {
      state = state.copyWith(running: false, clearCurrent: true);
      ref.invalidate(libraryProvider);
    }
  }

  /// 重跑某一条（详情页「重新索引」）：三个状态置回 pending 后跑。
  Future<void> reindex(MediaItem item) async {
    final db = await ref.read(dbProvider.future);
    await db.updateMediaFields(item.id, {
      Schema.colYoloStatus: StageStatus.pending.code,
      Schema.colOcrStatus: StageStatus.pending.code,
      Schema.colError: null,
    });
    ref.invalidate(libraryProvider);
    await run();
  }
}

final indexingProvider = NotifierProvider<IndexingNotifier, IndexProgress>(IndexingNotifier.new);

// ============================================================ embedding 同步 ========

class SyncState {
  const SyncState({this.syncing = false, this.done = 0, this.total = 0, this.report, this.error});
  final bool syncing;
  final int done;
  final int total;
  final SyncReport? report;
  final String? error;
  bool get hasError => error != null;
}

class EmbedSyncNotifier extends Notifier<SyncState> {
  @override
  SyncState build() => const SyncState();

  Future<SyncReport?> sync({bool quiet = false}) async {
    if (state.syncing) return null;
    state = const SyncState(syncing: true);
    try {
      final svc = await ref.read(embeddingSyncServiceProvider.future);
      final r = await svc.sync(onProgress: (done, total) => state = SyncState(syncing: true, done: done, total: total));
      state = SyncState(report: r, error: quiet ? null : r.message);
      ref.invalidate(libraryProvider);
      return r;
    } on PcException catch (e) {
      state = SyncState(error: quiet ? null : e.message);
      return null;
    } on StateError catch (e) {
      state = SyncState(error: quiet ? null : e.message);
      return null;
    } catch (e) {
      state = SyncState(error: quiet ? null : '$e');
      return null;
    }
  }

  Future<void> resyncAll() async {
    final svc = await ref.read(embeddingSyncServiceProvider.future);
    await svc.invalidateAll();
    ref.invalidate(libraryProvider);
    await sync();
  }

  void dismiss() => state = const SyncState();
}

final embedSyncProvider = NotifierProvider<EmbedSyncNotifier, SyncState>(EmbedSyncNotifier.new);

// ============================================================ PC 连接状态 =========

class PcStatus {
  const PcStatus({this.checking = false, this.health, this.error, this.latencyMs});
  final bool checking;
  final PcHealth? health;
  final String? error;
  final int? latencyMs;
  bool get online => health != null && health!.ok;
}

class PcStatusNotifier extends Notifier<PcStatus> {
  @override
  PcStatus build() => const PcStatus();

  /// 用给定的地址/token 测试（设置页输入后即可测，不必先保存）。
  Future<PcStatus> test({String? baseUrl, String? token}) async {
    state = const PcStatus(checking: true);
    final s = await ref.read(settingsProvider.future);
    final url = baseUrl ?? s.pcBaseUrl;
    final tk = token ?? s.pcToken;
    if (!url.startsWith(RegExp(r'https?://')) || tk.isEmpty) {
      state = PcStatus(error: '请填写完整的 http://<IP>:8000 地址和 token');
      return state;
    }
    final client = PcClient(url, tk, timeout: const Duration(seconds: 8));
    final sw = Stopwatch()..start();
    try {
      final h = await client.health();
      state = PcStatus(health: h, latencyMs: sw.elapsedMilliseconds);
    } on PcException catch (e) {
      state = PcStatus(error: e.message, latencyMs: sw.elapsedMilliseconds);
    } finally {
      client.close();
    }
    return state;
  }
}

final pcStatusProvider = NotifierProvider<PcStatusNotifier, PcStatus>(PcStatusNotifier.new);

// ============================================================ 搜索 ================

class SearchState {
  const SearchState({
    this.mode = SearchMode.local,
    this.query = '',
    this.range,
    this.loading = false,
    this.hits = const [],
    this.error,
    this.noEmbeddingsHint = false,
  });

  final SearchMode mode;
  final String query;
  final DateRange? range;
  final bool loading;
  final List<SearchHit> hits;
  final String? error;
  final bool noEmbeddingsHint;
}

class SearchNotifier extends Notifier<SearchState> {
  @override
  SearchState build() => const SearchState();

  void setMode(SearchMode m) => state = SearchState(mode: m, query: state.query, range: state.range);

  void setRange(DateRange? r) {
    state = SearchState(mode: state.mode, query: state.query, range: r);
    if (state.query.trim().isNotEmpty || r != null) run(state.query);
  }

  Future<void> run(String query) async {
    final q = query.trim();
    if (q.isEmpty && state.range == null) {
      state = SearchState(mode: state.mode, range: state.range);
      return;
    }
    state = SearchState(mode: state.mode, query: q, range: state.range, loading: true);
    final svc = await ref.read(searchServiceProvider.future);
    try {
      if (state.mode == SearchMode.local) {
        final hits = await svc.localSearch(svc.parse(q, dateRange: state.range));
        state = SearchState(mode: state.mode, query: q, range: state.range, hits: hits);
      } else {
        final hits = await svc.semanticSearch(q);
        state = SearchState(mode: state.mode, query: q, range: state.range, hits: hits);
      }
    } on SearchException catch (e) {
      state = SearchState(
        mode: state.mode,
        query: q,
        range: state.range,
        error: e.message,
        noEmbeddingsHint: e.code == 'no_embeddings' || e.code == 'model_mismatch',
      );
    } catch (e) {
      state = SearchState(mode: state.mode, query: q, range: state.range, error: '$e');
    }
  }
}

final searchProvider = NotifierProvider<SearchNotifier, SearchState>(SearchNotifier.new);

// ============================================================ 启动任务 ============

/// 启动时：清空一次性缓存；按 pending 状态续跑索引；PC 可达则同步 embedding。
Future<void> bootstrap(WidgetRef ref) async {
  try {
    final cache = await ref.read(cacheDirProvider.future);
    await MediaChannel.clearTempDir(cache);
  } on Exception {
    // ignore
  }
  await ref.read(indexingProvider.notifier).run();
  final settings = await ref.read(settingsProvider.future);
  if (settings.hasPcConfig) {
    await ref.read(embedSyncProvider.notifier).sync(quiet: true);
  }
}
