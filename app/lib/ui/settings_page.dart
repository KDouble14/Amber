import 'dart:io' show Platform;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_providers.dart';
import '../services/diag_log.dart';
import '../services/media_channel.dart';
import '../services/settings.dart';
import 'about_page.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _obscureToken = true;
  int? _persistedCount;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        _urlCtrl.text = s.pcBaseUrl;
        _tokenCtrl.text = s.pcToken;
      });
      final n = await ref.read(mediaChannelProvider).persistedCount();
      if (mounted) setState(() => _persistedCount = n);
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _savePc() async {
    final s = await ref.read(settingsProvider.future);
    await s.setPcBaseUrl(_urlCtrl.text);
    await s.setPcToken(_tokenCtrl.text);
    ref.invalidate(pcStatusProvider);
  }

  /// 某个文件夹导入了多少张（build 里调用：跟 libraryProvider 一起刷新）。
  int _folderCount(FolderRef f) => (ref.watch(libraryProvider).value ?? const []).where((m) => m.uri.startsWith(f.documentPrefix)).length;

  Future<void> _confirmForgetFolder(BuildContext context, WidgetRef ref, FolderRef f) async {
    final n = _folderCount(f);
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('移除文件夹「${f.name}」？'),
        content: Text(n > 0
            ? '会释放这个文件夹的读取授权。$n 张从它导入的照片要不要一起从琥珀里移除？两种选择都不会删除系统相册里的原图。'
            : '会释放这个文件夹的读取授权，不影响系统相册里的原图。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('只移除文件夹')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(n > 0 ? '连照片一起移除' : '移除')),
        ],
      ),
    );
    if (remove == null) return;
    await ref.read(importProvider.notifier).forgetFolder(f, removeItems: remove);
    if (!mounted) return;
    setState(() {});
    final n2 = await ref.read(mediaChannelProvider).persistedCount();
    if (mounted) setState(() => _persistedCount = n2);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final settingsAsync = ref.watch(settingsProvider);
    final counts = ref.watch(libraryCountsProvider).value;
    // 导入结束后刷新授权计数（逐张导入每张占 1 条）
    ref.listen(importProvider, (prev, next) {
      if (prev?.importing == true && !next.importing) {
        ref.read(mediaChannelProvider).persistedCount().then((n) {
          if (mounted) setState(() => _persistedCount = n);
        });
      }
    });
    final pc = ref.watch(pcStatusProvider);
    final sync = ref.watch(embedSyncProvider);
    final onnx = ref.watch(onnxProvider);
    final settings = settingsAsync.value;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const SectionLabel('PC 服务 · 语义搜索'),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '电脑上运行 server/，手机和电脑在同一局域网（或都装 Tailscale）。电脑关机时本地搜索照常可用。',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'PC 地址', hintText: 'http://192.168.1.10:8000', prefixIcon: Icon(Icons.lan_outlined)),
                  onSubmitted: (_) => _savePc(),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _tokenCtrl,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Token',
                    helperText: 'server/.env 里的 AMBER_TOKEN',
                    helperStyle: theme.textTheme.labelSmall,
                    prefixIcon: const Icon(Icons.key_outlined),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureToken ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                  onSubmitted: (_) => _savePc(),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: PrimaryButton(
                        label: '保存并测试',
                        icon: Icons.wifi_find_rounded,
                        onPressed: () async {
                          await _savePc();
                          await ref.read(pcStatusProvider.notifier).test();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SoftButton(
                      label: '同步',
                      icon: Icons.sync_rounded,
                      onPressed: sync.syncing || settings == null || !settings.hasPcConfig ? null : () => ref.read(embedSyncProvider.notifier).sync(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _PcStatusView(status: pc, lastSync: settings?.lastSyncAt, syncState: sync),
                if (settings != null && settings.hasPcConfig)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: sync.syncing ? null : () => ref.read(embedSyncProvider.notifier).resyncAll(),
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('重新计算全部语义向量'),
                      style: TextButton.styleFrom(foregroundColor: theme.colorScheme.onSurfaceVariant, padding: EdgeInsets.zero),
                    ),
                  ),
              ],
            ),
          ),

          const SectionLabel('离线语义（实验）'),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '把 Chinese-CLIP 的文字编码器搬进手机：查询向量在本机算，电脑关机也能语义搜索'
                  '（图像向量仍要先在电脑开机时同步一次）。模型由电脑导出、局域网下载，不进 APK。',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final m in const [
                      ('text_encoder.fp16.onnx', 'fp16 · 205 MB · 精确'),
                      ('text_encoder.hybrid.onnx', '混合 · 274 MB · 折中'),
                      ('text_encoder.int8.onnx', 'int8 · 104 MB · 省内存'),
                    ])
                      ChoiceChip(
                        label: Text(m.$2),
                        selected: settings?.onnxModel == m.$1,
                        onSelected: settings == null
                            ? null
                            : (_) async {
                                await settings.setOnnxModel(m.$1);
                                ref.invalidate(settingsProvider);
                                await ref.read(onnxProvider.notifier).refresh();
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _OnnxStatusView(state: onnx, hasPc: settings?.hasPcConfig ?? false, preferred: settings?.onnxModel ?? 'text_encoder.hybrid.onnx'),
                const SizedBox(height: 12),
                if (onnx.busy)
                  LinearProgressIndicator(value: onnx.progress > 0 ? onnx.progress : null)
                else ...[
                  if (onnx.localName != (settings?.onnxModel ?? 'text_encoder.hybrid.onnx'))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: PrimaryButton(
                        label: '从 PC 下载 ${_onnxShortName(settings?.onnxModel)} 模型',
                        icon: Icons.cloud_download_rounded,
                        onPressed: (settings?.hasPcConfig ?? false) ? () => ref.read(onnxProvider.notifier).download() : null,
                      ),
                    ),
                  if (onnx.localName != null)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (!onnx.loaded)
                          SoftButton(label: '加载模型', icon: Icons.play_arrow_rounded, onPressed: () => ref.read(onnxProvider.notifier).load())
                        else ...[
                          SoftButton(label: '卸载', icon: Icons.eject_rounded, onPressed: () => ref.read(onnxProvider.notifier).unload()),
                          SoftButton(label: '对齐 + 延迟测试', icon: Icons.speed_rounded, onPressed: (settings?.hasPcConfig ?? false) ? () => ref.read(onnxProvider.notifier).diagnose() : null),
                        ],
                        SoftButton(label: '删除模型', icon: Icons.delete_outline_rounded, onPressed: () => ref.read(onnxProvider.notifier).delete()),
                      ],
                    ),
                ],
                if (onnx.error != null) ...[
                  const SizedBox(height: 8),
                  Text(onnx.error!, style: TextStyle(color: cs.error, fontSize: 12)),
                ],
                if (onnx.diag != null) ...[
                  const SizedBox(height: 12),
                  _DiagRow(label: '与 PC 向量对齐', value: '最低 ${onnx.diag!.cosMin.toStringAsFixed(4)} · 平均 ${onnx.diag!.cosMean.toStringAsFixed(4)}（${onnx.diag!.n} 条）'),
                  _DiagRow(label: '单条查询耗时', value: '首次 ${onnx.diag!.firstMs} ms · 平均 ${onnx.diag!.avgMs} ms · 最大 ${onnx.diag!.maxMs} ms'),
                ],
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 0),
                  title: const Text('语义搜索优先用端上模型'),
                  subtitle: Text(onnx.loaded
                      ? '查询不再经过 PC；电脑关机也能搜（图像向量用上次同步的）'
                      : onnx.localName == null
                          ? '先下载并加载模型'
                          : '模型已下载，点「加载模型」后可开启'),
                  value: settings?.onnxSemantic ?? false,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          if (!onnx.loaded) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('先加载模型，再开启端上语义')));
                            return;
                          }
                          await settings.setOnnxSemantic(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
              ],
            ),
          ),

          const SectionLabel('本地索引'),
          SoftCard(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const IconTile(pastel: Pastel.sky, icon: Icons.text_fields_rounded),
                  title: const Text('中文文字识别（OCR）'),
                  subtitle: const Text('ML Kit，模型随 App 打包，离线运行；截图、文字照片可搜'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  value: settings?.ocrEnabled ?? true,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setOcrEnabled(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                const Hairline(),
                SwitchListTile(
                  secondary: const IconTile(pastel: Pastel.sage, icon: Icons.fingerprint_rounded),
                  title: const Text('导入时计算 SHA-256 去重'),
                  subtitle: const Text('流式读取原图做指纹，同一张照片不会重复添加（会多读一遍原图）'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  value: settings?.computeSha256 ?? true,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setComputeSha256(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                const Hairline(),
                SwitchListTile(
                  secondary: const IconTile(pastel: Pastel.peach, icon: Icons.memory_rounded),
                  title: const Text('物体识别用 GPU 加速（实验）'),
                  subtitle: Text(settings?.yoloUseGpu ?? false
                      ? '用 LiteRT 的 OpenGL delegate。如果索引时 App 卡死，请关掉它'
                      : '默认 CPU（XNNPACK）：每张图几十毫秒，最稳。模拟器上 GPU 会卡死 App'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  value: settings?.yoloUseGpu ?? false,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setYoloUseGpu(v);
                          ref.invalidate(settingsProvider); // 同时重建 YoloService
                        },
                ),
                const Hairline(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(
                    children: [
                      const IconTile(pastel: Pastel.amber, icon: Icons.scanner_rounded),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('物体识别置信度阈值', style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
                            const SizedBox(height: 2),
                            Text(
                              '低于 ${(settings?.yoloConfidence ?? 0.35).toStringAsFixed(2)} 的检测会被忽略；越低越多标签、也越多误报',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Slider(
                              min: 0.15,
                              max: 0.7,
                              divisions: 11,
                              value: settings?.yoloConfidence ?? 0.35,
                              label: (settings?.yoloConfidence ?? 0.35).toStringAsFixed(2),
                              onChanged: settings == null
                                  ? null
                                  : (v) async {
                                      await settings.setYoloConfidence(v);
                                    },
                              onChangeEnd: (_) => ref.invalidate(settingsProvider),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Hairline(),
                IconRow(
                  icon: Icons.model_training_rounded,
                  pastel: Pastel.lavender,
                  title: '物体检测模型',
                  subtitle: '首次运行自动下载 · COCO 80 类',
                  trailing: const PillTag('YOLO26n', pastel: Pastel.lavender),
                ),
              ],
            ),
          ),

          SectionLabel('添加照片', trailing: TextButton.icon(
            onPressed: ref.watch(importProvider).busy ? null : () => ref.read(importProvider.notifier).importFromFolder(),
            icon: const Icon(Icons.create_new_folder_outlined, size: 18),
            label: const Text('导入文件夹'),
          )),
          SoftCard(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const IconTile(pastel: Pastel.mint, icon: Icons.folder_open_rounded),
                  title: const Text('改用文件选择器（SAF）'),
                  subtitle: Text(settings?.useSafPicker ?? false
                      ? '通过 DocumentsUI / 文件管理器选图，适合云相册或照片选择器不可用的机型'
                      : '当前使用系统照片选择器（Android 13+）：无需任何权限，每次最多 100 张'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  value: settings?.useSafPicker ?? false,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setUseSafPicker(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                const Hairline(),
                IconRow(
                  icon: (_persistedCount ?? 0) > MediaChannel.persistedGrantLimit * 0.85 ? Icons.warning_amber_rounded : Icons.link_rounded,
                  pastel: (_persistedCount ?? 0) > MediaChannel.persistedGrantLimit * 0.85 ? Pastel.peach : Pastel.sky,
                  title: '原图读取授权',
                  subtitle: _persistedCount == null
                      ? '逐张选的照片每张占 1 条授权，整个文件夹只占 1 条'
                      : '已用 $_persistedCount / ${MediaChannel.persistedGrantLimit} 条（逐张选的每张 1 条，文件夹整个 1 条）；超出会淘汰最旧的',
                  trailing: _persistedCount == null ? null : PillTag('$_persistedCount / ${MediaChannel.persistedGrantLimit}', pastel: Pastel.sky),
                ),
                for (final f in settings?.folders ?? const <FolderRef>[]) ...[
                  const Hairline(),
                  IconRow(
                    icon: Icons.drive_folder_upload_rounded,
                    pastel: Pastel.mint,
                    title: f.name,
                    subtitle: '${_folderCount(f)} 张 · 整个文件夹 1 条授权，重新扫描会导入新增的照片',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '重新扫描',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: ref.watch(importProvider).busy
                              ? null
                              : () async {
                                  final r = await ref.read(importProvider.notifier).rescanFolder(f);
                                  if (r != null && context.mounted && !r.hasFailure) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(r.added > 0 ? r.summary() : '「${f.name}」里没有新照片'), duration: const Duration(seconds: 2)),
                                    );
                                    ref.read(importProvider.notifier).dismissReport();
                                  }
                                },
                        ),
                        IconButton(
                          tooltip: '移除文件夹',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => _confirmForgetFolder(context, ref, f),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SectionLabel('存储'),
          SoftCard(
            child: Column(
              children: [
                IconRow(
                  icon: Icons.photo_library_outlined,
                  pastel: Pastel.amber,
                  title: '图库',
                  subtitle: counts == null
                      ? '统计中…'
                      : '共 ${counts['total']} 张 · 待索引 ${counts['yolo_pending']! + counts['ocr_pending']!} · 待同步 ${counts['embed_pending']} · 原图不可用 ${counts['unavailable']}',
                  trailing: IconButton(
                    tooltip: '刷新',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: () {
                      ref.invalidate(libraryProvider);
                      ref.invalidate(libraryCountsProvider);
                    },
                  ),
                ),
                const Hairline(),
                const IconRow(
                  icon: Icons.info_outline_rounded,
                  pastel: Pastel.lavender,
                  title: '不复制原图',
                  subtitle: '只保存 content URI 引用、≤640px 缩略图和本地索引；原图始终留在系统相册，移除照片不会动原图。',
                ),
                const Hairline(),
                IconRow(
                  icon: Icons.delete_outline_rounded,
                  pastel: Pastel.rose,
                  title: '清空图库',
                  subtitle: '删除琥珀里全部引用、缩略图和索引，并释放授权。不会删除相册原图。',
                  titleColor: theme.colorScheme.error,
                  onTap: () => _confirmClear(context),
                ),
              ],
            ),
          ),

          const SectionLabel('关于'),
          SoftCard(
            child: Column(
              children: [
                IconRow(
                  icon: Icons.info_outline_rounded,
                  pastel: Pastel.sky,
                  title: '版本',
                  subtitle: null,
                  trailing: FutureBuilder<PackageInfo>(
                    future: PackageInfo.fromPlatform(),
                    builder: (_, snap) => Text(snap.hasData ? 'Amber ${snap.data!.version} (${snap.data!.buildNumber})' : '…', style: theme.textTheme.bodySmall),
                  ),
                ),
                const Hairline(),
                IconRow(
                  icon: Icons.code_rounded,
                  pastel: Pastel.sage,
                  title: '项目主页',
                  subtitle: 'github.com/KDouble14/Amber',
                  trailing: const Chevron(),
                  onTap: () => launchUrl(Uri.parse('https://github.com/KDouble14/amber'), mode: LaunchMode.externalApplication),
                ),
                const Hairline(),
                IconRow(
                  icon: Icons.article_outlined,
                  pastel: Pastel.peach,
                  title: '开源许可',
                  subtitle: 'AGPL-3.0 · Ultralytics YOLO · ML Kit · Chinese-CLIP',
                  trailing: const Chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutPage())),
                ),
                const Hairline(),
                ValueListenableBuilder<int>(
                  valueListenable: DiagLog.revision,
                  builder: (_, _, _) => IconRow(
                    icon: Icons.bug_report_outlined,
                    pastel: Pastel.rose,
                    title: '诊断信息',
                    subtitle: DiagLog.length == 0 ? '还没有记录到运行事件' : '最近 ${DiagLog.length} 条运行日志（不含照片内容）',
                    trailing: TextButton(onPressed: settings == null ? null : () => _copyDiagnostics(context, settings), child: const Text('复制')),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Center(child: Text('把想留下的瞬间封进琥珀', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7)))),
        ],
      ),
    );
  }

  /// 把诊断日志整段复制到剪贴板：版本 / 系统 / 关键设置 + 最近 300 条事件。不含 token、不含照片内容。
  Future<void> _copyDiagnostics(BuildContext context, Settings s) async {
    final info = await PackageInfo.fromPlatform();
    final header = [
      'Amber ${info.version} (${info.buildNumber})',
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'PC=${s.pcBaseUrl.isEmpty ? '(未设置)' : s.pcBaseUrl}  离线语义=${s.onnxSemantic ? '开' : '关'}  模型=${s.onnxModel}',
      '选择器=${s.useSafPicker ? 'SAF' : 'Photo Picker'}  OCR=${s.ocrEnabled ? '开' : '关'}  GPU=${s.yoloUseGpu ? '开' : '关'}',
      '文件夹 ${s.folders.length} 个',
      '',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: DiagLog.dump(header: header)));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已复制 ${DiagLog.length} 条诊断日志')));
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空整个图库？'),
        content: const Text('将删除琥珀里的全部照片引用、缩略图、标签、文字和语义向量，并释放读取授权。此操作不可撤销，但不会删除系统相册里的原图。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(libraryProvider.notifier).clearLibrary();
      ref.invalidate(libraryCountsProvider);
      final n = await ref.read(mediaChannelProvider).persistedCount();
      if (mounted) setState(() => _persistedCount = n);
    }
  }
}

/// 设置页上三种上机模型的简称。
String _onnxShortName(String? name) => switch (name) {
  'text_encoder.int8.onnx' => 'int8',
  'text_encoder.hybrid.onnx' => '混合',
  _ => 'fp16',
};

class _OnnxStatusView extends StatelessWidget {
  const _OnnxStatusView({required this.state, required this.hasPc, required this.preferred});
  final OnnxState state;
  final bool hasPc;
  final String preferred;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final Color dot;
    final String line;
    final String? sub;
    if (state.loaded) {
      dot = pastelOf(context, Pastel.mint).color;
      line = '已加载 · ${state.localName}';
      sub = '加载耗时 ${state.loadMs} ms${state.meta == null ? '' : ' · ${(state.meta!.size / 1e6).toStringAsFixed(0)} MB'}${state.pssDeltaMb == null ? '' : ' · 内存 +${state.pssDeltaMb} MB'}';
    } else if (state.localName != null) {
      dot = pastelOf(context, Pastel.amber).color;
      line = state.localName == preferred ? '已下载 · ${state.localName}' : '已下载 ${state.localName}（当前选的是 $preferred）';
      sub = state.meta == null ? null : '${(state.meta!.size / 1e6).toStringAsFixed(0)} MB · 对应 ${state.meta!.clipModel ?? '?'}';
    } else if (state.busy) {
      dot = cs.onSurfaceVariant.withValues(alpha: 0.5);
      line = '正在下载…';
      sub = hasPc ? null : '需要先配置 PC 服务';
    } else {
      dot = cs.onSurfaceVariant.withValues(alpha: 0.5);
      line = '未下载 $preferred';
      sub = switch (preferred) {
        'text_encoder.int8.onnx' => '104 MB，内存 +200 MB、16 ms/条，但与 PC 向量对齐仅 0.96（会扰动 0.04 量级的阈值）',
        'text_encoder.hybrid.onnx' => '274 MB，注意力 int8 + FFN fp32，对齐 0.995；在电脑上运行 server/export_text_encoder.py 导出',
        _ => '205 MB，与 PC 向量对齐 ≥ 0.9999，但 ORT 会转成 fp32 常驻内存（+800 MB）；在电脑上运行 server/export_text_encoder.py 导出',
      };
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(color: dot)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(line, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
              if (sub != null) ...[
                const SizedBox(height: 3),
                Text(sub, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 104, child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
        ],
      ),
    );
  }
}

class _PcStatusView extends StatelessWidget {
  const _PcStatusView({required this.status, required this.lastSync, required this.syncState});
  final PcStatus status;
  final int? lastSync;
  final SyncState syncState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = pastelOf(context, Pastel.mint);
    final Color dot;
    final String line;
    if (status.checking) {
      dot = cs.onSurfaceVariant.withValues(alpha: 0.5);
      line = '正在连接…';
    } else if (status.error != null) {
      dot = pastelOf(context, Pastel.rose).color;
      line = status.error!;
    } else if (status.online) {
      final h = status.health!;
      dot = p.color;
      line = '在线 · ${h.model} · ${h.device} · ${status.latencyMs} ms';
    } else if (status.health != null) {
      dot = pastelOf(context, Pastel.amber).color;
      line = status.health!.notReadyMessage;
    } else {
      dot = cs.onSurfaceVariant.withValues(alpha: 0.5);
      line = '尚未测试连接';
    }
    final syncLine = syncState.error != null
        ? Text('同步失败：${syncState.error}', style: TextStyle(color: cs.error))
        : syncState.syncing
            ? Text('正在同步 ${syncState.done}${syncState.total > 0 ? '/${syncState.total}' : ''}…', style: theme.textTheme.bodySmall)
            : Text(lastSync == null ? '尚未同步过' : '上次同步：${formatRelative(lastSync)}', style: theme.textTheme.bodySmall);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(color: dot)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                const SizedBox(height: 3),
                syncLine,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
