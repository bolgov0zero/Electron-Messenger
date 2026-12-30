// Панель снизу, как средний лист iOS 26: плавает с отступом от краёв, высотой по содержимому (или долей
// экрана), фон под ней слегка темнеет. Тянется вниз и закрывается; над клавиатурой поднимается.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../settings/kit.dart' show IosGrouped;
import 'glass.dart';

class PanelRoute<T> extends PopupRoute<T> {
  PanelRoute({required this.builder, this.fraction, this.grouped = false});

  /// Внутри сгруппированные списки iOS: фон серый, группы на нём белые.
  final bool grouped;

  final WidgetBuilder builder;

  /// Доля высоты экрана; без неё — по содержимому.
  final double? fraction;

  @override
  Color get barrierColor => const Color(0x40000000);

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Закрыть';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 460);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 280);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => Align(
        alignment: Alignment.bottomCenter,
        child: SlideTransition(
          // Кривая пружины iOS: быстрый вылет и мягкая посадка
          position: Tween<Offset>(begin: const Offset(0, 1.05), end: Offset.zero)
              .animate(CurvedAnimation(parent: animation, curve: const Cubic(.32, .72, 0, 1), reverseCurve: Curves.easeOutCubic.flipped)),
          child: _Panel(fraction: fraction, builder: builder, grouped: grouped),
        ),
      );
}

class _Panel extends StatefulWidget {
  const _Panel({required this.builder, this.fraction, required this.grouped});

  final bool grouped;

  final WidgetBuilder builder;
  final double? fraction;

  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> with SingleTickerProviderStateMixin {
  /// Насколько панель утянута вниз пальцем.
  late final _drag = AnimationController.unbounded(vsync: this, value: 0);
  final _scroll = ScrollController();
  var _closing = false;

  @override
  void dispose() {
    _drag.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop();
  }

  void _release(double velocity) {
    if (_drag.value > 90 || velocity > 700) return _close();
    _drag.animateTo(0, duration: const Duration(milliseconds: 360), curve: Curves.easeOutBack);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final bottom = keyboard > 0 ? keyboard + 6 : 8.0;
    final most = media.size.height - media.viewPadding.top - 8 - bottom;
    // Нижние углы повторяют скругление экрана, от края которого панель отступает на 8 точек
    final device = media.viewPadding.top > 40 ? 48.0 : 38.0;
    final shape = BorderRadius.vertical(top: const Radius.circular(38), bottom: Radius.circular(keyboard > 0 ? 38 : device));
    // Под содержимым — место над полоской внизу экрана
    final safe = keyboard > 0 ? 8.0 : max(8.0, media.viewPadding.bottom - 14);
    final content = MediaQuery(
      data: media.copyWith(
          padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero, viewInsets: EdgeInsets.zero),
      child: widget.grouped ? IosGrouped(child: Builder(builder: widget.builder)) : Builder(builder: widget.builder),
    );
    return AnimatedPadding(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.fromLTRB(8, 0, 8, bottom),
      child: AnimatedBuilder(
        animation: _drag,
        builder: (context, child) => Transform.translate(offset: Offset(0, max(_drag.value, _drag.value * .15)), child: child),
        child: GestureDetector(
          onVerticalDragUpdate: (d) => _drag.value += d.delta.dy,
          onVerticalDragEnd: (d) => _release(d.primaryVelocity ?? 0),
          child: NotificationListener<ScrollUpdateNotification>(
            // Список долистан до верха и потянут дальше — панель закрывается
            onNotification: (n) {
              if (n.metrics.axis == Axis.vertical && n.dragDetails != null && n.metrics.pixels < -70) _close();
              return false;
            },
            child: DecoratedBox(
              decoration: BoxDecoration(borderRadius: shape, boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 30, offset: const Offset(0, 6))]),
              child: ClipRRect(
                borderRadius: shape,
                child: Surface(
                  radius: 38,
                  color: widget.grouped ? t.surf2 : null,
                  child: PrimaryScrollController(
                    controller: _scroll,
                    child: Stack(children: [
                      Padding(
                        padding: EdgeInsets.only(top: 14, bottom: safe),
                        child: widget.fraction != null
                            ? SizedBox(height: min(media.size.height * widget.fraction!, most - 14 - safe), width: double.infinity, child: content)
                            // Высота по содержимому; смена шагов растёт плавно
                            : AnimatedSize(
                                duration: const Duration(milliseconds: 320),
                                curve: const Cubic(.32, .72, 0, 1),
                                alignment: Alignment.topCenter,
                                child: ConstrainedBox(constraints: BoxConstraints(maxHeight: most - 14 - safe, minWidth: double.infinity), child: content),
                              ),
                      ),
                      Positioned(
                        top: 5,
                        left: 0,
                        right: 0,
                        child: Center(child: Container(width: 36, height: 5, decoration: BoxDecoration(color: t.text.withValues(alpha: .2), borderRadius: BorderRadius.circular(3)))),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
