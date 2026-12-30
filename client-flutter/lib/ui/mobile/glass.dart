// Набор iOS 27 для телефона: «стекло» (только для навигации: кнопки шапки, панель вкладок, поле ввода, меню),
// капсульные переключатель, тумблер и поиск. Размеры сняты с системных приложений iOS 27.
import 'dart:math' show cos, exp;
import 'native.dart';
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSearchTextField;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import 'ios.dart';

/// Верхние углы листа, карточки и меню, системное окно.
const kSheetRadius = 38.0, kCardRadius = 26.0, kMenuRadius = 26.0, kAlertRadius = 34.0;

// Размытие с подъёмом насыщенности: то, что под стеклом, не выцветает в серое
final ImageFilter _frost = ImageFilter.compose(
  outer: const ColorFilter.matrix(<double>[
    1.6296, -.5720, -.0576, 0, 0, //
    -.1704, 1.2280, -.0576, 0, 0, //
    -.1704, -.5720, 1.7424, 0, 0, //
    0, 0, 0, 1, 0,
  ]),
  inner: ImageFilter.blur(sigmaX: 18, sigmaY: 18, tileMode: TileMode.mirror),
);

/// Стеклянная подложка. Без [radius] — капсула (или круг).
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius, this.opacity = .76, this.shadow = true, this.glow = 0});

  final Widget child;
  final double? radius;

  /// Плотность: от .9 — меню и окна с текстом, ниже — панели и кнопки, сквозь которые видно сильнее.
  final double opacity;
  final bool shadow;

  /// Подсветка под пальцем: 0 — нет, 1 — полная.
  final double glow;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final shape = radius == null ? const StadiumBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius!));
    Widget body;
    if (nativeUi) {
      // Настоящее стекло iOS лежит под содержимым: преломление, кромка и тень — от системы
      body = Stack(fit: StackFit.passthrough, children: [
        Positioned.fill(child: NativePart('app/glass', params: {'radius': radius, 'dark': t.dark})),
        child,
      ]);
    } else {
      final fill = t.dark ? Color.alphaBlend(Colors.white.withValues(alpha: .09), t.sideBg) : Colors.white;
      final plain = BackdropFilter(filter: _frost, child: ColoredBox(color: fill.withValues(alpha: opacity), child: child));
      body = radius == null
          ? ClipRRect(borderRadius: BorderRadius.circular(999), child: plain)
          : ClipRSuperellipse(borderRadius: BorderRadius.circular(radius!), child: plain);
    }
    if (glow > 0) {
      body = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(color: (t.dark ? Colors.white : Colors.black).withValues(alpha: (t.dark ? .16 : .06) * glow), shape: shape),
        child: body,
      );
    }
    if (nativeUi) return body;
    // Тонкий тёмный обвод снаружи отделяет светлое стекло от светлого фона
    final edge = BorderSide(color: Colors.black.withValues(alpha: t.dark ? .35 : .07), width: .5);
    body = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(shape: radius == null ? StadiumBorder(side: edge) : RoundedSuperellipseBorder(side: edge, borderRadius: BorderRadius.circular(radius!))),
      child: body,
    );
    if (!shadow) return body;
    return CustomPaint(painter: _Shadow(shape, Colors.black.withValues(alpha: t.dark ? .35 : .12)), child: body);
  }
}

/// Тень только снаружи фигуры: под стеклом она сделала бы его серым.
class _Shadow extends CustomPainter {
  const _Shadow(this.shape, this.color);

  final ShapeBorder shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = shape.getOuterPath(Offset.zero & size);
    canvas
      ..save()
      ..clipPath(Path.combine(PathOperation.difference, Path()..addRect((Offset.zero & size).inflate(60)), path))
      ..drawPath(path.shift(const Offset(0, 6)), Paint()..color = color..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12))
      ..restore();
  }

  @override
  bool shouldRepaint(_Shadow old) => old.shape != shape || old.color != color;
}

/// Основа панели и листа снизу. С системными частями она обязана быть: без своей системной подложки Flutter
/// теряет содержимое панели там, где оно не лежит над такой частью.
class Surface extends StatelessWidget {
  const Surface({super.key, required this.child, required this.radius, this.color});

  final Color? color;

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final fill = color ?? t.sideBg;
    if (!nativeUi) return Material(color: fill, child: child);
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(child: NativePart('app/glass', params: {'radius': radius, 'dark': t.dark})),
      // Поверх стекла — почти плотный цвет панели: текст читается, цвет темы не искажается
      Material(color: fill.withValues(alpha: color == null ? .9 : .96), child: child),
    ]);
  }
}

/// Стеклянная кнопка: под пальцем чуть вырастает, как в iOS.
class GlassButton extends StatefulWidget {
  const GlassButton({super.key, required this.child, required this.onTap, this.radius});

  final Widget child;
  final VoidCallback? onTap;
  final double? radius;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  var _down = false;

  void _set(bool value) {
    if (_down != value && mounted) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => _set(true),
        onTapUp: widget.onTap == null ? null : (_) => _set(false),
        onTapCancel: widget.onTap == null ? null : () => _set(false),
        onTap: widget.onTap,
        // Под пальцем кнопка вырастает и светлеет, отпущенная — пружинит обратно
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: _down ? 1 : 0),
          duration: Duration(milliseconds: _down ? 130 : 420),
          curve: _down ? Curves.easeOutCubic : const _Spring(),
          builder: (context, v, child) => Transform.scale(scale: 1 + .15 * v, child: Glass(radius: widget.radius, glow: v.clamp(0, 1), child: child!)),
          child: widget.child,
        ),
      );
}

/// Несколько кнопок шапки в одной капсуле.
class GlassGroup extends StatelessWidget {
  const GlassGroup({super.key, required this.children});

  final List<Widget> children;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_InGroup>() != null;

  @override
  Widget build(BuildContext context) {
    final buttons = [for (final child in children) if (child is NavButton) child];
    if (nativeUi && children.every((c) => c is NavButton || c is SizedBox)) {
      // Все кнопки — системные, в общей капсуле
      return SizedBox(
        width: buttons.length == 1 ? 44 : 44.0 * buttons.length,
        height: 44,
        child: NativePart('app/buttons',
            touch: true,
            params: {'dark': Tokens.of(context).dark, 'items': [for (final b in buttons) b.spec]},
            onEvent: (_, i) => buttons[i as int].onTap()),
      );
    }
    return Glass(
        child: _InGroup(
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Row(mainAxisSize: MainAxisSize.min, children: children)),
        ),
      );
  }
}

class _InGroup extends InheritedWidget {
  const _InGroup({required super.child});

  @override
  bool updateShouldNotify(_InGroup old) => false;
}

/// Переключатель разделов (segmented control) капсулой; бегунок тянется пальцем.
class Segments<T> extends StatelessWidget {
  const Segments({super.key, required this.items, required this.value, required this.onChanged, this.disabled = const {}, this.height = 36, this.face});

  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;
  final Set<Object?> disabled;
  final double height;

  /// Своё содержимое пункта (значок) вместо подписи.
  final Widget Function(T value, Color color)? face;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final at = items.indexWhere((e) => e.$1 == value);
    void pick(int i) {
      final next = items[i.clamp(0, items.length - 1)].$1;
      if (next == value || disabled.contains(next)) return;
      HapticFeedback.selectionClick();
      onChanged(next);
    }

    if (nativeUi && face == null) {
      return SizedBox(
        height: height,
        child: NativePart('app/segments',
            touch: true,
            params: {
              'labels': [for (final (_, label) in items) label],
              'index': at,
              'disabled': [for (final (i, (key, _)) in items.indexed) if (disabled.contains(key)) i],
              'dark': t.dark,
            },
            onEvent: (_, i) => pick(i as int)),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => pick(d.localPosition.dx ~/ ((context.size?.width ?? 1) / items.length)),
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: ShapeDecoration(color: t.text.withValues(alpha: t.dark ? .1 : .07), shape: const StadiumBorder()),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Stack(children: [
              if (at >= 0)
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 320),
                    curve: const Cubic(.32, .72, 0, 1),
                    alignment: Alignment(items.length == 1 ? 0 : -1 + 2 * at / (items.length - 1), 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / items.length,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: t.dark ? const Color(0xFF636366) : Colors.white,
                          shape: const StadiumBorder(),
                          shadows: [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 8, offset: const Offset(0, 2))],
                        ),
                      ),
                    ),
                  ),
                ),
              Row(children: [
                for (final (i, (key, label)) in items.indexed)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => pick(i),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: face?.call(key, disabled.contains(key) ? t.muted : t.text) ??
                              Text(label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: uiText(13, key == value ? 600 : 500, disabled.contains(key) ? t.muted : t.text, line: 17),
                                  textScaler: TextScaler.noScaling),
                        ),
                      ),
                    ),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Тумблер iOS 26: широкая капсула с капсулой-бегунком.
class IosSwitch extends StatelessWidget {
  const IosSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    void set(bool next) {
      if (next == value) return;
      HapticFeedback.lightImpact();
      onChanged?.call(next);
    }

    return Semantics(
      toggled: value,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => set(!value),
        onHorizontalDragEnd: onChanged == null ? null : (d) => set((d.primaryVelocity ?? 0) > 0),
        child: Opacity(
          opacity: onChanged == null ? .4 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            width: 64,
            height: 28,
            padding: const EdgeInsets.all(2),
            decoration: ShapeDecoration(color: value ? const Color(0xFF34C759) : t.text.withValues(alpha: t.dark ? .18 : .12), shape: const StadiumBorder()),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 300),
              curve: const Cubic(.34, 1.3, .5, 1),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: const SizedBox(
                width: 38,
                height: 24,
                child: DecoratedBox(decoration: ShapeDecoration(color: Colors.white, shape: StadiumBorder(), shadows: [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))])),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Поиск капсулой высотой 44, как в iOS 27.
Widget iosSearch(BuildContext context, TextEditingController controller, {required ValueChanged<String> onChanged, required VoidCallback onClear, String placeholder = 'Поиск'}) {
  final t = Tokens.of(context);
  return CupertinoSearchTextField(
    controller: controller,
    placeholder: placeholder,
    onChanged: onChanged,
    onSuffixTap: onClear,
    borderRadius: BorderRadius.circular(22),
    backgroundColor: t.text.withValues(alpha: t.dark ? .1 : .06),
    padding: const EdgeInsetsDirectional.fromSTEB(8, 11, 8, 11),
    prefixInsets: const EdgeInsetsDirectional.only(start: 14),
    suffixInsets: const EdgeInsetsDirectional.only(end: 12),
    style: uiText(17, 400, t.text, line: 22),
    placeholderStyle: uiText(17, 400, t.muted, line: 22),
  );
}

/// Пружина с одним небольшим перелётом — как отклик кнопок iOS 26.
class _Spring extends Curve {
  const _Spring();

  @override
  double transformInternal(double t) => 1 - exp(-7 * t) * cos(11 * t);
}
