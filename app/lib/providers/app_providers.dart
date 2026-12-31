import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/vector_codec.dart';
import '../db/database.dart';
import '../models/media_item.dart';
import '../models/search.dart';
import '../services/embedding_sync_service.dart';
import '../services/import_service.dart';
import '../services/indexing_service.dart';
import '../services/media_channel.dart';
import '../services/ocr_service.dart';
import '../services/onnx_text_encoder.dart';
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

final onnxEncoderProvider = FutureProvider<OnnxTextEncoder>((ref) async {
  final support = await ref.watch(appSupportDirProvider.future);
  final enc = OnnxTextEncoder(Directory(p.join(support.path, 'models')));
  await enc.init();
  return enc;
});

/// 对齐测试用的固定句子：PC 向量 vs 端上向量的余弦（M4 验收项）。
const kOnnxProbeTexts = [
  '一张粉色的图片', '粉色头发', '一只猫', '去年夏天的海边', '生日蛋糕', 'app图标', '卡通', '截图里的文字',
  'Hello World 2024', '一张截图', '红绿灯', '晚上十点的城市街头，霓虹灯招牌，下雨，行人打着伞',
];

class OnnxDiagnostics {
  const OnnxDiagnostics({required this.n, required this.cosMin, required this.cosMean, required this.firstMs, required this.avgMs, required this.maxMs});
  final int n;
  final double cosMin;
  final double cosMean;
  final int firstMs; // 加载后第一次推理（含算子预热）
  final int avgMs; // 之后 10 次单条查询
  final int maxMs;
}

/// 端上文字编码器的状态：本地有没有模型、加载了没、下载进度、诊断结果。
class OnnxState {
  const OnnxState({this.localName, this.meta, this.loaded = false, this.loadMs = 0, this.pssDeltaMb, this.busy = false, this.progress = 0, this.error, this.diag});
  final String? localName;
  final OnnxMeta? meta;
  final bool loaded;
  final int loadMs;
  final int? pssDeltaMb; // 加载后进程多占的内存
  final bool busy;
  final double progress;
  final String? error;
  final OnnxDiagnostics? diag;

  OnnxState copyWith({String? localName, OnnxMeta? meta, bool? loaded, int? loadMs, int? pssDeltaMb, bool? busy, double? progress, String? error, OnnxDiagnostics? diag, bool clearError = false}) =>
      OnnxState(
        localName: localName ?? this.localName,
        meta: meta ?? this.meta,
        loaded: loaded ?? this.loaded,
        loadMs: loadMs ?? this.loadMs,
        pssDeltaMb: pssDeltaMb ?? this.pssDeltaMb,
        busy: busy ?? this.busy,
        progress: progress ?? this.progress,
        error: clearError ? null : error ?? this.error,
        diag: diag ?? this.diag,
      );
}

class OnnxNotifier extends Notifier<OnnxState> {
  @override
  OnnxState build() {
    Future.microtask(_bootstrap);
    return const OnnxState();
  }

  Future<void> _bootstrap() async {
    await refresh();
    final s = await ref.read(settingsProvider.future);
    if (s.onnxSemantic && state.localName != null) {
      try {
        await load();
      } on Exception catch (e) {
        state = state.copyWith(error: e.toString(), busy: false);
      }
    }
  }

  Future<void> refresh() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    final s = await ref.read(settingsProvider.future);
    final local = await enc.localModel(enc.isLoaded ? enc.loadedName : s.onnxModel);
    state = OnnxState(
      localName: local?.name,
      meta: local?.meta,
      loaded: enc.isLoaded,
      loadMs: enc.loadMs,
      pssDeltaMb: enc.pssDeltaKb == null ? null : (enc.pssDeltaKb! / 1024).round(),
      diag: state.diag,
    );
  }

  /// 从 PC 下载偏好的模型（先写 .part，sha256 对得上才落地）。
  Future<void> download() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    final settings = await ref.read(settingsProvider.future);
    final client = ref.read(pcClientProvider);
    if (client == null) {
      state = state.copyWith(error: '请先在上面配置 PC 地址和 token（模型从 PC 导出的目录下载）', clearError: false);
      return;
    }
    state = state.copyWith(busy: true, progress: 0, clearError: true);
    try {
      await enc.download(client, settings.onnxModel, onProgress: (r, t) => state = state.copyWith(progress: t > 0 ? r / t : 0));
      await refresh();
    } on Exception catch (e) {
      state = state.copyWith(error: '下载失败：$e');
    } finally {
      state = state.copyWith(busy: false, progress: 0);
    }
  }

  Future<void> load() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    final settings = await ref.read(settingsProvider.future);
    state = state.copyWith(busy: true, clearError: true);
    try {
      await enc.load(settings.onnxModel);
      await refresh();
    } on Exception catch (e) {
      state = state.copyWith(error: '加载失败：$e');
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<void> unload() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    await enc.unload();
    await refresh();
  }

  Future<void> delete() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    final name = state.localName;
    if (name != null) await enc.delete(name);
    await refresh();
  }

  /// 对齐 + 延迟：PC 向量当参考，端上向量逐条算余弦；再计 10 次单条推理耗时。
  Future<void> diagnose() async {
    final enc = await ref.read(onnxEncoderProvider.future);
    final client = ref.read(pcClientProvider);
    if (client == null || !enc.isLoaded) {
      state = state.copyWith(error: '需要先配置 PC 并加载模型');
      return;
    }
    state = state.copyWith(busy: true, clearError: true);
    try {
      final pc = <Float32List>[];
      for (final t in kOnnxProbeTexts) {
        pc.add(l2Normalize(Float32List.fromList(await client.embedText(t))));
      }
      final sw = Stopwatch()..start();
      final mine = await enc.embedAll(kOnnxProbeTexts);
      final firstMs = sw.elapsedMilliseconds;
      final cos = [for (var i = 0; i < pc.length; i++) cosine(pc[i], mine[i])];
      final times = <int>[];
      for (var i = 0; i < 10; i++) {
        sw
          ..reset()
          ..start();
        await enc.embedNormalized(kOnnxProbeTexts[i % kOnnxProbeTexts.length]);
        times.add(sw.elapsedMilliseconds);
      }
      final avg = times.reduce((a, b) => a + b) / times.length;
      state = state.copyWith(
        diag: OnnxDiagnostics(
          n: cos.length,
          cosMin: cos.reduce((a, b) => a < b ? a : b),
          cosMean: cos.reduce((a, b) => a + b) / cos.length,
          firstMs: firstMs,
          avgMs: avg.round(),
          maxMs: times.reduce((a, b) => a > b ? a : b),
        ),
      );
    } on Exception catch (e) {
      state = state.copyWith(error: '诊断失败：$e');
    } finally {
      state = state.copyWith(busy: false);
    }
  }
}

final onnxProvider = NotifierProvider<OnnxNotifier, OnnxState>(OnnxNotifier.new);

final searchServiceProvider = FutureProvider<SearchService>((ref) async {
  final db = await ref.watch(dbProvider.future);
  final settings = await ref.watch(settingsProvider.future);
  return SearchService(db, settings, onnx: await ref.watch(onnxEncoderProvider.future));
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
    return _importRefs(refs);
  }

  /// 选一个文件夹（相册分类）→ 整个导入。整棵树只占 1 条持久授权；之后可用 [rescanFolder] 增量导入。
  Future<ImportReport?> importFromFolder() async {
    if (state.busy) return null;
    final channel = ref.read(mediaChannelProvider);
    state = const ImportState(picking: true);
    final FolderRef? folder;
    try {
      folder = await channel.pickFolder();
    } on MediaChannelException catch (e) {
      state = ImportState(error: '打开文件夹选择器失败：${e.message}');
      return null;
    }
    if (folder == null) {
      state = const ImportState();
      return null;
    }
    final listing = await _guardedListing(folder);
    if (listing == null) return null;
    final report = await _importRefs(listing);
    if (report != null) {
      final picked = folder;
      final settings = await ref.read(settingsProvider.future);
      final folders = settings.folders.where((f) => f.uri != picked.uri).toList()..add(picked);
      await settings.setFolders(folders);
      ref.invalidate(settingsProvider);
    }
    return report;
  }

  /// 重新扫描一个已导入的文件夹：只在库里没有的 URI 才会处理（按 URI 去重，不重新哈希）。
  Future<ImportReport?> rescanFolder(FolderRef folder) async {
    if (state.busy) return null;
    final listing = await _guardedListing(folder);
    if (listing == null) return null;
    return _importRefs(listing);
  }

  /// 列文件夹；失败（授权被收回 / 文件夹被删）时把错误放进状态条，不让 busy 卡死。
  Future<List<PickedRef>?> _guardedListing(FolderRef folder) async {
    try {
      return await _listFolder(folder);
    } on MediaChannelException catch (e) {
      // 刚拿到的树授权不会记进 folders，这里顺手还回去，免得留下一条看不见的授权
      if (!(await ref.read(settingsProvider.future)).folders.any((f) => f.uri == folder.uri)) {
        try {
          ref.read(mediaChannelProvider).releasePermission(folder.uri);
        } on MediaChannelException {
          // 没有持久权限可释放
        }
      }
      state = ImportState(error: '读取文件夹「${folder.name}」失败：${e.message}。可以在设置里移除后重新导入。');
      return null;
    }
  }

  /// 忘掉一个文件夹：释放树的授权，并（可选）把从它导入的照片从图库移除。不碰系统相册里的原图。
  Future<void> forgetFolder(FolderRef folder, {required bool removeItems}) async {
    final settings = await ref.read(settingsProvider.future);
    if (removeItems) {
      final db = await ref.read(dbProvider.future);
      final importer = await ref.read(importServiceProvider.future);
      final items = await db.allMedia();
      for (final it in items.where((m) => m.uri.startsWith(folder.documentPrefix))) {
        await importer.removeMedia(it);
      }
      ref.invalidate(libraryProvider);
      ref.invalidate(libraryCountsProvider);
    }
    try {
      ref.read(mediaChannelProvider).releasePermission(folder.uri);
    } on MediaChannelException {
      // 树授权已经不在了
    }
    await settings.setFolders(settings.folders.where((f) => f.uri != folder.uri).toList());
    ref.invalidate(settingsProvider);
  }

  Future<List<PickedRef>> _listFolder(FolderRef folder) async {
    final channel = ref.read(mediaChannelProvider);
    final listing = await channel.listFolder(folder.uri);
    if (listing.truncated) {
      _pendingWarnings.add('${folder.name} 超过 20000 张，只导入了前 20000 张');
    }
    return listing.files;
  }

  final List<String> _pendingWarnings = [];

  Future<ImportReport?> _importRefs(List<PickedRef> refs) async {
    if (refs.isEmpty && _pendingWarnings.isEmpty) {
      state = const ImportState();
      return null;
    }
    state = ImportState(importing: true, total: refs.length);
    final settings = await ref.read(settingsProvider.future);
    final importer = await ref.read(importServiceProvider.future);
    final report = await importer.importRefs(refs, onProgress: (done, total) {
      state = state.copyWith(done: done, total: total);
    });
    report.warnings.addAll(_pendingWarnings);
    _pendingWarnings.clear();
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
  ImportState copyWith({bool? importing, int? done, int? total, ImportReport? report, String? error, bool clearError = false}) => ImportState(
        picking: picking,
        importing: importing ?? this.importing,
        done: done ?? this.done,
        total: total ?? this.total,
        report: report ?? this.report,
        error: clearError ? null : (error ?? this.error),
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
      // 同步没成，设置页顶上那枚「在线」徽章就不该还亮着
      if (r.message != null) ref.read(pcStatusProvider.notifier).markOffline(r.message!);
      ref.invalidate(libraryProvider);
      return r;
    } on PcException catch (e) {
      state = SyncState(error: quiet ? null : e.message);
      ref.read(pcStatusProvider.notifier).markOffline(e.message);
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

  /// 同步 / 搜索时发现 PC 连不上，把徽章从「在线」改成本次失败的原因。
  void markOffline(String message) {
    if (state.online) state = PcStatus(error: message);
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
