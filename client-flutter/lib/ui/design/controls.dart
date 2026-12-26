// Повторяющиеся элементы клиента: кнопка, поле ввода, иконочная кнопка. Размеры — из «кита» flat.css.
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
  var _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: widget.onTap == null ? MouseCursor.defer : widget.cursor,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: widget.builder(context, _hovered)),
      );
}

/// Кнопка без фона 36×36 с радиусом 12.
class IconBtn extends StatelessWidget {
  const IconBtn({super.key, required this.icon, required this.onTap, this.tooltip});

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
        child: icon(t.text),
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
        child: TextField(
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
        ),
      ),
    );
  }
}
