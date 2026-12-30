// Панель вкладок. На iPhone — системная (UITabBar): стекло, линза под пальцем и всё движение от iOS.
// Где её нет (проверки, образец в настройках вида), — своя капсула с «пилюлей», переезжающей пружиной.
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../design/icons.dart';
import '../design/tokens.dart';
import 'glass.dart';
import 'native.dart';
import 'symbols.dart';

class TabItem {
  const TabItem(this.icon, this.label, {this.badge = 0});

  final AppIcon icon;
  final String label;
  final int badge;
}

class GlassTabBar extends StatefulWidget {
  const GlassTabBar({super.key, required this.items, required this.index, required this.onTap, this.preview = false});

  final List<TabItem> items;
  final int index;
  final ValueChanged<int> onTap;

  /// Образец внутри настроек вида: уменьшенный, поэтому своей отрисовкой.
  final bool preview;

  /// Системной панели нужна вся ширина и место до нижнего края.
  static double nativeHeight(BuildContext context) => 49 + MediaQuery.viewPaddingOf(context).bottom;

  static const height = 62.0, _item = 86.0, _pill = 94.0;

  /// Отступ панели от нижнего края.
  static double margin(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    return safe > 24 ? safe - 12 : 12;
  }

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar> with SingleTickerProviderStateMixin {
  /// Где пилюля: номер вкладки, дробный во время движения.
  late final _at = AnimationController.unbounded(vsync: this, value: widget.index.toDouble());

  static const _spring = SpringDescription(mass: 1, stiffness: 320, damping: 27);

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _at.animateWith(SpringSimulation(_spring, _at.value, widget.index.toDouble(), 0));
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (nativeUi && !widget.preview) {
      return NativePart('app/tabbar',
          touch: true,
          params: {
            'items': [for (final item in widget.items) {'title': item.label, 'symbol': '${symbolOf(item.icon) ?? 'circle'}.fill', 'badge': item.badge}],
            'index': widget.index,
            'tint': t.accentInk.toARGB32(),
            'dark': t.dark,
          },
          onEvent: (_, i) => widget.onTap(i as int));
    }
    final width = GlassTabBar._item * widget.items.length + 16;
    return SizedBox(
      width: width,
      height: GlassTabBar.height,
      child: AnimatedBuilder(
        animation: _at,
        builder: (context, _) {
          final pill = Rect.fromLTWH(4 + GlassTabBar._item * _at.value, 4, GlassTabBar._pill, GlassTabBar.height - 8);
          return Glass(
            child: Stack(children: [
              Positioned.fromRect(
                rect: pill,
                child: DecoratedBox(
                  decoration: ShapeDecoration(color: (t.dark ? Colors.black : t.text).withValues(alpha: t.dark ? .34 : .08), shape: const StadiumBorder()),
                ),
              ),
              _faces(t, t.text),
              // Под пилюлей — те же значки цветом акцента
              Positioned.fill(child: ClipPath(clipper: _Only(pill), child: _faces(t, t.accentInk))),
              for (final (i, item) in widget.items.indexed)
                Positioned(
                  left: 8 + GlassTabBar._item * i,
                  top: 0,
                  bottom: 0,
                  width: GlassTabBar._item,
                  child: Semantics(
                    button: true,
                    selected: i == widget.index,
                    label: item.label,
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => widget.onTap(i)),
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }

  Widget _faces(Tokens t, Color color) => Stack(children: [
        for (final (i, item) in widget.items.indexed)
          Positioned(left: 8 + GlassTabBar._item * i, top: 0, bottom: 0, width: GlassTabBar._item, child: _face(t, item, color)),
      ]);

  Widget _face(Tokens t, TabItem item, Color color) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Stack(clipBehavior: Clip.none, children: [
          Ic(item.icon, size: 25, color: color),
          if (item.badge > 0)
            Positioned(
              left: 16,
              top: -5,
              child: Container(
                height: 18,
                constraints: const BoxConstraints(minWidth: 18),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: const ShapeDecoration(color: Color(0xFFFF383C), shape: StadiumBorder()),
                child: Text(item.badge > 99 ? '99+' : '${item.badge}', style: uiText(12, 500, Colors.white, line: 18), textScaler: TextScaler.noScaling),
              ),
            ),
        ]),
        const SizedBox(height: 3),
        Text(item.label, maxLines: 1, style: uiText(10, 600, color, line: 12), textScaler: TextScaler.noScaling),
      ]);
}

/// Обрезка по капсуле [rect].
class _Only extends CustomClipper<Path> {
  const _Only(this.rect);

  final Rect rect;

  @override
  Path getClip(Size size) => Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)));

  @override
  bool shouldReclip(_Only old) => old.rect != rect;
}
