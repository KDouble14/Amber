import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 粉彩圆角图标块：列表行左侧、空状态、状态行都能用。
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.pastel, required this.icon, this.size = 40, this.iconSize = 20});
  final Pastel pastel;
  final IconData icon;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final p = pastelOf(context, pastel);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: p.tint, borderRadius: BorderRadius.circular(size * 0.32)),
      child: Icon(icon, size: iconSize, color: p.deep),
    );
  }
}

/// 分组小标题（列表卡片上方）。
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: Row(
        children: [
          Expanded(child: Text(text, style: textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          ?trailing,
        ],
      ),
    );
  }
}

/// 白色大圆角卡片；默认左右 16 的外边距。
class SoftCard extends StatelessWidget {
  const SoftCard({super.key, required this.child, this.margin = const EdgeInsets.symmetric(horizontal: 16), this.padding});
  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Card(child: padding == null ? child : Padding(padding: padding!, child: child)),
    );
  }
}

/// 粉彩胶囊标签：淡底 + 深字，可带小图标。
class PillTag extends StatelessWidget {
  const PillTag(this.text, {super.key, required this.pastel, this.icon, this.dense = false});
  final String text;
  final Pastel pastel;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final p = pastelOf(context, pastel);
    final theme = Theme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 3 : 5),
      decoration: BoxDecoration(color: p.tint, borderRadius: BorderRadius.circular(999)),
      child: Text.rich(
        TextSpan(
          children: [
            if (icon != null) WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(right: 4), child: Icon(icon, size: 14, color: p.deep))),
            TextSpan(text: text),
          ],
        ),
        style: (dense ? theme.textTheme.labelMedium : theme.textTheme.labelLarge)?.copyWith(color: p.deep, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 发丝分隔线，左侧留出图标块宽度让文字对齐。
class Hairline extends StatelessWidget {
  const Hairline({super.key, this.indent = 16});
  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: indent),
        child: Divider(color: Theme.of(context).colorScheme.outlineVariant),
      );
}

/// 状态小圆点（在线 / 等待 / 错误）。
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// 空状态用的装饰图形：粉彩圆角块里一个图标，叠一层更淡的底色。
class EmptyGlyph extends StatelessWidget {
  const EmptyGlyph({super.key, required this.pastel, required this.icon, this.size = 96});
  final Pastel pastel;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = pastelOf(context, pastel);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: p.tint, borderRadius: BorderRadius.circular(size * 0.36)),
      child: Icon(icon, size: size * 0.46, color: p.deep),
    );
  }
}

/// 列表行：图标块 + 标题/副标题 + 右侧内容；设置页和搜索结果共用。
class IconRow extends StatelessWidget {
  const IconRow({
    super.key,
    required this.icon,
    required this.pastel,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.iconTileSize = 40,
  });
  final IconData icon;
  final Pastel pastel;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final double iconTileSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            IconTile(pastel: pastel, icon: icon, size: iconTileSize),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500, color: titleColor ?? theme.colorScheme.onSurface)),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(height: 1.4)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// 近黑主按钮（主题里 FilledButton 已经是这个样式，这里只是语义别名）。
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, this.icon, this.onPressed, this.expanded = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon ?? Icons.arrow_forward_rounded, size: 20),
      label: Text(label),
    );
    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// 次级浅色按钮。
class SoftButton extends StatelessWidget {
  const SoftButton({super.key, required this.label, this.icon, this.onPressed});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon ?? Icons.chevron_right_rounded, size: 18),
      label: Text(label),
      style: TextButton.styleFrom(
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        foregroundColor: theme.colorScheme.onSurface,
      ),
    );
  }
}

/// 右侧箭头。
class Chevron extends StatelessWidget {
  const Chevron({super.key});
  @override
  Widget build(BuildContext context) => Icon(Icons.chevron_right_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.6));
}
