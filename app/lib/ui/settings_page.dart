import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_providers.dart';
import '../services/media_channel.dart';
import 'about_page.dart';
import 'format.dart';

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsAsync = ref.watch(settingsProvider);
    final counts = ref.watch(libraryCountsProvider).value;
    final pc = ref.watch(pcStatusProvider);
    final sync = ref.watch(embedSyncProvider);
    final settings = settingsAsync.value;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _Header('PC 服务（语义搜索）'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('电脑上运行 server/，手机和电脑在同一局域网（或都装 Tailscale）。电脑关机时本地搜索照常可用。', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'PC 地址',
                      hintText: 'http://192.168.1.10:8000',
                      border: OutlineInputBorder(),
                      isDense: true,
                      prefixIcon: Icon(Icons.lan),
                    ),
                    onSubmitted: (_) => _savePc(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _tokenCtrl,
                    obscureText: _obscureToken,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Token（server/.env 里的 AMBER_TOKEN）',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      prefixIcon: const Icon(Icons.key),
                      suffixIcon: IconButton(
                        icon: Icon(_obscureToken ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _obscureToken = !_obscureToken),
                      ),
                    ),
                    onSubmitted: (_) => _savePc(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          await _savePc();
                          await ref.read(pcStatusProvider.notifier).test();
                        },
                        icon: const Icon(Icons.wifi_find),
                        label: const Text('保存并测试连接'),
                      ),
                      FilledButton.icon(
                        onPressed: sync.syncing || settings == null || !settings.hasPcConfig
                            ? null
                            : () => ref.read(embedSyncProvider.notifier).sync(),
                        icon: const Icon(Icons.sync),
                        label: const Text('立即同步'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _PcStatusView(status: pc, lastSync: settings?.lastSyncAt, syncState: sync),
                  if (settings != null && settings.hasPcConfig)
                    TextButton.icon(
                      onPressed: sync.syncing ? null : () => ref.read(embedSyncProvider.notifier).resyncAll(),
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text('重新计算全部语义向量'),
                    ),
                ],
              ),
            ),
          ),
          _Header('本地索引'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.text_fields),
                  title: const Text('中文文字识别（OCR）'),
                  subtitle: const Text('ML Kit，模型随 App 打包，离线运行；截图、文字照片可搜'),
                  value: settings?.ocrEnabled ?? true,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setOcrEnabled(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: const Text('导入时计算 SHA-256 去重'),
                  subtitle: const Text('流式读取原图做指纹，同一张照片不会重复添加（会多读一遍原图）'),
                  value: settings?.computeSha256 ?? true,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setComputeSha256(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                ListTile(
                  leading: const Icon(Icons.scanner),
                  title: const Text('物体识别置信度阈值'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('低于 ${(settings?.yoloConfidence ?? 0.35).toStringAsFixed(2)} 的检测会被忽略；越低越多标签、也越多误报'),
                      Slider(
                        min: 0.15,
                        max: 0.7,
                        divisions: 11,
                        value: settings?.yoloConfidence ?? 0.35,
                        onChanged: settings == null
                            ? null
                            : (v) async {
                                await settings.setYoloConfidence(v);
                                // 拖动结束再刷新，避免频繁 rebuild
                              },
                        onChangeEnd: (_) => ref.invalidate(settingsProvider),
                      ),
                    ],
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.model_training),
                  title: const Text('物体检测模型'),
                  subtitle: Text('YOLO26n（COCO 80 类）· ultralytics_yolo · 首次运行自动下载'),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.memory),
                  title: const Text('物体识别用 GPU 加速（实验）'),
                  subtitle: Text(settings?.yoloUseGpu ?? false
                      ? '用 LiteRT 的 OpenGL delegate。如果索引时 App 卡死，请关掉它'
                      : '默认 CPU（XNNPACK）：每张图几十毫秒，最稳。模拟器上 GPU 会卡死 App'),
                  value: settings?.yoloUseGpu ?? false,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setYoloUseGpu(v);
                          ref.invalidate(settingsProvider); // 同时重建 YoloService
                        },
                ),
              ],
            ),
          ),
          _Header('添加照片'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.folder_open),
                  title: const Text('改用文件选择器（SAF）'),
                  subtitle: Text(settings?.useSafPicker ?? false
                      ? '通过 DocumentsUI / 文件管理器选图，适合云相册或照片选择器不可用的机型'
                      : '当前使用系统照片选择器（Android 13+）：无需任何权限，每次最多 100 张'),
                  value: settings?.useSafPicker ?? false,
                  onChanged: settings == null
                      ? null
                      : (v) async {
                          await settings.setUseSafPicker(v);
                          ref.invalidate(settingsProvider);
                        },
                ),
                ListTile(
                  leading: Icon(
                    (_persistedCount ?? 0) > MediaChannel.persistedGrantLimit * 0.85 ? Icons.warning_amber : Icons.link,
                  ),
                  title: const Text('原图读取授权'),
                  subtitle: Text(
                    _persistedCount == null
                        ? '已添加照片的读取授权会持久保存'
                        : '已持有 $_persistedCount / ${MediaChannel.persistedGrantLimit} 条持久授权（系统上限；超出会淘汰最旧的，建议通过琥珀删除不用的照片）',
                  ),
                ),
              ],
            ),
          ),
          _Header('存储'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('图库'),
                  subtitle: Text(
                    counts == null
                        ? '统计中…'
                        : '共 ${counts['total']} 张 · 待索引 ${counts['yolo_pending']! + counts['ocr_pending']!} · 待同步 ${counts['embed_pending']} · 原图不可用 ${counts['unavailable']}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: '刷新',
                    onPressed: () {
                      ref.invalidate(libraryProvider);
                      ref.invalidate(libraryCountsProvider);
                    },
                  ),
                ),
                const ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('不复制原图'),
                  subtitle: Text('只保存 content URI 引用、≤640px 缩略图和本地索引；原图始终留在系统相册，移除照片不会动原图。'),
                ),
                ListTile(
                  leading: Icon(Icons.delete_forever, color: theme.colorScheme.error),
                  title: Text('清空图库', style: TextStyle(color: theme.colorScheme.error)),
                  subtitle: const Text('删除琥珀里全部引用、缩略图和索引，并释放授权。不会删除相册原图。'),
                  onTap: () => _confirmClear(context),
                ),
              ],
            ),
          ),
          _Header('关于'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('版本'),
                  subtitle: FutureBuilder<PackageInfo>(
                    future: PackageInfo.fromPlatform(),
                    builder: (_, snap) => Text(snap.hasData ? '琥珀 Amber ${snap.data!.version} (${snap.data!.buildNumber})' : '…'),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.code),
                  title: const Text('项目主页'),
                  subtitle: const Text('github.com/KDouble14/Amber'),
                  onTap: () => launchUrl(Uri.parse('https://github.com/KDouble14/amber'), mode: LaunchMode.externalApplication),
                ),
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('开源许可'),
                  subtitle: const Text('AGPL-3.0 · Ultralytics YOLO · ML Kit · Chinese-CLIP'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutPage())),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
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
    final Widget body;
    if (status.checking) {
      body = const Row(children: [SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 8), Text('正在连接…')]);
    } else if (status.error != null) {
      body = Row(children: [Icon(Icons.cloud_off, size: 16, color: cs.error), const SizedBox(width: 8), Expanded(child: Text(status.error!, style: TextStyle(color: cs.error)))]);
    } else if (status.online) {
      final h = status.health!;
      body = Row(children: [
        Icon(Icons.check_circle, size: 16, color: Colors.green.shade700),
        const SizedBox(width: 8),
        Expanded(child: Text('在线 · ${h.model} · ${h.device} · ${status.latencyMs} ms')),
      ]);
    } else if (status.health != null) {
      body = Row(children: [
        Icon(Icons.hourglass_top, size: 16, color: cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(status.health!.notReadyMessage, style: TextStyle(color: cs.onSurfaceVariant))),
      ]);
    } else {
      body = Text('未测试', style: TextStyle(color: cs.onSurfaceVariant));
    }
    final syncLine = syncState.error != null
        ? Text('同步失败：${syncState.error}', style: TextStyle(color: cs.error))
        : syncState.syncing
            ? Text('正在同步 ${syncState.done}${syncState.total > 0 ? '/${syncState.total}' : ''}…')
            : Text(lastSync == null ? '尚未同步过' : '上次同步：${formatRelative(lastSync)}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        body,
        const SizedBox(height: 4),
        syncLine,
      ],
    );
  }
}
