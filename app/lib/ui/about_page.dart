import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  static const repoUrl = 'https://github.com/KDouble14/Amber';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('关于琥珀')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Icon(Icons.auto_awesome, size: 64, color: theme.colorScheme.primary),
          const SizedBox(height: 8),
          Text('琥珀 Amber', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            '把想留下的瞬间封进琥珀，之后一句话找回来。',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          _Section(
            title: '它怎么工作',
            bullets: const [
              '只添加你选中的照片，不扫描整个相册，也不要全量相册权限。',
              '不复制原图：保存 content:// 引用、一张 ≤640px 缩略图和本地索引（SQLite）。原图被删除时条目会标为「不可用」，缩略图与索引仍可用。',
              '物体识别（YOLO26n，COCO 80 类）和中文文字识别（ML Kit）全部在手机上离线运行，搜「猫」「蛋糕」或截图里的文字都不需要网络。',
              '语义搜索「去年夏天的海边」由电脑上的 Chinese-CLIP 文本编码器完成；图像向量存在手机里，电脑关机时本地搜索照常可用。',
            ],
          ),
          _Section(
            title: '隐私',
            bullets: const [
              '所有索引都在本机；只有在电脑服务在线且已配置时，缩略图（不是原图）才会发给你的电脑计算向量。',
              '没有任何账号、云服务或统计上报。',
            ],
          ),
          _Section(
            title: '开源许可',
            bullets: const [
              '琥珀本身以 GNU AGPL-3.0 发布。',
              'Ultralytics YOLO（AGPL-3.0）：个人自用免费，商用需 Ultralytics 企业许可。',
              'ML Kit 文字识别（Google API 服务条款），Chinese-CLIP（OFA-Sys，Apache-2.0）。',
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.code),
                label: const Text('项目主页'),
                onPressed: () => launchUrl(Uri.parse(repoUrl), mode: LaunchMode.externalApplication),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.article_outlined),
                label: const Text('第三方许可'),
                onPressed: () async {
                  final info = await PackageInfo.fromPlatform();
                  if (!context.mounted) return;
                  showLicensePage(
                    context: context,
                    applicationName: '琥珀 Amber',
                    applicationVersion: '${info.version} (${info.buildNumber})',
                    applicationLegalese: 'AGPL-3.0',
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.bullets});
  final String title;
  final List<String> bullets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final b in bullets)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('• ', style: TextStyle(color: theme.colorScheme.primary)),
                  Expanded(child: Text(b, style: theme.textTheme.bodyMedium)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 把 AGPL 全文注册进 Flutter 的许可页面，方便在手机上离线查看。
void registerAmberLicense() {
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['琥珀 Amber'],
      'GNU Affero General Public License v3.0\n'
      'https://www.gnu.org/licenses/agpl-3.0.txt\n\n'
      '本程序是自由软件，你可以依据自由软件基金会发布的 GNU Affero 通用公共许可证第 3 版重新分发和修改它。',
    );
  });
}
