// Элементы настроек (.cs-… в flat.css): подписи разделов, карточки со строками, кнопки, тумблеры, переключатели.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextField, OverlayVisibilityMode;
import 'dart:async';
import '../mobile/glass.dart';
import '../mobile/ios.dart';
import '../../platform/mobile.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/motion.dart';
import '../design/controls.dart';
import '../design/emoji.dart';
import '../design/icons.dart';
import '../design/tokens.dart';

/// Фон карточки: чуть темнее панели.
Color cardColor(Tokens t) => Color.lerp(t.sideBg, t.text, .04)!;
/// Вторичная кнопка.
Color secondaryColor(Tokens t) => Color.lerp(t.sideBg, t.text, .08)!;
Color dividerColor(Tokens t) => t.line.withValues(alpha: t.dark ? .1 : .09);

/// Телефон: страница настроек — серый фон и белые группы, как в «Настройках» iOS.
class IosGrouped extends InheritedWidget {
  const IosGrouped({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<IosGrouped>() != null;

  @override
  bool updateShouldNotify(IosGrouped oldWidget) => false;
}

/// Подпись раздела над карточкой.
class GroupTitle extends StatelessWidget {
  const GroupTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: isMobile ? const EdgeInsets.only(left: 16, top: 4, bottom: 8) : const EdgeInsets.only(left: 6, top: 4, bottom: 6),
        // iOS 26: заголовок раздела обычным регистром и чуть жирнее
        child: Text(isMobile ? text : text.toUpperCase(),
            style: isMobile ? uiText(15, 600, Tokens.of(context).muted, line: 20) : uiText(11, 700, Tokens.of(context).muted, line: 14, spacing: .6),
            textScaler: TextScaler.noScaling),
      );
}

/// Карточка со строками; между ними черта.
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children, this.color});

  final List<Widget> children;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget card(Widget child) {
      final fill = color ?? (IosGrouped.of(context) ? t.sideBg : cardColor(t));
      if (!isMobile) return DecoratedBox(decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(16)), child: child);
      // Крупные непрерывные углы iOS 26; подсветка нажатой строки обрезается по ним же
      return ClipRSuperellipse(borderRadius: BorderRadius.circular(kCardRadius), child: ColoredBox(color: fill, child: child));
    }

    return card(
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (final (i, child) in children.indexed) ...[
          // На iOS черта начинается от текста
          if (i > 0) Container(height: isMobile ? .5 : 1, margin: EdgeInsets.only(left: isMobile ? 16 : 0, right: isMobile ? 16 : 0), color: isMobile ? t.line : dividerColor(t)),
          child,
        ],
      ]),
    );
  }
}

/// Заголовок и пояснение строки.
class RowText extends StatelessWidget {
  const RowText(this.title, this.about, {super.key, this.titleColor, this.aboutColor});

  final String title;
  final String? about;
  final Color? titleColor, aboutColor;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(title, style: isMobile ? uiText(17, 400, titleColor ?? t.text, line: 22) : uiText(13.5, 600, titleColor ?? t.text, line: 18), textScaler: TextScaler.noScaling),
      if (about != null) ...[
        const SizedBox(height: 2),
        // Как в оригинале: пояснение не шире 56 знаков «0»
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 473), child: Text(about!, style: uiText(isMobile ? 13 : 12, 400, aboutColor ?? t.text2, line: isMobile ? 18 : 17), textScaler: TextScaler.noScaling)),
      ],
    ]);
  }
}

/// Строка карточки: текст слева, управление справа.
class SettingsRow extends StatelessWidget {
  const SettingsRow({super.key, required this.title, this.about, this.trailing, this.titleColor, this.aboutColor});

  final String title;
  final String? about;
  final Widget? trailing;
  final Color? titleColor, aboutColor;

  // Телефон: кнопка рядом с подписью — не по-iOS; нажимается вся строка, справа стрелка или значок
  Widget _action(BuildContext context, SettingsButton button) {
    final t = Tokens.of(context);
    final destructive = button.kind == ButtonKind.danger || button.kind == ButtonKind.dangerFill;
    final word = button.small;
    return Opacity(
      opacity: button.onTap == null ? .4 : 1,
      child: Press(
        onTap: button.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(children: [
              Expanded(child: RowText(title, about, titleColor: titleColor ?? (destructive ? t.danger : null), aboutColor: aboutColor)),
              const SizedBox(width: 12),
              if (word)
                Text(button.label, style: uiText(17, 400, destructive ? t.danger : t.accentInk, line: 22), textScaler: TextScaler.noScaling)
              else if (button.icon == AppIcon.copy)
                Ic(AppIcon.copy, size: 19, color: t.accentInk)
              else if (!destructive)
                Ic(AppIcon.next, size: 14, color: t.muted),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final button = trailing;
    if (isMobile && button is SettingsButton) return _action(context, button);
    // На телефоне переключатели с вариантами рядом с подписью не помещаются: они встают под ней
    final control = trailing;
    // Один тумблер, даже завёрнутый в ряд, остаётся справа
    final switchOnly = control is SettingsSwitch || (control is Row && control.children.length == 1 && control.children.first is SettingsSwitch);
    final below = isMobile && control != null && !switchOnly;
    final text = RowText(title, about, titleColor: titleColor, aboutColor: aboutColor);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 18, vertical: isMobile ? 11 : 14),
      child: below
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              text,
              const SizedBox(height: 10),
              if (trailing is Segmented) SizedBox(width: double.infinity, child: trailing!) else trailing!,
            ])
          : Row(children: [
              Expanded(child: text),
              if (trailing != null) ...[const SizedBox(width: 16), trailing!],
            ]),
    );
  }
}

/// dangerFill — сплошная красная (.ha-btn-danger).
enum ButtonKind { secondary, solid, soft, danger, dangerFill }

/// Кнопка настроек (.cs-btn).
class SettingsButton extends StatelessWidget {
  const SettingsButton(this.label, {super.key, required this.onTap, this.kind = ButtonKind.secondary, this.icon, this.small = false, this.wide = false});

  final String label;
  /// null — кнопка неактивна.
  final VoidCallback? onTap;
  final ButtonKind kind;
  final AppIcon? icon;
  final bool small, wide;

  /// Кнопка iOS: заливка для главного действия, цветной текст на мягком фоне для остальных.
  Widget _phone(Tokens t) {
    final (background, color) = switch (kind) {
      ButtonKind.solid => (t.accentFill, Colors.white),
      ButtonKind.dangerFill => (t.danger, Colors.white),
      ButtonKind.danger => (t.danger.withValues(alpha: .12), t.danger),
      ButtonKind.soft || ButtonKind.secondary => (t.text.withValues(alpha: .06), t.accentInk),
    };
    return Opacity(
      opacity: onTap == null ? .4 : 1,
      child: Press(
        dim: true,
        onTap: onTap,
        child: Container(
          height: wide ? 50 : (small ? 34 : 40),
          width: wide ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18),
          decoration: ShapeDecoration(color: background, shape: const StadiumBorder()),
          child: Row(mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[Ic(icon!, size: 17, color: color), const SizedBox(width: 7)],
            Text(label, style: uiText(wide ? 17 : 15, 600, color, line: wide ? 22 : 20), textScaler: TextScaler.noScaling),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (isMobile) return _phone(t);
    return Hover(
      onTap: onTap,
      builder: (context, hovered) {
        final active = onTap != null;
        final (background, color) = switch (kind) {
          ButtonKind.solid => (hovered && active ? Color.lerp(t.accentFill, Colors.white, .1)! : t.accentFill, Colors.white),
          ButtonKind.soft => (t.accentSoft, t.accentInk),
          ButtonKind.dangerFill => (t.danger, Colors.white),
          ButtonKind.danger => (Color.lerp(t.sideBg, t.danger, hovered ? .2 : .11)!, t.danger),
          ButtonKind.secondary => (hovered && active ? Color.lerp(t.sideBg, t.text, .14)! : secondaryColor(t), t.text),
        };
        return Opacity(
          opacity: active ? 1 : .45,
          child: Container(
            height: small ? 30 : 36,
            width: wide ? double.infinity : null,
            padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18),
            decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              if (icon != null) ...[Ic(icon!, size: 16, color: color), const SizedBox(width: 8)],
              Text(label, style: uiText(small ? 12.5 : 13, 600, color, line: 16), textScaler: TextScaler.noScaling),
            ]),
          ),
        );
      },
    );
  }
}

/// Тумблер 40×24 (.cs-tg).
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.value, required this.onChanged, this.label});

  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (isMobile) return IosSwitch(value: value, onChanged: onChanged);
    return Semantics(
      label: label,
      toggled: value,
      child: Hover(
        onTap: () => onChanged(!value),
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 40,
          height: 24,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: value ? t.accentFill : Color.lerp(t.sideBg, t.text, .18), borderRadius: BorderRadius.circular(8)),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(width: 18, height: 18, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6))),
          ),
        ),
      ),
    );
  }
}

/// Переключатель из нескольких вариантов (.cs-seg).
class Segmented<T> extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.value, required this.onChanged, this.enabled = true, this.itemWidth = 44});

  final double itemWidth;

  final List<(T, Widget Function(Color color), String? tooltip)> items;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (isMobile) {
      return IgnorePointer(
        ignoring: !enabled,
        child: Opacity(
          opacity: enabled ? 1 : .45,
          child: IntrinsicWidth(
            child: Segments<T>(
              items: [for (final (item, _, tooltip) in items) (item, tooltip ?? '')],
              value: value,
              onChanged: onChanged,
              face: (item, color) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8), child: items.firstWhere((e) => e.$1 == item).$2(color)),
            ),
          ),
        ),
      );
    }
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: Container(
        height: 34,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
        child: SlideSelection(
          selected: value,
          decoration: BoxDecoration(color: t.dark ? const Color(0xFF2D353F) : t.sideBg, borderRadius: BorderRadius.circular(11), boxShadow: t.segmentShadow),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, (item, child, tooltip)) in items.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            Hover(
              onTap: enabled ? () => onChanged(item) : null,
              builder: (context, hovered) {
                final on = item == value;
                final button = Container(
                  height: 28,
                  constraints: BoxConstraints(minWidth: itemWidth),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(widthFactor: 1, child: child(on || hovered ? t.text : t.text2)),
                );
                return SlideTarget(id: item as Object, child: tooltip == null ? button : Semantics(label: tooltip, button: true, child: button));
              },
            ),
          ],
        ]),
        ),
      ),
    );
  }
}

/// Значок и подпись в переключателе.
Widget Function(Color) segmentLabel(String text, [AppIcon? icon]) => (color) => Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[Ic(icon, size: 16, color: color), const SizedBox(width: 6)],
      Text(text, style: uiText(isMobile ? 14 : 12.5, 600, color, line: isMobile ? 18 : 16), textScaler: TextScaler.noScaling),
    ]);

/// Поле ввода настроек (.cs-inp): фон surf2, высота 40, при фокусе — кольцо акцента.
class SettingsField extends StatefulWidget {
  const SettingsField({super.key, required this.controller, this.placeholder = '', this.secret = false, this.trailing, this.onChanged, this.onSubmitted, this.bad = false, this.maxLength, this.autofocus = false, this.leading, this.onCancel, this.onBlur});

  final TextEditingController controller;
  final String placeholder;
  final bool secret, bad, autofocus;
  final Widget? trailing, leading;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  /// Escape в поле; без него Escape уходит выше и закрывает окно.
  final VoidCallback? onCancel;
  final VoidCallback? onBlur;
  final int? maxLength;

  @override
  State<SettingsField> createState() => _SettingsFieldState();
}

class _SettingsFieldState extends State<SettingsField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) widget.onBlur?.call();
      if (mounted) setState(() {});
    });
    _focus.onKeyEvent = (node, event) {
      if (widget.onCancel == null || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
      widget.onCancel!();
      return KeyEventResult.handled;
    };
    if (widget.autofocus) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final focused = _focus.hasFocus;
    return Container(
      height: isMobile ? 46 : 40,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: BoxDecoration(
        color: t.surf2,
        borderRadius: BorderRadius.circular(isMobile ? 23 : 12),
        border: Border.all(color: widget.bad ? t.danger : (focused ? t.accent : Colors.transparent)),
        boxShadow: focused && !widget.bad ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
      ),
      child: Row(children: [
        if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 8)],
        Expanded(
          child: EdgeCaret(child: TextField(
            contextMenuBuilder: inputMenu,
            controller: widget.controller,
            focusNode: _focus,
            obscureText: widget.secret,
            onChanged: (value) {
              final max = widget.maxLength;
              if (max != null && value.characters.length > max) widget.controller.text = value.characters.take(max).toString();
              widget.onChanged?.call(widget.controller.text);
            },
            onSubmitted: widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
            style: isMobile ? uiText(17, 400, t.text, line: 22) : uiText(13.5, 400, t.text, line: 18),
            cursorColor: isMobile ? t.accent : t.text,
            cursorWidth: isMobile ? 2 : 1,
            decoration: InputDecoration.collapsed(hintText: widget.placeholder, hintStyle: isMobile ? uiText(17, 400, t.muted, line: 22) : uiText(13.5, 400, t.muted, line: 18)),
          )),
        ),
        if (widget.trailing != null) ...[const SizedBox(width: 8), widget.trailing!],
      ]),
    );
  }
}

/// Пустой раздел: значок, заголовок и пояснение (.cs-stub).
class SettingsStub extends StatelessWidget {
  const SettingsStub({super.key, required this.icon, required this.title, required this.about});

  final AppIcon icon;
  final String title, about;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Пустой экран iOS: крупный приглушённый значок без подложки
    if (isMobile) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 90, 24, 40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Ic(icon, size: 52, color: t.muted),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: uiText(22, 700, t.text, line: 28), textScaler: TextScaler.noScaling),
            const SizedBox(height: 8),
            Text(about, textAlign: TextAlign.center, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling),
          ]),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(18)),
              child: Center(child: Ic(icon, size: 24, color: t.accentInk)),
            ),
            const SizedBox(height: 16),
            Line(title, uiText(14, 700, t.text, line: 18)),
            const SizedBox(height: 6),
            Text(about, textAlign: TextAlign.center, style: uiText(12.5, 400, t.text2, line: 19), textScaler: TextScaler.noScaling),
          ]),
        ),
      ),
    );
  }
}

/// Подсказка под карточкой.
class SettingsHint extends StatelessWidget {
  const SettingsHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 8),
        child: Text(text, style: uiText(isMobile ? 13 : 12, 400, Tokens.of(context).muted, line: isMobile ? 18 : 17), textScaler: TextScaler.noScaling),
      );
}

/// Выпадающий список настроек (.cl-sel): высота 32, радиус 12.
class SettingsSelect<T> extends StatefulWidget {
  const SettingsSelect({super.key, required this.width, required this.options, required this.value, required this.onChanged, this.height = 32, this.fit = false});

  /// Ширина по самому длинному варианту, как у select в браузере.
  final bool fit;

  /// Наибольшая ширина, если [fit]; иначе ширина поля.
  final double width, height;
  final List<(String, T)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  State<SettingsSelect<T>> createState() => _SettingsSelectState<T>();
}

class _SettingsSelectState<T> extends State<SettingsSelect<T>> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final current = widget.options.where((o) => o.$2 == widget.value).firstOrNull ?? widget.options.first;
    var width = widget.width;
    if (widget.fit) {
      var longest = 0.0;
      for (final (label, _) in widget.options) {
        final painter = TextPainter(text: TextSpan(text: label, style: uiText(13, 400, t.text)), textDirection: TextDirection.ltr)..layout();
        longest = painter.width > longest ? painter.width : longest;
        painter.dispose();
      }
      // поля по 10, рамка и стрелка
      width = (longest.ceilToDouble() + 20 + 30).clamp(0, widget.width);
    }
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(t.sideBg),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      ),
      menuChildren: [
        for (final (label, value) in widget.options)
          MenuItemButton(
            onPressed: () => widget.onChanged(value),
            style: ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(width - 8, 32)),
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
              shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
            ),
            trailingIcon: value == widget.value ? Ic(AppIcon.check, size: 14, color: t.accentInk) : null,
            child: Text(label, style: uiText(13, 500, t.text, line: 17), textScaler: TextScaler.noScaling),
          ),
      ],
      builder: (context, controller, _) => isMobile
          ? Press(
              dim: true,
              onTap: () => unawaited(showActions(context, [
                for (final (label, value) in widget.options) SheetAction(label, () => widget.onChanged(value), checked: value == widget.value),
              ])),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(current.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 400, t.accentInk, line: 22), textScaler: TextScaler.noScaling)),
                  const SizedBox(width: 6),
                  Ic(AppIcon.chevron, size: 14, color: t.accentInk),
                ]),
              ),
            )
          : Hover(
        onTap: () => isMobile
            ? unawaited(showActions(context, [
                for (final (label, value) in widget.options) SheetAction(label, () => widget.onChanged(value), checked: value == widget.value),
              ]))
            : (controller.isOpen ? controller.close() : controller.open()),
        builder: (context, hovered) => Container(
          width: width,
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(isMobile ? 99 : 12)),
          child: Row(children: [
            Expanded(child: Text(current.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(13, 400, t.text, line: 17), textScaler: TextScaler.noScaling)),
            Ic(AppIcon.chevron, size: 14, color: t.muted),
          ]),
        ),
      ),
    );
  }
}

/// Строка сгруппированного списка iOS: подпись, справа значение, значок или стрелка.
class IosRow extends StatelessWidget {
  const IosRow(this.title, {super.key, this.value, this.valueColor, this.onTap, this.color, this.trailing, this.center = false, this.chevron = false});

  final String title;
  final String? value;
  final Color? color, valueColor;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// Строка-действие посередине («Выйти»).
  final bool center;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final label = Text(title,
        maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: center ? TextAlign.center : TextAlign.start, style: uiText(17, 400, color ?? t.text, line: 22), textScaler: TextScaler.noScaling);
    return Press(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            if (center || value == null) Expanded(child: label) else label,
            if (value != null) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(value!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: uiText(17, 400, valueColor ?? t.muted, line: 22), textScaler: TextScaler.noScaling),
              ),
            ],
            if (trailing != null) ...[const SizedBox(width: 10), trailing!],
            if (chevron) ...[const SizedBox(width: 8), Ic(AppIcon.next, size: 14, color: t.muted)],
          ]),
        ),
      ),
    );
  }
}

/// Поле ввода строкой внутри группы iOS: без своей рамки.
class IosFieldRow extends StatelessWidget {
  const IosFieldRow({super.key, required this.controller, this.label, this.placeholder = '', this.secret = false, this.autofocus = false, this.onChanged, this.onSubmitted, this.trailing, this.maxLength});

  final TextEditingController controller;
  final String? label;
  final String placeholder;
  final bool secret, autofocus;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final Widget? trailing;
  final int? maxLength;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 12),
      child: Row(children: [
        if (label != null) SizedBox(width: 104, child: Text(label!, style: uiText(17, 400, t.text, line: 22), textScaler: TextScaler.noScaling)),
        Expanded(
          child: CupertinoTextField(
            controller: controller,
            placeholder: placeholder,
            obscureText: secret,
            autofocus: autofocus,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: maxLength,
            onChanged: onChanged,
            onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
            contextMenuBuilder: inputMenu,
            clearButtonMode: secret ? OverlayVisibilityMode.never : OverlayVisibilityMode.editing,
            decoration: null,
            padding: const EdgeInsets.symmetric(vertical: 14),
            style: uiText(17, 400, t.text, line: 22),
            placeholderStyle: uiText(17, 400, t.muted, line: 22),
            cursorColor: t.accent,
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ]),
    );
  }
}
