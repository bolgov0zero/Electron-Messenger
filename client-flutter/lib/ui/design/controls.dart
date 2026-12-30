// Повторяющиеся элементы клиента: кнопка, поле ввода, иконочная кнопка. Размеры — из «кита» flat.css.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import '../../platform/mobile.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Область с наведением: курсор-рука и перерисовка, без волн Material.
class Hover extends StatefulWidget {
  const Hover({super.key, required this.builder, this.onTap, this.cursor = SystemMouseCursors.click});

  final Widget Function(BuildContext context, bool hovered) builder;
  final VoidCallback? onTap;
  final MouseCursor cursor;

  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  var _hovered = false, _ring = false;

  // Всё, что нажимается мышью, доступно и с клавиатуры: Tab, затем Enter или пробел (a11y.js).
  // Щелчок фокус не забирает — курсор остаётся в поле ввода.
  void _press(bool down) {
    if (_hovered != down && mounted) setState(() => _hovered = down);
  }

  // Телефон: мыши нет — «наведение» это палец на кнопке, она подсвечивается и приглушается, как в iOS
  Widget _touch(BuildContext context) {
    final enabled = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _press(true) : null,
      onTapUp: enabled ? (_) => _press(false) : null,
      onTapCancel: enabled ? () => _press(false) : null,
      onTap: widget.onTap,
      child: AnimatedOpacity(duration: Duration(milliseconds: _hovered ? 0 : 250), opacity: _hovered ? .6 : 1, child: widget.builder(context, _hovered)),
    );
  }

  @override
  Widget build(BuildContext context) => isMobile ? _touch(context) : FocusableActionDetector(
        enabled: widget.onTap != null,
        onShowFocusHighlight: (value) => setState(() => _ring = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
        },
        child: CustomPaint(
          foregroundPainter: _ring ? _FocusRing(Tokens.of(context).accent) : null,
          child: MouseRegion(
            cursor: widget.onTap == null ? MouseCursor.defer : widget.cursor,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: widget.builder(context, _hovered)),
          ),
        ),
      );
}

/// Кольцо фокуса клавиатуры: 2px акцента с отступом 2px.
class _FocusRing extends CustomPainter {
  _FocusRing(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
      RRect.fromRectAndRadius((Offset.zero & size).inflate(3), const Radius.circular(12)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color);

  @override
  bool shouldRepaint(_FocusRing old) => old.color != color;
}

/// Кнопка без фона 36×36 с радиусом 12.
class IconBtn extends StatelessWidget {
  const IconBtn({super.key, required this.icon, required this.onTap, this.tooltip, this.quiet = false});

  /// Значок приглушён, пока над кнопкой нет мыши (кнопки в поле ввода).
  final bool quiet;

  final Widget Function(Color color) icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final button = Hover(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: hovered ? t.hover : t.hover.withAlpha(0), borderRadius: BorderRadius.circular(12)),
        child: icon(quiet && !hovered ? t.text2 : t.text),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// Главная кнопка: высота 46, радиус 12; при наведении чуть светлее (filter: brightness(1.1)).
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final brighter = Color.from(
        alpha: 1,
        red: (t.accentFill.r * 1.1).clamp(0, 1),
        green: (t.accentFill.g * 1.1).clamp(0, 1),
        blue: (t.accentFill.b * 1.1).clamp(0, 1));
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Opacity(
        opacity: onTap == null ? 0.6 : 1,
        child: Container(
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: hovered && onTap != null ? brighter : t.accentFill, borderRadius: BorderRadius.circular(12)),
          child: Text(label, style: uiText(14.5, 600, Colors.white, line: 14.5), textScaler: TextScaler.noScaling),
        ),
      ),
    );
  }
}

/// Поле с подписью, как .field в окне входа: подпись 12/600, поле 46 с радиусом 12.
class LabeledField extends StatefulWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.controller,
    this.placeholder = '',
    this.secret = false,
    this.autofocus = false,
    this.onSubmitted,
    this.focusNode,
  });

  final FocusNode? focusNode;

  final String label;
  final TextEditingController controller;
  final String placeholder;
  final bool secret;
  final bool autofocus;
  final VoidCallback? onSubmitted;

  @override
  State<LabeledField> createState() => _LabeledFieldState();
}

class _LabeledFieldState extends State<LabeledField> {
  late final _focus = widget.focusNode ?? FocusNode();
  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
  }

  @override
  void dispose() {
    _focus.removeListener(_changed);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final style = uiText(14, 400, t.text, line: 18);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(left: 2),
        child: Text(widget.label, style: uiText(12, 600, t.text2, line: 16), textScaler: TextScaler.noScaling),
      ),
      const SizedBox(height: 6),
      Container(
        height: 46,
        decoration: BoxDecoration(
          color: t.surf2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _focus.hasFocus ? t.accent : Colors.transparent),
          boxShadow: _focus.hasFocus ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: PlainInput(
          controller: widget.controller,
          focusNode: _focus,
          style: style,
          placeholder: widget.placeholder,
          secret: widget.secret,
          autofocus: widget.autofocus,
          onSubmitted: widget.onSubmitted,
        ),
      ),
    ]);
  }
}

/// Поле без оформления: только текст, подсказка и курсор.
class PlainInput extends StatelessWidget {
  const PlainInput({
    super.key,
    required this.controller,
    required this.style,
    this.focusNode,
    this.placeholder = '',
    this.secret = false,
    this.autofocus = false,
    this.onSubmitted,
    this.onChanged,
  });

  final TextEditingController controller;
  final TextStyle style;
  final FocusNode? focusNode;
  final String placeholder;
  final bool secret;
  final bool autofocus;
  final VoidCallback? onSubmitted;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Поле Flutter ставит строку на 3,5 точки ниже середины, чем браузер: поднимаем текст вместе с курсором
    return Transform.translate(
      offset: const Offset(0, -3.5),
      child: Center(
        child: EdgeCaret(child: TextField(
        contextMenuBuilder: inputMenu,
        controller: controller,
        focusNode: focusNode,
        obscureText: secret,
        autofocus: autofocus,
        autocorrect: false,
        enableSuggestions: false,
        style: style,
        // Высота строки ровно как задана: иначе подсказка садится ниже середины поля
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
        cursorColor: style.color,
        cursorWidth: 1,
        textAlignVertical: TextAlignVertical.center,
        onSubmitted: (_) => onSubmitted?.call(),
        onChanged: onChanged,
        decoration: InputDecoration.collapsed(hintText: placeholder, hintStyle: style.copyWith(color: t.muted)),
        )),
      ),
    );
  }
}

/// Высота абзаца как в браузере: Flutter округляет строку до целой точки (20,59 → 21), и лента из многих
/// сообщений расходится с нынешним клиентом. Блок занимает ровно «число строк × [line]».
class ExactLines extends SingleChildRenderObjectWidget {
  const ExactLines({super.key, required this.line, required Widget super.child});

  final double line;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderExactLines(line);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderExactLines).line = line;
}

class _RenderExactLines extends RenderProxyBox {
  _RenderExactLines(this._line);

  double _line;
  set line(double value) {
    if (value == _line) return;
    _line = value;
    markNeedsLayout();
  }

  double _exact(double height) => (height / _line.roundToDouble()).round() * _line;

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(Size(child!.size.width, _exact(child!.size.height)));
  }

  @override
  double computeMinIntrinsicHeight(double width) => _exact(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) => _exact(super.computeMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final s = child!.getDryLayout(constraints);
    return constraints.constrain(Size(s.width, _exact(s.height)));
  }
}

/// Полоса прокрутки как в клиенте: 5 точек, ползунок виден только пока мышь над областью.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) =>
      // Тонкая полоса с мышью — настольная; на телефоне её не тянут, а общий на вкладки ScrollController ей мешает
      !isMobile && axisDirectionToAxis(details.direction) == Axis.vertical ? _ThinScrollbar(controller: details.controller!, child: child) : child;

  // Прокрутка с отскоком от края, как в iOS
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => isMobile ? const BouncingScrollPhysics() : super.getScrollPhysics(context);
}

class _ThinScrollbar extends StatefulWidget {
  const _ThinScrollbar({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_ThinScrollbar> createState() => _ThinScrollbarState();
}

class _ThinScrollbarState extends State<_ThinScrollbar> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final muted = Tokens.of(context).muted;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: RawScrollbar(
        controller: widget.controller,
        thumbVisibility: true,
        thickness: 5,
        radius: const Radius.circular(9),
        thumbColor: muted.withValues(alpha: _hovered ? muted.a * .3 : 0),
        child: widget.child,
      ),
    );
  }
}

/// Сообщает, есть ли что прокручивать: тогда клиент на Electron отдаёт полосе 5 точек ширины.
class ScrollGutter extends StatefulWidget {
  const ScrollGutter({super.key, required this.builder});

  final Widget Function(BuildContext context, double gutter) builder;

  @override
  State<ScrollGutter> createState() => _ScrollGutterState();
}

class _ScrollGutterState extends State<ScrollGutter> {
  var _gutter = 0.0;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          final gutter = n.metrics.axis == Axis.vertical && n.metrics.maxScrollExtent - n.metrics.minScrollExtent > 0 ? 5.0 : 0.0;
          if (gutter != _gutter) setState(() => _gutter = gutter);
          return false;
        },
        child: widget.builder(context, _gutter),
      );
}

/// Меню поля ввода, как в Electron (attachInputMenu): «Вырезать / Копировать / Вставить / Выделить всё».
/// [onPaste] — своя вставка: в поле сообщения она берёт из буфера и файлы, и картинки.
Widget inputMenu(BuildContext context, EditableTextState state, {VoidCallback? onPaste}) {
  // iPhone: родное меню системы; своё — только там, где «Вставить» берёт ещё и картинки с файлами
  if (isMobile && onPaste == null && SystemContextMenu.isSupported(context)) return SystemContextMenu.editableText(editableTextState: state);
  const labels = {
    ContextMenuButtonType.cut: 'Вырезать',
    ContextMenuButtonType.copy: 'Копировать',
    ContextMenuButtonType.paste: 'Вставить',
    ContextMenuButtonType.selectAll: 'Выделить всё',
  };
  final items = <ContextMenuButtonType, ContextMenuButtonItem>{
    for (final item in state.contextMenuButtonItems)
      if (labels[item.type] case final label?) item.type: item.copyWith(label: label),
  };
  // Поле с картинкой в буфере само пункта «Вставить» не предлагает
  if (onPaste != null) {
    items[ContextMenuButtonType.paste] = ContextMenuButtonItem(
        type: ContextMenuButtonType.paste,
        label: labels[ContextMenuButtonType.paste],
        onPressed: () {
          state.hideToolbar();
          onPaste();
        });
  }
  // На macOS Flutter этот пункт не даёт, а в Electron он есть всегда
  if (state.textEditingValue.text.isNotEmpty) {
    items[ContextMenuButtonType.selectAll] ??= ContextMenuButtonItem(
        type: ContextMenuButtonType.selectAll,
        label: labels[ContextMenuButtonType.selectAll],
        onPressed: () {
          state.selectAll(SelectionChangedCause.toolbar);
          state.hideToolbar();
        });
  }
  return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors, buttonItems: [for (final type in labels.keys) ?items[type]]);
}

/// Отметка «в сети» на аватаре (.presence-dot): кружок, а у вошедшего с телефона — значок телефона (.mob).
/// Ставится прямо в Stack аватара; [size] — кружок без ободка [ring] цвета фона.
class PresenceMark extends StatelessWidget {
  const PresenceMark({super.key, required this.status, required this.halo, this.mobile = false, this.size = 13, this.ring = 2.5, this.inset = 0});

  /// online или away.
  final String status;
  final Color halo;
  final bool mobile;
  final double size, ring;
  /// Отступ кружка от правого нижнего угла аватара.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (mobile && status == 'online') {
      return Positioned(
        right: 1 + inset,
        bottom: inset,
        child: Container(
          width: 10,
          height: 15,
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: .5),
          decoration: BoxDecoration(
              color: halo,
              borderRadius: BorderRadius.circular(2.5),
              border: Border.all(color: t.online, width: 1.6),
              boxShadow: [BoxShadow(color: halo, spreadRadius: 2)]),
          child: Container(width: 1.6, height: 1.6, decoration: BoxDecoration(color: t.online, shape: BoxShape.circle)),
        ),
      );
    }
    return Positioned(
      right: inset - ring,
      bottom: inset - ring,
      child: Container(
        width: size + ring * 2,
        height: size + ring * 2,
        padding: EdgeInsets.all(ring),
        decoration: BoxDecoration(color: halo, shape: BoxShape.circle),
        child: DecoratedBox(decoration: BoxDecoration(color: status == 'away' ? Tokens.away : t.online, shape: BoxShape.circle)),
      ),
    );
  }
}

/// Курсор поля ввода — сразу после буквы, как в прежнем клиенте. На macOS Material сдвигает его на 2 физических пикселя
/// влево, и на обычном (не Retina) экране он ложится на букву; сдвиг берётся из темы, поэтому поле оформляется как на Windows.
class EdgeCaret extends StatelessWidget {
  const EdgeCaret({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.platform != TargetPlatform.macOS) return child;
    return Theme(data: theme.copyWith(platform: TargetPlatform.windows), child: child);
  }
}

/// Крутящийся индикатор: на телефоне — системный, из спиц.
class Spinner extends StatelessWidget {
  const Spinner({super.key, this.size = 16, this.color, this.track});

  final double size;
  final Color? color, track;

  @override
  Widget build(BuildContext context) => isMobile
      ? CupertinoActivityIndicator(radius: size / 2 + 1, color: color)
      : SizedBox(width: size, height: size, child: CircularProgressIndicator(strokeWidth: 2, color: color, backgroundColor: track));
}
