import 'package:material_ui/material_ui.dart';

/// 琥珀的设计语言（参考 Luuupa）：
/// - 两种底色：信息流/设置页用暖灰 [canvas]，卡片/详情页纯白；靠明度差分层，不用阴影和边框
/// - 文字只有三档：[ink] 主、[ink2] 次、[ink3] 弱
/// - 强调色不用饱和品牌色，而是粉彩：奶油黄 / 天蓝 / 蜜桃 / 鼠尾草 / 薰衣草，各自配一个淡色底
/// - 主按钮是近黑色胶囊；圆角大（卡片 20、胶囊 999、图标块 12）；留白多
class AmberColors {
  AmberColors._();

  // 底色
  static const canvas = Color(0xFFF6F5F8); // 信息流 / 设置页底
  static const surface = Color(0xFFFFFFFF); // 卡片 / 详情页
  static const surfaceSoft = Color(0xFFF2F1F4); // 输入框、未选中 chip
  static const hairline = Color(0xFFECEAEE); // 发丝线
  static const hairlineDark = Color(0xFF2C2C30);

  // 文字
  static const ink = Color(0xFF1C1C1E);
  static const ink2 = Color(0xFF8E8A93);
  static const ink3 = Color(0xFFA8A4AC);
  static const inkDark = Color(0xFFF3F2F5);
  static const ink2Dark = Color(0xFF9E9AA3);

  // 粉彩
  static const amber = Color(0xFFE8A317); // 品牌：琥珀
  static const amberDeep = Color(0xFF8A5A00);
  static const amberTint = Color(0xFFFFF1C9);
  static const sky = Color(0xFF5EA9E6);
  static const skyDeep = Color(0xFF1F5E96);
  static const skyTint = Color(0xFFDDEEFF);
  static const peach = Color(0xFFF09A6A);
  static const peachDeep = Color(0xFFA24E1D);
  static const peachTint = Color(0xFFFFE6D6);
  static const sage = Color(0xFF7FAF6A);
  static const sageDeep = Color(0xFF3F6B2E);
  static const sageTint = Color(0xFFE3F0DA);
  static const lavender = Color(0xFF8E86D9);
  static const lavenderDeep = Color(0xFF4B4494);
  static const lavenderTint = Color(0xFFEBE8F8);
  static const rose = Color(0xFFE27D7D);
  static const roseDeep = Color(0xFFA33A3A);
  static const roseTint = Color(0xFFFBE3E3);
  static const mint = Color(0xFF4FBFA6);
  static const mintDeep = Color(0xFF1F7A66);
  static const mintTint = Color(0xFFDDF3EC);
}

/// 一组粉彩的"深字 / 淡底 / 主色"三件套，给图标块、chip、状态点用。
class Pastel {
  const Pastel({required this.color, required this.deep, required this.tint});
  final Color color;
  final Color deep;
  final Color tint;

  static const amber = Pastel(color: AmberColors.amber, deep: AmberColors.amberDeep, tint: AmberColors.amberTint);
  static const sky = Pastel(color: AmberColors.sky, deep: AmberColors.skyDeep, tint: AmberColors.skyTint);
  static const peach = Pastel(color: AmberColors.peach, deep: AmberColors.peachDeep, tint: AmberColors.peachTint);
  static const sage = Pastel(color: AmberColors.sage, deep: AmberColors.sageDeep, tint: AmberColors.sageTint);
  static const lavender = Pastel(color: AmberColors.lavender, deep: AmberColors.lavenderDeep, tint: AmberColors.lavenderTint);
  static const rose = Pastel(color: AmberColors.rose, deep: AmberColors.roseDeep, tint: AmberColors.roseTint);
  static const mint = Pastel(color: AmberColors.mint, deep: AmberColors.mintDeep, tint: AmberColors.mintTint);

  /// 深色模式下淡底压暗一点，深字换成主色本身
  Pastel dark() => Pastel(color: color, deep: color, tint: Color.alphaBlend(color.withValues(alpha: 0.18), const Color(0xFF1C1C1E)));
}

TextTheme amberTextTheme(Brightness brightness) {
  final base = brightness == Brightness.dark ? AmberColors.inkDark : AmberColors.ink;
  const secondary = AmberColors.ink2;
  TextStyle s(double size, FontWeight w, double height, [double? spacing, Color? color]) => TextStyle(
        fontSize: size,
        fontWeight: w,
        height: height,
        letterSpacing: spacing,
        color: color ?? base,
        leadingDistribution: TextLeadingDistribution.even,
      );
  return TextTheme(
    displaySmall: s(34, FontWeight.w700, 1.15, -0.8),
    headlineLarge: s(28, FontWeight.w700, 1.2, -0.6),
    headlineMedium: s(24, FontWeight.w700, 1.25, -0.4),
    headlineSmall: s(22, FontWeight.w700, 1.3, -0.3),
    titleLarge: s(17, FontWeight.w600, 1.35),
    titleMedium: s(15, FontWeight.w600, 1.4),
    titleSmall: s(14, FontWeight.w600, 1.4),
    bodyLarge: s(15, FontWeight.w400, 1.55),
    bodyMedium: s(14, FontWeight.w400, 1.5),
    bodySmall: s(13, FontWeight.w400, 1.45, 0, secondary),
    labelLarge: s(14, FontWeight.w600, 1.2),
    labelMedium: s(12, FontWeight.w600, 1.2, 0.1, secondary),
    labelSmall: s(11, FontWeight.w500, 1.2, 0.2, secondary),
  );
}

ThemeData buildAmberTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final seed = ColorScheme.fromSeed(seedColor: AmberColors.amber, brightness: brightness);
  final canvas = dark ? const Color(0xFF121214) : AmberColors.canvas;
  final surface = dark ? const Color(0xFF1B1B1F) : AmberColors.surface;
  final surfaceSoft = dark ? const Color(0xFF27272C) : AmberColors.surfaceSoft;
  final ink = dark ? AmberColors.inkDark : AmberColors.ink;
  final ink2 = dark ? AmberColors.ink2Dark : AmberColors.ink2;
  final hairline = dark ? AmberColors.hairlineDark : AmberColors.hairline;
  final accent = dark ? const Color(0xFFF2B544) : AmberColors.amber;
  final accentTint = dark ? const Color(0xFF3A2E14) : AmberColors.amberTint;
  final accentDeep = dark ? const Color(0xFFFFD98A) : AmberColors.amberDeep;
  final scheme = seed.copyWith(
    primary: ink,
    onPrimary: dark ? AmberColors.ink : AmberColors.surface,
    primaryContainer: accentTint,
    onPrimaryContainer: accentDeep,
    secondary: accent,
    onSecondary: AmberColors.surface,
    secondaryContainer: accentTint,
    onSecondaryContainer: accentDeep,
    tertiary: dark ? const Color(0xFF8CC4F2) : AmberColors.sky,
    onTertiary: AmberColors.surface,
    tertiaryContainer: dark ? const Color(0xFF1D3448) : AmberColors.skyTint,
    onTertiaryContainer: dark ? const Color(0xFFBFE0FA) : AmberColors.skyDeep,
    error: dark ? const Color(0xFFFF8A8A) : const Color(0xFFE5484D),
    onError: AmberColors.surface,
    errorContainer: dark ? const Color(0xFF4A1F22) : AmberColors.roseTint,
    onErrorContainer: dark ? const Color(0xFFFFC5C5) : AmberColors.roseDeep,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: ink2,
    outline: dark ? const Color(0xFF4A4A52) : const Color(0xFFD9D6DD),
    outlineVariant: hairline,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: dark ? AmberColors.ink : const Color(0xFF2A2A2E),
    onInverseSurface: dark ? AmberColors.ink : AmberColors.surface,
    inversePrimary: accent,
    surfaceTint: Colors.transparent,
    surfaceDim: canvas,
    surfaceBright: surface,
    surfaceContainerLowest: surface,
    surfaceContainerLow: canvas,
    surfaceContainer: surfaceSoft,
    surfaceContainerHigh: surfaceSoft,
    surfaceContainerHighest: surfaceSoft,
  );

  final text = amberTextTheme(brightness);
  final cardShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(20));

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    canvasColor: surface,
    splashFactory: NoSplash.splashFactory,
    highlightColor: ink.withValues(alpha: 0.04),
    textTheme: text,
    iconTheme: IconThemeData(color: ink, size: 24),
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.headlineSmall,
      iconTheme: IconThemeData(color: ink, size: 24),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: cardShape,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface, // 在暖灰底上用白，在白卡片上用 outline 区分
      selectedColor: accentTint,
      disabledColor: surfaceSoft,
      shadowColor: Colors.transparent,
      selectedShadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      checkmarkColor: accentDeep,
      deleteIconColor: ink2,
      labelStyle: text.labelLarge?.copyWith(color: ink2),
      secondaryLabelStyle: text.labelLarge?.copyWith(color: accentDeep),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      iconTheme: IconThemeData(color: ink2, size: 18),
      side: BorderSide.none,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(999))),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: accentTint,
      shadowColor: Colors.transparent,
      elevation: 0,
      height: 68,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((st) => text.labelSmall?.copyWith(
            color: st.contains(WidgetState.selected) ? ink : ink2,
            fontWeight: FontWeight.w600,
          )),
      iconTheme: WidgetStateProperty.resolveWith((st) => IconThemeData(color: st.contains(WidgetState.selected) ? ink : ink2, size: 24)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surfaceSoft,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: text.bodyMedium?.copyWith(color: dark ? const Color(0xFF6F6B75) : AmberColors.ink3),
      labelStyle: text.bodySmall?.copyWith(color: ink2),
      prefixIconColor: ink2,
      suffixIconColor: ink2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: accent, width: 1.4)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.error)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.error, width: 1.4)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: dark ? AmberColors.ink : AmberColors.surface,
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: text.labelLarge,
        elevation: 0,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: dark ? AmberColors.ink : AmberColors.surface,
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: text.labelLarge,
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        backgroundColor: surface,
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        side: BorderSide(color: hairline),
        shape: const StadiumBorder(),
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: text.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: ink, highlightColor: ink.withValues(alpha: 0.06))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: ink,
      foregroundColor: dark ? AmberColors.ink : AmberColors.surface,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: const StadiumBorder(),
      extendedIconLabelSpacing: 8,
      extendedPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? AmberColors.surface : ink2),
      trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? accent : (dark ? const Color(0xFF3A3A40) : const Color(0xFFD9D6DD))),
      trackOutlineColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? Colors.transparent : hairline),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      inactiveTrackColor: hairline,
      thumbColor: AmberColors.surface,
      overlayColor: accent.withValues(alpha: 0.12),
      trackHeight: 4,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accent, linearTrackColor: hairline, circularTrackColor: Colors.transparent),
    dividerTheme: DividerThemeData(color: hairline, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: ink2,
      textColor: ink,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      minVerticalPadding: 10,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: ink2, height: 1.5),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24)))),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2E2E33) : AmberColors.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: dark ? AmberColors.inkDark : AmberColors.surface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(surface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.03)),
      textStyle: WidgetStatePropertyAll(text.bodyLarge),
      hintStyle: WidgetStatePropertyAll(text.bodyLarge?.copyWith(color: dark ? const Color(0xFF6F6B75) : AmberColors.ink3)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(999))),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: surfaceSoft,
        foregroundColor: ink2,
        selectedBackgroundColor: surface,
        selectedForegroundColor: ink,
        side: BorderSide.none,
        textStyle: text.labelLarge,
        shape: const StadiumBorder(),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: dark ? const Color(0xFF2E2E33) : AmberColors.ink, borderRadius: BorderRadius.circular(10)),
      textStyle: text.labelMedium?.copyWith(color: dark ? AmberColors.inkDark : AmberColors.surface),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    }),
  );
}

/// 当前亮/暗模式下正确的粉彩三件套。
Pastel pastelOf(BuildContext context, Pastel p) => Theme.of(context).brightness == Brightness.dark ? p.dark() : p;
