// Цвета, тени и текст нынешнего клиента. Значения сняты с запущенного клиента (flat.css, дизайн «Мягкий»),
// обе темы. Менять только вместе с ним.
import '../../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/appearance.dart';
import 'emoji.dart' show ownEmoji;

class Tokens {
  const Tokens._({
    required this.dark,
    required this.appBg,
    required this.sideBg,
    required this.surf2,
    required this.text,
    required this.text2,
    required this.muted,
    required this.sel,
    required this.hover,
    required this.line,
    required this.accent,
    required this.accentFill,
    required this.accentInk,
    required this.accentSoft,
    required this.chatBg,
    required this.bubbleBg,
    required this.chip,
    required this.headerShadow,
    required this.bubbleShadow,
    required this.danger,
    required this.online,
    required this.panelShadow,
    required this.popShadow,
    required this.barShadowUp,
    required this.segmentShadow,
    required this.selShadow,
  });

  final bool dark;
  final Color appBg, sideBg, surf2, text, text2, muted, sel, hover, line;
  final Color accent, accentFill, accentInk, accentSoft, danger, online;
  /// Фон переписки, пузырь собеседника и плашки (дата, «печатает»).
  final Color chatBg, bubbleBg, chip;
  final List<BoxShadow> headerShadow, bubbleShadow;
  final List<BoxShadow> panelShadow, popShadow, barShadowUp, segmentShadow, selShadow;

  static const away = Color(0xFFFF9F0A);

  static final light = Tokens._(
    dark: false,
    appBg: const Color(0xFFECE9E4),
    sideBg: const Color(0xFFFDFCFA),
    surf2: const Color(0xFFF3F0EB),
    text: const Color(0xFF1D1B19),
    text2: const Color(0xFF5B554E),
    muted: const Color(0xFF766E65),
    sel: const Color(0xFFEFEBE5),
    hover: const Color(0x0D1D1B19),
    line: const Color(0x171D1B19),
    accent: const Color(0xFF1DA88C),
    accentFill: const Color(0xFF157965),
    accentInk: const Color(0xFF157965),
    accentSoft: const Color(0xFFE0F1EC),
    chatBg: const Color(0xFFF7F5F1),
    bubbleBg: const Color(0xFFFFFFFF),
    chip: const Color(0xFFE3E1DD),
    headerShadow: [cssShadow(0, 8, 20, const Color(0x2E3C2814), spread: -10)],
    bubbleShadow: [cssShadow(0, 1, 2, const Color(0x173C2814))],
    danger: const Color(0xFFD23A3A),
    online: const Color(0xFF34C759),
    panelShadow: [cssShadow(0, 1, 2, const Color(0x0D3C2814)), cssShadow(0, 10, 30, const Color(0x123C2814))],
    popShadow: [cssShadow(0, 2, 6, const Color(0x143C2814)), cssShadow(0, 18, 44, const Color(0x293C2814))],
    barShadowUp: [cssShadow(0, -8, 20, const Color(0x243C2814), spread: -10)],
    segmentShadow: [cssShadow(0, 1, 2, const Color(0x1F3C2814))],
    selShadow: [cssShadow(0, 1, 2, const Color(0x0F3C2814))],
  );

  static final darkTheme = Tokens._(
    dark: true,
    appBg: const Color(0xFF10161D),
    sideBg: const Color(0xFF18202A),
    surf2: const Color(0xFF222D3A),
    text: const Color(0xFFEEF2F6),
    text2: const Color(0xBDEEF2F6),
    muted: const Color(0x8FEEF2F6),
    sel: const Color(0xFF243242),
    hover: const Color(0x12EEF2F6),
    line: const Color(0x1AEEF2F6),
    accent: const Color(0xFF29D6B8),
    accentFill: const Color(0xFF177A69),
    accentInk: const Color(0xFF69E2CD),
    accentSoft: const Color(0xFF1A383C),
    chatBg: const Color(0xFF0F1B27),
    bubbleBg: const Color(0xFF213040),
    chip: const Color(0xFF242D39),
    headerShadow: [cssShadow(0, 8, 20, const Color(0x80000000), spread: -10)],
    bubbleShadow: const [],
    danger: const Color(0xFFEF6F6F),
    online: const Color(0xFF30D158),
    panelShadow: [cssShadow(0, 1, 2, const Color(0x4D000000)), cssShadow(0, 10, 30, const Color(0x59000000))],
    popShadow: [cssShadow(0, 2, 6, const Color(0x66000000)), cssShadow(0, 18, 44, const Color(0x8C000000))],
    barShadowUp: [cssShadow(0, -8, 20, const Color(0x80000000), spread: -10)],
    segmentShadow: const [],
    selShadow: [cssShadow(0, 1, 2, const Color(0x40000000))],
  );

  static final _cache = <(bool, String), Tokens>{};

  /// Тема с выбранным акцентом: заливка, чернила и мягкий фон выводятся из него так же, как color-mix в flat.css.
  static Tokens withAccent(bool dark, String accent) {
    final base = dark ? darkTheme : light;
    final a = accents[accent];
    if (a == null || accent == 'teal') return base;
    return _cache[(dark, accent)] ??= () {
      final color = Color(dark ? a.dark : a.light);
      final fill = Color.lerp(Colors.black, color, dark ? .57 : .72)!;
      return base._accent(color, fill, dark ? Color.lerp(Colors.white, color, .70)! : fill, Color.lerp(base.sideBg, color, .13)!);
    }();
  }

  Tokens _accent(Color accent, Color fill, Color ink, Color soft) => Tokens._(
        dark: dark,
        appBg: appBg,
        sideBg: sideBg,
        surf2: surf2,
        text: text,
        text2: text2,
        muted: muted,
        sel: sel,
        hover: hover,
        line: line,
        accent: accent,
        accentFill: fill,
        accentInk: ink,
        accentSoft: soft,
        chatBg: chatBg,
        bubbleBg: bubbleBg,
        chip: chip,
        headerShadow: headerShadow,
        bubbleShadow: bubbleShadow,
        danger: danger,
        online: online,
        panelShadow: panelShadow,
        popShadow: popShadow,
        barShadowUp: barShadowUp,
        segmentShadow: segmentShadow,
        selShadow: selShadow,
      );

  static Tokens of(BuildContext context) {
    // Заодно подписка на остальное оформление (AppearanceScope)
    context.dependOnInheritedWidgetOfExactType<AppearanceScope>();
    return withAccent(Theme.of(context).brightness == Brightness.dark, appearance.accent);
  }
}

/// Всё, что берёт цвета через [Tokens.of], перерисовывается и при смене того, что цветов не меняет: размера текста,
/// масштаба, узора. Без этого постоянные (const) виджеты настроек и фон переписки оставались прежними до
/// следующего открытия.
class AppearanceScope extends InheritedNotifier<Appearance> {
  AppearanceScope({super.key, required super.child}) : super(notifier: appearance);
}

/// box-shadow из CSS: там размытие — удвоенная сигма, во Flutter радиус переводится в сигму иначе.
BoxShadow cssShadow(double x, double y, double blur, Color color, {double spread = 0}) =>
    BoxShadow(offset: Offset(x, y), blurRadius: blur <= 1 ? 0 : (blur / 2 - 0.5) / 0.57735, spreadRadius: spread, color: color);

/// Фирменный шрифт разрезан на части по алфавитам, а unicode-range Flutter не знает: части — отдельные семейства.
const uiFontFamily = 'Medeo0';
// Брайлевских точек (маска секрета) в Medeo нет: берутся системные шрифты без «пустых» точек, как у Chromium
const uiFontFallback = ['Medeo1', 'Medeo2', 'Medeo3', 'Medeo4', 'Medeo5', 'Apple Symbols', 'Segoe UI Symbol', 'DejaVu Sans'];

/// Набор эмодзи клиента (на Windows подменяется растровым, см. emoji.dart).
final List<String> emojiFamilies = [for (var i = 0; i < 10; i++) 'Noto$i'];

/// font-variant-numeric: tabular-nums.
TextStyle tabular(TextStyle style) => style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

/// Моноширинный шрифт клиента (--ff-mono) для кода.
TextStyle monoText(double size, Color color, {required double line}) => uiText(size, 400, color, line: line)
    .copyWith(fontFamily: 'Mono0', fontFamilyFallback: const ['Mono1', 'Mono2', 'Mono3', 'Mono4', 'Mono5', 'Menlo', 'Consolas', 'DejaVu Sans Mono']);

/// [line] — высота строки в точках, как её посчитал Chromium.
TextStyle uiText(double size, int weight, Color color, {double? line, double spacing = 0}) => TextStyle(
      // На iPhone — системный SF: у крупных кеглей свой начерк, эмодзи — системные
      fontFamily: isMobile ? (size >= 20 ? 'CupertinoSystemDisplay' : 'CupertinoSystemText') : uiFontFamily,
      // Системный — первым: имени CupertinoSystem* движок среди запасных не ищет, и цифры с пробелами брались бы из набора
      // смайлов, где они пустые
      fontFamilyFallback: isMobile ? (ownEmoji ? ['.AppleSystemUIFont', ...emojiFamilies] : null) : [...uiFontFallback, ...emojiFamilies],
      fontSize: size,
      fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
      // Светлые буквы на тёмном Flutter рисует жирнее браузера — начертание чуть легче
      fontVariations: isMobile ? null : [FontVariation('wght', weight - (color.computeLuminance() > .4 ? 25 : 0))],
      height: (line ?? (size * 1.31).roundToDouble()) / size,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: spacing,
      color: color,
      decoration: TextDecoration.none,
    );
