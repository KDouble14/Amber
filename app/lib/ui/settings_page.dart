import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_providers.dart';
import '../services/media_channel.dart';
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

          const SectionLabel('添加照片'),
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
                  subtitle: _persistedCount == null ? '已添加照片的读取授权会持久保存' : '系统上限 ${MediaChannel.persistedGrantLimit} 条；超出会淘汰最旧的，建议通过琥珀删除不用的照片',
                  trailing: _persistedCount == null ? null : PillTag('$_persistedCount / ${MediaChannel.persistedGrantLimit}', pastel: Pastel.sky),
                ),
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
              ],
            ),
          ),
          const SizedBox(height: 24),
          Center(child: Text('把想留下的瞬间封进琥珀', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7)))),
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
