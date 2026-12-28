// Переход от списка чатов к темам комнаты. Четыре вида на выбор («Внешний вид» → «Открытие тем в комнате»):
// сдвиг, каскад, колонка чатов — здесь [TopicsStage]; раскрытие под комнатой — [Unfold] прямо в списке.
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../core/appearance.dart';
import 'design/motion.dart';
import 'design/tokens.dart';

/// Ширина колонки аватарок в виде «Колонка чатов».
const chatColumnWidth = 76.0;
/// Высота поиска с фильтрами и высота шапки комнаты.
const chatsHeadHeight = 96.0, roomHeadHeight = 54.0;

const _std = Cubic(.4, 0, .2, 1), _out = Cubic(.2, .8, .2, 1);

/// Доля отрезка [a]…[b], пройденная к [value].
double motionSpan(double value, double a, double b, [Curve curve = _std]) => curve.transform(((value - a) / (b - a)).clamp(0.0, 1.0));

Duration _duration(TopicsMotion motion) => Duration(
    milliseconds: switch (motion) {
  TopicsMotion.slide => 500,
  TopicsMotion.cascade => 620,
  TopicsMotion.unfold => 450,
  TopicsMotion.column => 500,
});

/// Насколько список чатов свёрнут в колонку аватарок: 0 — обычный, 1 — только аватарки.
class ChatColumn extends InheritedWidget {
  const ChatColumn({super.key, required this.value, required super.child});

  final double value;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ChatColumn>()?.value ?? 0;

  @override
  bool updateShouldNotify(ChatColumn old) => old.value != value;
}

// Появление строк по очереди: ход времени и сторона, откуда они въезжают
class _Cascade extends InheritedWidget {
  const _Cascade({required this.time, required this.from, required super.child});

  /// null — строки стоят на местах.
  final double? time;
  final double from;

  @override
  bool updateShouldNotify(_Cascade old) => old.time != time || old.from != from;
}

/// Строка списка, которую «Каскад» показывает по очереди.
class CascadeRow extends StatelessWidget {
  const CascadeRow({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Cascade>();
    final time = scope?.time;
    // Дальше седьмой строки очередь не растёт: иначе она не успела бы до конца перехода
    final k = index.clamp(0, 6);
    final shown = time == null ? 1.0 : motionSpan(time, .26 + k * .055, .62 + k * .055, _out);
    return Opacity(opacity: shown, child: Transform.translate(offset: Offset((scope?.from ?? 0) * (1 - shown), 0), child: child));
  }
}

/// Список чатов и темы комнаты с переходом между ними.
class TopicsStage extends StatefulWidget {
  const TopicsStage({super.key, required this.motion, required this.room, required this.chatsHead, required this.chats, required this.topicsHead, required this.topics});

  final TopicsMotion motion;
  /// Открытая комната; null — только список чатов.
  final int? room;
  /// Поиск и фильтр; аргумент — насколько список свёрнут в колонку.
  final Widget Function(double column) chatsHead;
  final Widget chats;
  final Widget Function(int room) topicsHead, topics;

  @override
  State<TopicsStage> createState() => _TopicsStageState();
}

class _TopicsStageState extends State<TopicsStage> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: _duration(widget.motion), value: widget.room == null ? 0 : 1);
  /// Комната на экране: пока темы уезжают, она уже закрыта, но ещё видна.
  late var _shown = widget.room;

  @override
  void didUpdateWidget(TopicsStage old) {
    super.didUpdateWidget(old);
    _move.duration = _duration(widget.motion);
    final room = widget.room;
    if (room != null) {
      _shown = room;
      if (old.room == null || reduceMotion(context)) reduceMotion(context) ? _move.value = 1 : _move.forward();
    } else if (old.room != null) {
      reduceMotion(context) ? _move.value = 0 : _move.reverse();
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(animation: _move, builder: (context, _) => _frame(context, box.maxWidth)),
      );

  Widget _frame(BuildContext context, double width) {
    final t = Tokens.of(context);
    final v = _move.value;
    final opening = _move.status == AnimationStatus.forward || _move.status == AnimationStatus.completed;
    // Положение перехода: 0 — чаты, 1 — темы. Обратно кривая идёт так же, как вперёд
    final p = opening ? _std.transform(v) : 1 - _std.transform(1 - v);

    var chatsShown = true, topicsShown = p > 0;
    var chatsX = 0.0, chatsListX = 0.0, chatsHeadOpacity = 1.0, chatsOpacity = 1.0, dim = 0.0, column = 0.0;
    var topicsLeft = 0.0, topicsX = 0.0, headOpacity = 1.0, headX = 0.0, topicsOpacity = 1.0, topicsListX = 0.0;
    var opaque = false;
    double? chatsTime, topicsTime;

    switch (widget.motion) {
      case TopicsMotion.slide || TopicsMotion.unfold:
        chatsX = -width * .28 * p;
        dim = (t.dark ? .35 : .12) * p;
        topicsX = width * (1 - p);
        opaque = true;
        chatsShown = p < 1;
      case TopicsMotion.cascade:
        // Сначала уходит прежний список, потом по очереди встают строки нового — вместе они не видны
        final q = opening ? v : 1 - v;
        final gone = motionSpan(q, 0, .3), arrived = motionSpan(q, .24, .6, _out);
        final moving = _move.isAnimating;
        if (opening) {
          chatsHeadOpacity = chatsOpacity = 1 - gone;
          chatsListX = -18 * gone;
          headOpacity = arrived;
          headX = 10 * (1 - arrived);
          topicsTime = moving ? q : null;
          chatsShown = q < .32;
          topicsShown = q > .22;
        } else {
          headOpacity = topicsOpacity = 1 - gone;
          topicsListX = 18 * gone;
          chatsHeadOpacity = arrived;
          chatsTime = moving ? q : null;
          chatsShown = q > .22;
          topicsShown = moving && q < .32;
        }
      case TopicsMotion.column:
        column = p;
        chatsListX = -6 * p;
        topicsLeft = chatColumnWidth;
        topicsX = (width - chatColumnWidth) * (1 - p);
        opaque = true;
    }

    // Тень у края панели проявляется и гаснет вместе с её ходом
    final shade = opaque ? motionSpan(p, 0, .4, Curves.easeInOut) * motionSpan(1 - p, 0, .25, Curves.easeInOut) : 0.0;
    final room = _shown;
    final listTop = lerpDouble(chatsHeadHeight, roomHeadHeight, column)!;

    return ClipRect(
      child: Stack(fit: StackFit.expand, children: [
        // Список чатов не пересоздаётся: прокрутка остаётся на месте
        Offstage(
          offstage: !chatsShown,
          child: IgnorePointer(
            ignoring: widget.room != null && widget.motion != TopicsMotion.column,
            child: Transform.translate(
              offset: Offset(chatsX, 0),
              child: Stack(children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: listTop,
                  bottom: 0,
                  child: Opacity(
                    opacity: chatsOpacity,
                    child: Transform.translate(
                      offset: Offset(chatsListX, 0),
                      child: _Cascade(time: chatsTime, from: -22, child: ChatColumn(value: column, child: widget.chats)),
                    ),
                  ),
                ),
                Positioned(left: 0, right: 0, top: 0, height: chatsHeadHeight, child: _faded(chatsHeadOpacity, widget.chatsHead(column))),
                Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: dim)))),
              ]),
            ),
          ),
        ),
        if (room != null && topicsShown)
          Positioned(
            key: const ValueKey('topics-layer'),
            left: topicsLeft,
            top: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: widget.room == null,
              child: Transform.translate(
                offset: Offset(topicsX, 0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: opaque ? t.sideBg : null,
                    boxShadow: shade > 0 ? [cssShadow(-12, 0, 28, Colors.black.withValues(alpha: (t.dark ? .45 : .18) * shade))] : null,
                  ),
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(border: widget.motion == TopicsMotion.column ? Border(left: BorderSide(color: t.line)) : null),
                    child: Stack(children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: roomHeadHeight,
                        child: _faded(headOpacity, Transform.translate(offset: Offset(headX, 0), child: widget.topicsHead(room))),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: roomHeadHeight,
                        bottom: 0,
                        child: Opacity(
                          opacity: topicsOpacity,
                          child: Transform.translate(
                            offset: Offset(topicsListX, 0),
                            child: _Cascade(
                              time: topicsTime,
                              from: 22,
                              // В колонке можно открыть другую комнату: её темы проступают на месте прежних
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                                child: KeyedSubtree(key: ValueKey(room), child: widget.topics(room)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  // Погасшее не нажимается
  Widget _faded(double opacity, Widget child) => IgnorePointer(ignoring: opacity < .5, child: Opacity(opacity: opacity, child: child));
}

/// Темы под строкой комнаты: разворачиваются по [open], строки проступают по очереди.
class Unfold extends StatefulWidget {
  const Unfold({super.key, required this.open, required this.children});

  final bool open;
  final List<Widget> children;

  @override
  State<Unfold> createState() => _UnfoldState();
}

class _UnfoldState extends State<Unfold> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: _duration(TopicsMotion.unfold), value: widget.open ? 1 : 0);
  /// Что показывать, пока сворачивается.
  late var _children = widget.children;

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    if (widget.open) _children = widget.children;
    if (old.open == widget.open) return;
    if (reduceMotion(context)) {
      _move.value = widget.open ? 1 : 0;
    } else {
      widget.open ? _move.forward() : _move.reverse();
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return AnimatedBuilder(
      animation: _move,
      builder: (context, _) {
        if (_move.value == 0 && !widget.open) return const SizedBox.shrink();
        final opening = _move.status == AnimationStatus.forward || _move.status == AnimationStatus.completed;
        final p = opening ? _std.transform(_move.value) : 1 - _std.transform(1 - _move.value);
        return IgnorePointer(
          ignoring: !widget.open,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: p,
              child: Stack(children: [
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  for (final (i, child) in _children.indexed) _step(i, p, child),
                ]),
                Positioned(
                  left: 35,
                  top: 4,
                  bottom: 8,
                  width: 2,
                  child: DecoratedBox(decoration: BoxDecoration(color: t.accent.withValues(alpha: .35), borderRadius: BorderRadius.circular(1))),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _step(int index, double p, Widget child) {
    final k = index.clamp(0, 7);
    final shown = motionSpan(p, k * .07, .5 + k * .07, _out);
    return Opacity(key: child.key, opacity: shown, child: Transform.translate(offset: Offset(0, -10 * (1 - shown)), child: child));
  }
}
