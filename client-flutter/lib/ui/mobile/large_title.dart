// Экран с крупным заголовком, как в iOS 26: кнопки лежат поверх списка, строки под ними мягко растворяются,
// без полосы и резкой границы. Крупный заголовок уезжает вместе со списком, в шапке проявляется обычный.
import 'dart:async';
import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import 'native.dart';

/// Затухание у верхнего края: сверху цвет фона, ниже — ничего.
BoxDecoration softEdge(Color color, {double solid = 0}) => BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color, color.withValues(alpha: .94), color.withValues(alpha: .6), color.withValues(alpha: 0)],
        stops: [0, solid, solid + (1 - solid) * .5, 1],
      ),
    );

/// Край под шапкой силой [strength] (0–1): содержимое под ним размывается и растворяется; [solid] — доля
/// высоты сверху, где край ещё плотный.
class EdgeBlur extends StatelessWidget {
  const EdgeBlur({super.key, required this.color, required this.solid, required this.strength});

  final Color color;
  final double solid, strength;

  @override
  Widget build(BuildContext context) {
    final fill = DecoratedBox(decoration: softEdge(color, solid: solid));
    if (!nativeUi) return IgnorePointer(child: Opacity(opacity: strength, child: fill));
    // Размытие — системное; свой цвет поверх слабее, чтобы размытое было видно
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        NativePart('app/edge', params: {
          'solid': (solid * 50).round() / 50,
          'strength': (strength * 10).round() / 10,
          'dark': Tokens.of(context).dark,
        }),
        Opacity(opacity: strength * .55, child: fill),
      ]),
    );
  }
}

/// Верх списка с прилипающей полосой: крупный заголовок, поиск и переключатель одним куском. Он остаётся на
/// экране всегда и сам решает, что над чем: заголовок и поиск уходят под размытый край, а переключатель,
/// дойдя до шапки, становится её частью. Отдельными кусками списка так нельзя — ранние рисуются поверх поздних.
class _Pinned extends SingleChildRenderObjectWidget {
  const _Pinned({required this.extent, required this.height, required super.child});

  /// Сколько места кусок занимает в списке и до какого места экрана он рисуется.
  final double extent, height;

  @override
  RenderSliver createRenderObject(BuildContext context) => _RenderPinned(extent, height);

  @override
  void updateRenderObject(BuildContext context, _RenderPinned renderObject) => renderObject
    ..extent = extent
    ..height = height;
}

class _RenderPinned extends RenderSliver with RenderObjectWithChildMixin<RenderBox>, RenderSliverHelpers {
  _RenderPinned(this._extent, this._height);

  double _extent, _height;

  set extent(double value) {
    if (value == _extent) return;
    _extent = value;
    markNeedsLayout();
  }

  set height(double value) {
    if (value == _height) return;
    _height = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! SliverPhysicalParentData) child.parentData = SliverPhysicalParentData();
  }

  @override
  void performLayout() {
    final c = constraints;
    // Где кусок начинается на экране; ниже верха — только пока до него не долистали
    final at = c.scrollOffset > 0 ? 0.0 : c.viewportMainAxisExtent - c.remainingPaintExtent;
    child!.layout(BoxConstraints.tightFor(width: c.crossAxisExtent, height: _height), parentUsesSize: true);
    geometry = SliverGeometry(
      scrollExtent: _extent,
      paintOrigin: -at,
      paintExtent: min(_height, c.remainingPaintExtent),
      layoutExtent: clampDouble(_extent - c.scrollOffset, 0, c.remainingPaintExtent),
      maxPaintExtent: max(_height, _extent),
    );
  }

  @override
  bool hitTestChildren(SliverHitTestResult result, {required double mainAxisPosition, required double crossAxisPosition}) =>
      hitTestBoxChild(BoxHitTestResult.wrap(result), child!, mainAxisPosition: mainAxisPosition, crossAxisPosition: crossAxisPosition);

  @override
  double childMainAxisPosition(RenderBox child) => 0;

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {}

  @override
  void paint(PaintingContext context, Offset offset) {
    if (geometry!.visible) context.paintChild(child!, offset);
  }
}

class LargeTitlePage extends StatefulWidget {
  const LargeTitlePage(
      {super.key, required this.title, required this.slivers, this.leading, this.trailing, this.color, this.controller, this.onRefresh, this.top, this.pinned});

  /// Содержимое под заголовком, уезжающее под шапку (поиск), — высотой [_above] перед [pinned].
  final Widget? top;

  /// Полоса под ним, задерживающаяся на краю шапки (переключатель разделов).
  final Widget? pinned;

  static const searchHeight = 58.0, pinnedHeight = 46.0;

  final String title;
  final List<Widget> slivers;
  final Widget? leading, trailing;
  final Color? color;
  final ScrollController? controller;
  final Future<void> Function()? onRefresh;

  @override
  State<LargeTitlePage> createState() => _LargeTitlePageState();
}

class _LargeTitlePageState extends State<LargeTitlePage> {
  static const _bar = 52.0, _large = 52.0;

  /// Отступ прилипшей полосы от кнопок шапки: без него она стоит к ним вплотную.
  static const _pinGap = 8.0;

  ScrollController? _own;
  ScrollController get _controller => widget.controller ?? (_own ??= ScrollController());
  final _offset = ValueNotifier(0.0);

  @override
  void dispose() {
    _own?.dispose();
    _offset.dispose();
    super.dispose();
  }

  // Отпустили на половине заголовка — доезжает до конца в ближнюю сторону
  void _snap() {
    final at = _offset.value;
    if (at <= 0 || at >= _large || !_controller.hasClients) return;
    scheduleMicrotask(() {
      if (!mounted || !_controller.hasClients) return;
      final to = at < _large / 2 ? 0.0 : _large.clamp(0.0, _controller.position.maxScrollExtent);
      unawaited(_controller.animateTo(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic));
    });
  }

  /// Крупный заголовок: уходя под шапку, гаснет раньше, чем в ней проявится малый.
  Widget _largeTitle(Tokens t, double scrolled) => SizedBox(
        height: _large,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 5),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Opacity(
              opacity: 1 - ((scrolled - 4) / 28).clamp(0.0, 1.0),
              child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(34, 700, t.text, line: 41), textScaler: TextScaler.noScaling),
            ),
          ),
        ),
      );

  Widget _pinnedTop(Tokens t, SliverConstraints c, double stick, Color color) {
    final bar = widget.pinned == null ? 0.0 : LargeTitlePage.pinnedHeight;
    final search = widget.top == null ? 0.0 : LargeTitlePage.searchHeight;
    // Где сейчас начинается заголовок; выше экрана — отрицательное
    final at = c.scrollOffset > 0 ? -c.scrollOffset : c.viewportMainAxisExtent - c.remainingPaintExtent;
    final rest = stick + _large + search;
    final held = widget.pinned == null ? stick : stick + _pinGap;
    final y = max(at + _large + search, held);
    // Дойдя до шапки, переключатель забирает край себе: он начинается под ним
    final joined = widget.pinned == null ? 0.0 : 1 - ((y - held) / 24).clamp(0.0, 1.0);
    final edge = lerpDouble(stick + 22, held + bar + 18, joined)!;
    final height = max(y + bar, edge) + 4;
    return _Pinned(
      extent: _large + search + bar,
      height: height,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(left: 0, right: 0, top: at, height: _large, child: _largeTitle(t, stick - at)),
        if (widget.top != null) Positioned(left: 0, right: 0, top: at + _large, height: search, child: widget.top!),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: edge,
          child: EdgeBlur(color: color, solid: (edge - lerpDouble(38, 34, joined)!) / edge, strength: ((rest - y) / 24).clamp(0.0, 1.0)),
        ),
        if (widget.pinned != null) Positioned(left: 16, right: 16, top: y, height: bar, child: Align(alignment: Alignment.topCenter, child: widget.pinned)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final color = widget.color ?? t.sideBg;
    return ColoredBox(
      color: color,
      child: Stack(children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
              _offset.value = n.metrics.pixels;
              if (n is ScrollEndNotification) _snap();
              return false;
            },
            child: CustomScrollView(
              controller: _controller,
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: top + _bar)),
                if (widget.onRefresh != null) CupertinoSliverRefreshControl(onRefresh: widget.onRefresh),
                // С поиском или полосой верх — один кусок, и он не меняется, когда полоса на время поиска пропадает:
                // иначе поле пересоздавалось бы и теряло курсор
                if (widget.pinned == null && widget.top == null)
                  SliverToBoxAdapter(child: ValueListenableBuilder(valueListenable: _offset, builder: (context, offset, _) => _largeTitle(t, offset)))
                else
                  SliverLayoutBuilder(builder: (context, c) => _pinnedTop(t, c, top + _bar, color)),
                ...widget.slivers,
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: top + _bar + 22,
          child: ValueListenableBuilder(
            valueListenable: _offset,
            builder: (context, offset, _) => Stack(children: [
              // Пока список не прокручен, затухания нет: оно приглушало бы сам заголовок. С прилипающей полосой край
              // рисует она: он должен лежать под ней
              if (widget.pinned == null && widget.top == null)
                Positioned.fill(child: EdgeBlur(color: color, solid: (top + 36) / (top + _bar + 22), strength: (offset / 24).clamp(0.0, 1.0))),
              Positioned(
                left: 16,
                right: 16,
                top: top,
                height: _bar,
                child: NavigationToolbar(
                  leading: widget.leading == null ? null : Center(widthFactor: 1, child: widget.leading),
                  middle: IgnorePointer(
                    // Идёт за прокруткой: появляется, когда крупный заголовок уже погас
                    child: Opacity(
                      opacity: ((offset - 32) / 16).clamp(0.0, 1.0),
                      child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling),
                    ),
                  ),
                  trailing: widget.trailing == null ? null : Center(widthFactor: 1, child: widget.trailing),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Мягкий край у прокручиваемого внутри [child]: затухание встаёт там, где начинается сам список,
/// и видно, только пока он прокручен.
class ScrollFade extends StatefulWidget {
  const ScrollFade({super.key, required this.child, required this.color});

  final Widget child;
  final Color color;

  @override
  State<ScrollFade> createState() => _ScrollFadeState();
}

class _ScrollFadeState extends State<ScrollFade> {
  var _shown = false;
  var _top = 0.0;

  bool _scrolled(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final mine = context.findRenderObject(), list = n.context?.findRenderObject();
    if (mine is! RenderBox || list is! RenderBox || !list.attached) return false;
    final top = list.localToGlobal(Offset.zero, ancestor: mine).dy;
    final shown = n.metrics.pixels > 1;
    if (shown != _shown || (shown && (top - _top).abs() > .5)) {
      // Уведомление может прийти во время раскладки
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _shown = shown;
            _top = top;
          });
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _scrolled,
        child: Stack(fit: StackFit.passthrough, children: [
          widget.child,
          Positioned(
            left: 0,
            right: 0,
            top: _top,
            height: 24,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: _shown ? 1 : 0,
                child: DecoratedBox(decoration: softEdge(widget.color)),
              ),
            ),
          ),
        ]),
      );
}

/// Шапка поверх прокрутки: содержимое уходит под неё и растворяется. [child] получает отступ сверху
/// в отступах экрана — его прокрутка должна начинаться с него.
class FloatingHeader extends StatefulWidget {
  const FloatingHeader({super.key, required this.header, required this.child, required this.color, this.height = 56});

  final Widget header, child;
  final Color color;
  final double height;

  @override
  State<FloatingHeader> createState() => _FloatingHeaderState();
}

class _FloatingHeaderState extends State<FloatingHeader> {
  final _offset = ValueNotifier(0.0);

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top = media.padding.top, all = top + widget.height + 22;
    return Stack(children: [
      Positioned.fill(
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical) _offset.value = n.metrics.pixels;
            return false;
          },
          child: MediaQuery(data: media.copyWith(padding: media.padding.copyWith(top: top + widget.height)), child: widget.child),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: all,
        child: Stack(children: [
          Positioned.fill(
            child: ValueListenableBuilder(
              valueListenable: _offset,
              builder: (context, offset, _) =>
                  EdgeBlur(color: widget.color, solid: (top + widget.height - 16) / all, strength: (offset / 16).clamp(0.0, 1.0)),
            ),
          ),
          Positioned(left: 16, right: 16, top: top, height: widget.height, child: widget.header),
        ]),
      ),
    ]);
  }
}
