import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/values.dart';

enum TideStyle {
  ocean('Material 3', '青碧色 · 柔和层次', Color(0xFF006D67), Color(0xFFF5FAF8), 20),
  orchard('Apple 风格', '大标题 · 分组列表', Color(0xFF185CBE), Color(0xFFF2F2F7), 15),
  quiet('极简阅读', '纯净单色 · 留白', Color(0xFF303735), Color(0xFFFBFCFA), 2),
  journal('数字杂志', '暖纸色 · 衬线标题', Color(0xFF944933), Color(0xFFF9F5EB), 5),
  desk('信息工具', '紧凑排列 · 精确对齐', Color(0xFF205881), Color(0xFFF1F5F9), 8);

  const TideStyle(
    this.label,
    this.subtitle,
    this.seed,
    this.paper,
    this.radius,
  );
  final String label;
  final String subtitle;
  final Color seed;
  final Color paper;
  final double radius;
  static TideStyle from(String value) =>
      TideStyle.values.where((style) => style.name == value).firstOrNull ??
      ocean;
}

Color? hexColor(String value) => RegExp(r'^#[\da-fA-F]{6}$').hasMatch(value)
    ? Color(int.parse('ff${value.substring(1)}', radix: 16))
    : null;

String colorHex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';

double contrast(Color left, Color right) {
  final light = left.computeLuminance();
  final other = right.computeLuminance();
  return (math.max(light, other) + 0.05) / (math.min(light, other) + 0.05);
}

class TideDesign extends ThemeExtension<TideDesign> {
  const TideDesign(this.style, this.compact, this.paper, this.ink);
  final TideStyle style;
  final bool compact;
  final Color paper;
  final Color ink;
  bool get magazine => style == TideStyle.journal;
  bool get minimal => style == TideStyle.quiet;
  bool get apple => style == TideStyle.orchard;
  bool get data => style == TideStyle.desk;
  double get radius => style.radius;
  double get gap => compact || data ? 12 : 18;
  TextStyle headline(double size) => TextStyle(
    fontFamily: magazine ? 'Georgia' : null,
    fontFamilyFallback: magazine
        ? const ['Songti SC', 'Noto Serif CJK SC', 'STSong', 'SimSun', 'serif']
        : null,
    fontSize: size,
    height: magazine ? 1.42 : 1.35,
    fontWeight: apple || magazine ? FontWeight.w800 : FontWeight.w700,
    letterSpacing: apple
        ? -0.45
        : magazine
        ? 0.4
        : -0.1,
  );
  @override
  TideDesign copyWith({
    TideStyle? style,
    bool? compact,
    Color? paper,
    Color? ink,
  }) => TideDesign(
    style ?? this.style,
    compact ?? this.compact,
    paper ?? this.paper,
    ink ?? this.ink,
  );
  @override
  TideDesign lerp(TideDesign? other, double fraction) =>
      other == null || fraction < .5 ? this : other;
}

extension DesignContext on BuildContext {
  TideDesign get design => Theme.of(this).extension<TideDesign>()!;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get type => Theme.of(this).textTheme;
}

ThemeData themeFor(
  TideStyle style,
  Brightness mode, {
  bool compact = false,
  Json overrides = const {},
}) {
  final isDark = mode == Brightness.dark;
  final seed = hexColor(overrides.str('seed')) ?? style.seed;
  final generated = ColorScheme.fromSeed(seedColor: seed, brightness: mode);
  final background = isDark
      ? Color.alphaBlend(seed.withValues(alpha: .065), const Color(0xFF111617))
      : style.paper;
  final surface = isDark
      ? Color.alphaBlend(seed.withValues(alpha: .08), const Color(0xFF1C2223))
      : const Color(0xFFFFFFFF);
  final primary = isDark
      ? generated.primary
      : contrast(seed, background) >= 4.5
      ? seed
      : generated.primary;
  final colors = generated.copyWith(
    primary: primary,
    surface: surface,
    onSurface: isDark ? const Color(0xFFE8EFEC) : const Color(0xFF142829),
    onSurfaceVariant: isDark
        ? const Color(0xFFBACAC7)
        : const Color(0xFF516265),
  );
  final paper = hexColor(overrides.str('background')) ?? surface;
  final ink = hexColor(overrides.str('text')) ?? colors.onSurface;
  final legible =
      contrast(paper, ink) >= 4.5 &&
      (!isDark || paper.computeLuminance() < 0.3);
  final design = TideDesign(
    style,
    compact,
    legible ? paper : surface,
    legible ? ink : colors.onSurface,
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(
      style == TideStyle.ocean ? 28 : math.max(6, style.radius),
    ),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: mode,
    colorScheme: colors,
    scaffoldBackgroundColor: background,
    extensions: [design],
    fontFamilyFallback: const [
      'PingFang SC',
      'Microsoft YaHei UI',
      'Noto Sans CJK SC',
      'WenQuanYi Micro Hei',
      'sans-serif',
    ],
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: colors.onSurface,
      centerTitle: false,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: design.headline(21).copyWith(color: colors.onSurface),
    ),
    dividerTheme: DividerThemeData(
      color: colors.outlineVariant.withValues(alpha: 0.65),
      space: 1,
      thickness: .7,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      height: design.apple ? 66 : 74,
      indicatorColor: design.apple || design.minimal
          ? Colors.transparent
          : colors.primaryContainer,
      elevation: 0,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 23,
          color: states.contains(WidgetState.selected)
              ? primary
              : colors.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          color: states.contains(WidgetState.selected)
              ? primary
              : colors.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: colors.primaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(math.max(8, style.radius * .7)),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(48, 48),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(48, 48),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    listTileTheme: ListTileThemeData(
      iconColor: primary,
      minTileHeight: design.data || compact ? 48 : 56,
    ),
  );
}

class TideMark extends StatelessWidget {
  const TideMark({super.key, this.size = 36, this.inverted = false});
  final double size;
  final bool inverted;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(
        inverted ? Colors.white : context.colors.primary,
        inverted ? const Color(0xFF006D67) : context.colors.onPrimary,
      ),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.fill, this.crest);
  final Color fill;
  final Color crest;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 40, size.height / 40);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 40, 40),
        const Radius.circular(13),
      ),
      Paint()..color = fill,
    );
    final line = Paint()
      ..color = crest
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.1
      ..strokeCap = StrokeCap.round;
    for (final offset in [0.0, 7.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(7, 19 + offset)
          ..cubicTo(15, 19 + offset, 16, 8 + offset, 23, 14 + offset)
          ..quadraticBezierTo(28, 19 + offset, 33, 14 + offset),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) =>
      oldDelegate.fill != fill || oldDelegate.crest != crest;
}
