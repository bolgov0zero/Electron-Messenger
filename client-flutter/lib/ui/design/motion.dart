// Движения списков и переключателей, как в клиенте (slidesel.js, animateChatList): плашка выделения
// переезжает между пунктами, счётчики появляются и подпрыгивают, строки плавно меняются местами.
// «Уменьшить движение» в системе всё это отключает.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/reduce_motion.dart';

/// Пружина переезда выделения.
const slideSpring = Cubic(.34, 1.56, .64, 1);
const slideDuration = Duration(milliseconds: 450);

/// Кривая строк списка.
const _rowEase = Cubic(.4, 0, .2, 1);
const _rowDuration = Duration(milliseconds: 280);

bool reduceMotion(BuildContext context) => (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || SemanticsBinding.instance.disableAnimations;

/// Привязка приложения: настройка системы «Уменьшить движение» сжимает все анимации в двадцать раз.
/// Читается при запуске и каждый раз, когда окно снова выходит вперёд.
class AppBinding extends WidgetsFlutterBinding {
  static AppBinding? _instance;
  static var _calm = false;

  static void ensure() {
    if (_instance != null) return;
    _instance = AppBinding();
    AppLifecycleListener(onResume: () => unawaited(_read()));
    unawaited(_read());
  }

  static Future<void> _read() async => _calm = await systemReducesMotion();

  @override
  bool get disableAnimations => _calm || super.disableAnimations;
}

// ── Всплывающее ──

/// Проявляется, чуть вырастая от [origin], и так же уходит. Убранное догасает и только потом исчезает.
class Pop extends StatefulWidget {
  const Pop({super.key, required this.shown, required this.child, this.origin = Alignment.center, this.from = .94, this.shift = Offset.zero, this.onGone,
      this.enter = const Duration(milliseconds: 140), this.exit = const Duration(milliseconds: 110)});

  final bool shown;
  final Widget child;
  final Alignment origin;
  /// Начальный размер и сдвиг.
  final double from;
  final Offset shift;
  /// Уход доигран.
  final VoidCallback? onGone;
  final Duration enter, exit;

  @override
  State<Pop> createState() => _PopState();
}

class _PopState extends State<Pop> with SingleTickerProviderStateMixin {
  late final _play = AnimationController(vsync: this, duration: widget.enter, reverseDuration: widget.exit);
  /// Что показывали последним: пока уходит, новое содержимое не подставляется.
  late Widget _child = widget.child;

  @override
  void initState() {
    super.initState();
    _play.addStatusListener((status) {
      if (status != AnimationStatus.dismissed) return;
      // Убрали раньше первого кадра — сообщение приходит прямо во время перестройки, а убирать из слоя тогда нельзя
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) => _gone());
      } else {
        _gone();
      }
    });
    if (widget.shown) _play.forward();
  }

  void _gone() {
    if (!mounted || widget.shown) return;
    setState(() {});
    widget.onGone?.call();
  }

  @override
  void didUpdateWidget(Pop old) {
    super.didUpdateWidget(old);
    if (widget.shown) _child = widget.child;
    if (old.shown != widget.shown) widget.shown ? _play.forward() : _play.reverse();
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.shown && _play.isDismissed) return const SizedBox.shrink();
    return IgnorePointer(
      ignoring: !widget.shown,
      child: AnimatedBuilder(
        animation: _play,
        child: _child,
        builder: (context, child) {
          final v = const Cubic(.22, 1, .36, 1).transform(_play.value);
          return Opacity(
            opacity: _play.value,
            child: Transform.translate(offset: widget.shift * (1 - v), child: Transform.scale(scale: widget.from + (1 - widget.from) * v, alignment: widget.origin, child: child)),
          );
        },
      ),
    );
  }
}

/// Всплывающее в [OverlayPortal]: закрытое сначала догасает, потом убирается из слоя.
class PopPortal extends ChangeNotifier {
  final controller = OverlayPortalController();
  var _open = false;

  bool get isShowing => _open;

  void show() {
    _open = true;
    controller.show();
    notifyListeners();
  }

  void hide() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle() => _open ? hide() : show();

  Widget wrap(Widget child, {Alignment origin = Alignment.center, Offset shift = Offset.zero}) => ListenableBuilder(
        listenable: this,
        builder: (context, _) => Pop(
          shown: _open,
          origin: origin,
          shift: shift,
          onGone: () {
            if (!_open && controller.isShowing) controller.hide();
          },
          child: child,
        ),
      );
}

// ── Картинки и новые сообщения ──

/// Для Image.frameBuilder: картинка, которую пришлось ждать, проявляется; уже сохранённая — сразу.
Widget fadeLoaded(BuildContext context, Widget child, int? frame, bool sync) => sync ? child : _LateFade(ready: frame != null, child: child);

class _LateFade extends StatefulWidget {
  const _LateFade({required this.ready, required this.child});

  final bool ready;
  final Widget child;

  @override
  State<_LateFade> createState() => _LateFadeState();
}

class _LateFadeState extends State<_LateFade> {
  final _waiting = Stopwatch()..start();
  /// Пришла так быстро, что проявление только мешало бы.
  bool? _quick;

  @override
  Widget build(BuildContext context) {
    if (widget.ready) _quick ??= _waiting.elapsedMilliseconds < 100;
    return AnimatedOpacity(opacity: widget.ready ? 1 : 0, duration: _quick ?? false ? Duration.zero : const Duration(milliseconds: 150), child: widget.child);
  }
}

/// Новое в ленте: раздвигает место и проступает. [since] — когда появилось: перестроенная строка продолжает с того же места.
class Arrive extends StatefulWidget {
  const Arrive({super.key, required this.since, required this.child});

  final Duration since;
  final Widget child;

  static const duration = Duration(milliseconds: 200);

  @override
  State<Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<Arrive> with SingleTickerProviderStateMixin {
  late final _play = AnimationController(vsync: this, duration: Arrive.duration);

  @override
  void initState() {
    super.initState();
    // Время кадров, а не часов: в тестах оно своё
    final passed = SchedulerBinding.instance.currentSystemFrameTimeStamp - widget.since;
    _play.forward(from: (passed.inMicroseconds / Arrive.duration.inMicroseconds).clamp(0.0, 1.0));
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _play,
        child: SizedBox(width: double.infinity, child: widget.child),
        builder: (context, child) {
          final v = Curves.easeOutCubic.transform(_play.value);
          return ClipRect(
            clipBehavior: v < 1 ? Clip.hardEdge : Clip.none,
            child: Align(alignment: Alignment.topCenter, heightFactor: v, child: Opacity(opacity: v, child: child)),
          );
        },
      );
}

// ── Плашка выделения ──

/// Рисует одну плашку под выбранным пунктом из [child] и переезжает вместе с выбором.
/// Пункты отмечаются [SlideTarget]; сами фон выбранного не рисуют.
class SlideSelection extends StatefulWidget {
  const SlideSelection({super.key, required this.selected, required this.decoration, required this.child});

  /// Метка выбранного пункта; null — плашки нет.
  final Object? selected;
  final Decoration decoration;
  final Widget child;

  /// Есть ли над пунктом переезжающая плашка.
  static bool covers(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Slide>() != null;

  @override
  State<SlideSelection> createState() => _SlideSelectionState();
}

class _SlideSelectionState extends State<SlideSelection> with SingleTickerProviderStateMixin {
  final _targets = <Object, BuildContext>{};
  late final _move = AnimationController(vsync: this, duration: slideDuration, value: 1);
  /// Где плашку нарисовали в последний раз и откуда она сейчас едет.
  Rect? _shown, _from;

  @override
  void didUpdateWidget(SlideSelection old) {
    super.didUpdateWidget(old);
    if (old.selected == widget.selected) return;
    _from = widget.selected == null ? null : _shown;
    if (_from == null || reduceMotion(context)) {
      _move.value = 1;
    } else {
      _move.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Slide(
        state: this,
        child: CustomPaint(painter: _PillPainter(this), child: widget.child),
      );
}

class _Slide extends InheritedWidget {
  const _Slide({required this.state, required super.child});

  final _SlideSelectionState state;

  @override
  bool updateShouldNotify(_Slide old) => false;
}

class _PillPainter extends CustomPainter {
  _PillPainter(this.state) : super(repaint: state._move);

  final _SlideSelectionState state;

  @override
  void paint(Canvas canvas, Size size) {
    final own = state.context.findRenderObject();
    final context = state._targets[state.widget.selected];
    final target = context != null && context.mounted ? context.findRenderObject() : null;
    if (own == null || target is! RenderBox || !target.attached || !target.hasSize) {
      state._shown = null;
      return;
    }
    var rect = MatrixUtils.transformRect(target.getTransformTo(own), Offset.zero & target.size);
    final from = state._from;
    if (from != null && state._move.value < 1) rect = Rect.lerp(from, rect, slideSpring.transform(state._move.value))!;
    state._shown = rect;
    final painter = state.widget.decoration.createBoxPainter();
    painter.paint(canvas, rect.topLeft, ImageConfiguration(size: rect.size));
    painter.dispose();
  }

  @override
  bool shouldRepaint(_PillPainter old) => true;
}

/// Пункт, под которым может стоять плашка.
class SlideTarget extends StatefulWidget {
  const SlideTarget({super.key, required this.id, required this.child});

  final Object id;
  final Widget child;

  @override
  State<SlideTarget> createState() => _SlideTargetState();
}

class _SlideTargetState extends State<SlideTarget> {
  _SlideSelectionState? _owner;

  void _register() {
    _owner = context.getInheritedWidgetOfExactType<_Slide>()?.state;
    _owner?._targets[widget.id] = context;
  }

  void _unregister(Object id) {
    if (identical(_owner?._targets[id], context)) _owner!._targets.remove(id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _register();
  }

  @override
  void didUpdateWidget(SlideTarget old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _unregister(old.id);
    _register();
  }

  @override
  void deactivate() {
    _unregister(widget.id);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _register();
  }

  @override
  Widget build(BuildContext context) {
    // Зависимость нужна, чтобы пункт перерегистрировался, переехав под другую плашку
    context.dependOnInheritedWidgetOfExactType<_Slide>();
    return widget.child;
  }
}

// ── Счётчики ──

/// Счётчик появляется пружиной, подпрыгивает при смене числа и сжимается, исчезая. [label] null — его нет.
class PopBadge extends StatefulWidget {
  const PopBadge({super.key, required this.label, required this.builder, this.appear = false});

  /// Появился только что: выпрыгнуть сразу, а не стоять.
  final bool appear;
  final String? label;
  final Widget Function(String label) builder;

  @override
  State<PopBadge> createState() => _PopBadgeState();
}

enum _Badge { still, pop, bump, out }

class _PopBadgeState extends State<PopBadge> with SingleTickerProviderStateMixin {
  late final _play = AnimationController(vsync: this);
  var _kind = _Badge.still;
  late String? _label = widget.label;

  @override
  void initState() {
    super.initState();
    if (!widget.appear || widget.label == null) return;
    _kind = _Badge.pop;
    _play.duration = const Duration(milliseconds: 280);
    _play.forward().whenComplete(() {
      if (mounted) setState(() => _kind = _Badge.still);
    });
  }

  @override
  void didUpdateWidget(PopBadge old) {
    super.didUpdateWidget(old);
    if (old.label == widget.label) return;
    if (reduceMotion(context)) {
      _kind = _Badge.still;
      _label = widget.label;
      return;
    }
    _kind = widget.label == null ? _Badge.out : (old.label == null ? _Badge.pop : _Badge.bump);
    _label = widget.label ?? old.label;
    _play.duration = Duration(milliseconds: switch (_kind) { _Badge.out => 170, _Badge.pop => 280, _ => 300 });
    _play.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _kind = _Badge.still;
        _label = widget.label;
      });
    });
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _play,
      child: widget.builder(label),
      builder: (context, child) {
        final v = _play.value;
        final (scale, opacity) = switch (_kind) {
          _Badge.still => (1.0, 1.0),
          _Badge.pop => (.4 + .6 * slideSpring.transform(v), v.clamp(0.0, 1.0)),
          _Badge.bump => (1 + .28 * (v < .4 ? Curves.ease.transform(v / .4) : 1 - Curves.ease.transform((v - .4) / .6)), 1.0),
          _Badge.out => (1 - .6 * Curves.easeIn.transform(v), 1 - Curves.easeIn.transform(v)),
        };
        return Opacity(opacity: opacity, child: Transform.scale(scale: scale, child: child));
      },
    );
  }
}

// ── Строки списка ──

/// Столбец строк: новые разворачиваются, исчезнувшие сворачиваются, переставленные переезжают.
/// При смене [view] (фильтр, папка, поиск) список просто заменяется. У каждой строки должен быть ключ.
class AnimatedRows extends StatefulWidget {
  const AnimatedRows({super.key, required this.view, required this.rows, this.wrap});

  final Object view;
  final List<Widget> rows;
  /// Обёртка строки по её месту в списке (появление по очереди). Должна быть одной и той же всегда.
  final Widget Function(int index, Widget child)? wrap;

  @override
  State<AnimatedRows> createState() => _AnimatedRowsState();
}

class _Line {
  _Line(this.child);

  Widget child;
  Key get key => child.key!;
  AnimationController? size;
  var leaving = false;
}

class _AnimatedRowsState extends State<AnimatedRows> with TickerProviderStateMixin {
  late var _lines = [for (final row in widget.rows) _Line(row)];
  /// Растёт, когда строки поменялись местами: только тогда они переезжают.
  var _order = 0;

  @override
  void didUpdateWidget(AnimatedRows old) {
    super.didUpdateWidget(old);
    if (old.view != widget.view || reduceMotion(context)) {
      for (final line in _lines) {
        line.size?.dispose();
      }
      _lines = [for (final row in widget.rows) _Line(row)];
      return;
    }
    final before = {for (final line in _lines) line.key: line};
    final wanted = {for (final row in widget.rows) row.key!};
    final kept = [for (final line in _lines) if (!line.leaving && wanted.contains(line.key)) line.key];

    final next = <_Line>[];
    for (final row in widget.rows) {
      final line = before[row.key];
      if (line == null) {
        next.add(_Line(row)..size = (AnimationController(vsync: this, duration: _rowDuration)..forward()));
        continue;
      }
      line.child = row;
      if (line.leaving) {
        line.leaving = false;
        line.size?.forward();
      }
      next.add(line);
    }
    final survivors = [for (final line in next) if (kept.contains(line.key)) line.key];
    for (var i = 0; i < kept.length; i++) {
      if (kept[i] != survivors[i]) {
        _order++;
        break;
      }
    }
    // Уходящие остаются там, где были: после той же строки, что и раньше
    Key? previous;
    for (final line in _lines) {
      if (!wanted.contains(line.key)) {
        if (!line.leaving) {
          line.leaving = true;
          final size = line.size ??= AnimationController(vsync: this, duration: _rowDuration, value: 1);
          size.reverse().whenComplete(() {
            if (!mounted || !line.leaving) return;
            setState(() => _lines.remove(line));
            line.size?.dispose();
          });
        }
        final at = previous == null ? 0 : next.indexWhere((l) => l.key == previous) + 1;
        next.insert(at, line);
      }
      previous = line.key;
    }
    _lines = next;
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.size?.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, line) in _lines.indexed)
            _Moving(key: line.key is GlobalKey ? ObjectKey(line.key) : line.key, order: _order, child: widget.wrap?.call(i, _sized(line)) ?? _sized(line)),
        ],
      );

  // Обёртки одни и те же у всех строк: иначе строка теряла бы состояние, когда анимация кончилась
  Widget _sized(_Line line) {
    final size = line.size;
    final animation = size == null ? kAlwaysCompleteAnimation : CurvedAnimation(parent: size, curve: _rowEase);
    return IgnorePointer(
      ignoring: line.leaving,
      child: SizeTransition(sizeFactor: animation, alignment: AlignmentDirectional.topStart, child: FadeTransition(opacity: animation, child: line.child)),
    );
  }
}

/// Строка переезжает со старого места на новое, когда поменялся [order].
class _Moving extends StatefulWidget {
  const _Moving({super.key, required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: _rowDuration, value: 1);

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _MovingBox(order: widget.order, move: _move, child: widget.child);
}

class _MovingBox extends SingleChildRenderObjectWidget {
  const _MovingBox({required this.order, required this.move, super.child});

  final int order;
  final AnimationController move;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMoving(order, move);

  @override
  void updateRenderObject(BuildContext context, _RenderMoving renderObject) => renderObject.order = order;
}

// Место строки известно только после раскладки, поэтому сдвиг считается при отрисовке — без кадра на новом месте
class _RenderMoving extends RenderProxyBox {
  _RenderMoving(this._order, this.move) : _painted = _order;

  final AnimationController move;
  int _order, _painted;
  double? _last;
  var _from = 0.0;
  var _pending = false;

  set order(int value) {
    if (value == _order) return;
    _order = value;
    markNeedsPaint();
  }

  double get _shift => _pending ? _from : _from * (1 - _rowEase.transform(move.value));

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    move.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    move.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final place = parentData is BoxParentData ? (parentData! as BoxParentData).offset.dy : 0.0;
    if (_painted != _order) {
      final last = _last;
      if (last != null && (place - last).abs() > 1) {
        _from = last - place + _shift;
        _pending = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!attached) return;
          _pending = false;
          move.forward(from: 0);
        });
      }
      _painted = _order;
    }
    _last = place;
    super.paint(context, offset.translate(0, _shift));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.translateByDouble(0, _shift, 0, 1);
}
