// Поле ввода (#input-wrap): «+», поле с эмодзи и кнопка отправки. Enter отправляет, Shift+Enter переносит строку.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/account_session.dart';
import '../core/markup.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

class Composer extends StatefulWidget {
  const Composer({super.key, required this.account, required this.chatId});

  final AccountSession account;
  final int chatId;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final _text = TextEditingController(text: widget.account.drafts[widget.chatId] ?? '');
  late final _focus = FocusNode(onKeyEvent: _key);

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final enter = event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter;
    // Пока идёт набор с IME, Enter принадлежит ему
    if (event is! KeyDownEvent || !enter || HardwareKeyboard.instance.isShiftPressed || !_text.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  void _send() {
    final text = cleanText(_text.text);
    if (text.isEmpty) return;
    _text.clear();
    widget.account.sendText(widget.chatId, text);
    setState(() {});
    _focus.requestFocus();
  }

  void _changed(String value) {
    if (value.isEmpty) {
      widget.account.drafts.remove(widget.chatId);
    } else {
      widget.account.drafts[widget.chatId] = value;
      widget.account.sendTyping(widget.chatId);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final ready = _text.text.trim().isNotEmpty;
    final style = uiText(15, 400, t.text, line: 20);
    Widget square(Widget child, {Color? color, VoidCallback? onTap}) => Hover(
          onTap: onTap ?? () {},
          builder: (context, hovered) => Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color ?? t.surf2, borderRadius: BorderRadius.circular(12)),
            child: child,
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        square(Ic(AppIcon.attach, size: 20, color: t.text2)),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 148),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 0, 14),
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      style: style.copyWith(fontFamilyFallback: [...uiFontFallback, ...emojiFamilies]),
                      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
                      cursorColor: t.text,
                      cursorWidth: 1,
                      onChanged: _changed,
                      decoration: InputDecoration.collapsed(hintText: 'Сообщение…', hintStyle: style.copyWith(color: t.muted)),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 6, 6),
                child: IconBtn(icon: (_) => Ic(AppIcon.smile, size: 18, color: t.text2), onTap: () {}),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        // Пустое поле — микрофон (голосовые появятся на этапе 5), с текстом — отправка
        ready
            ? square(const Ic(AppIcon.send, size: 20, color: Colors.white), color: t.accentFill, onTap: _send)
            : square(Ic(AppIcon.mic, size: 20, color: t.text2)),
      ]),
    );
  }
}
