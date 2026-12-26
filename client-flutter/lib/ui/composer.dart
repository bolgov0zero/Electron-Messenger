// Поле ввода (#input-wrap): «+», поле с эмодзи и кнопка отправки. Enter отправляет, Shift+Enter переносит строку.
// Над полем — плашки «ответ», «пересылка», «редактирование» (.composer-slot).
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/conversation.dart';
import '../core/format.dart';
import '../core/markup.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';

/// Текст сообщения для плашек и цитат; у вложения без подписи — его название.
String messageSnippet(Message message) {
  final text = plainText(message.text).trim();
  if (text.isNotEmpty) return text;
  final a = message.attachment;
  if (a == null) return '';
  final mime = a['mime'] as String? ?? '';
  return mime.startsWith('image/') ? '📷 Фото' : (mime.startsWith('video/') ? '🎬 Видео' : '📎 ${a['name'] ?? 'Файл'}');
}

class Composer extends StatefulWidget {
  const Composer({super.key, required this.account, required this.chatId, this.conversation});

  final AccountSession account;
  final int chatId;
  final Conversation? conversation;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final _text = TextEditingController(text: widget.account.drafts[widget.chatId] ?? '');
  late final _focus = FocusNode(onKeyEvent: _key);
  int? _editingId;
  Message? _replying;
  Map<String, dynamic>? _forwarding;

  Conversation? get conversation => widget.conversation;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    conversation?.addListener(_modeChanged);
    _modeChanged();
  }

  @override
  void dispose() {
    conversation?.removeListener(_modeChanged);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // Начали отвечать, пересылать или править — поле получает фокус, а при правке и текст сообщения
  void _modeChanged() {
    final c = conversation;
    if (c == null) return;
    final editing = c.editing;
    if (editing?.id != _editingId) {
      _editingId = editing?.id;
      final value = editing?.text ?? widget.account.drafts[widget.chatId] ?? '';
      _text.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
      _focus.requestFocus();
    }
    if (c.replyTo != _replying || c.forward != _forwarding) {
      _replying = c.replyTo;
      _forwarding = c.forward;
      if (_replying != null || _forwarding != null) _focus.requestFocus();
    }
    if (mounted) setState(() {});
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
    final account = widget.account, c = conversation;
    final text = cleanText(_text.text);
    if (c?.editing != null) {
      // Пустой текст — правка отменяется (submitEdit)
      if (text.isNotEmpty && text != c!.editing!.text && !account.editMessage(c.editing!.id, text)) {
        showActionToast(context, 'Нет связи с сервером');
        return;
      }
      c!.cancelEditing();
      return;
    }
    final forward = c?.forward, reply = c?.replyTo;
    if (text.isEmpty && forward == null) return;
    final extra = <String, dynamic>{};
    final view = <String, dynamic>{};
    if (reply != null) {
      extra['reply_to_id'] = reply.id;
      if (c!.replyQuote != null) extra['reply_quote'] = c.replyQuote;
      view.addAll({
        'reply_text': messageSnippet(reply),
        'reply_sender_name': reply.senderName,
        'reply_sender_id': reply.senderId,
        'reply_sender_tag': reply.senderTag,
      });
    }
    if (forward != null) extra['forward_data'] = forward;
    _text.clear();
    account.sendText(widget.chatId, text, extra: extra, view: view);
    c?.cancelReply();
    c?.cancelForward();
    // Ушли вглубь истории — после отправки возвращаемся к последним
    if (c?.hasMoreAfter ?? false) c!.loadLatest();
    setState(() {});
    _focus.requestFocus();
  }

  void _changed(String value) {
    if (conversation?.editing == null) {
      if (value.isEmpty) {
        widget.account.drafts.remove(widget.chatId);
      } else {
        widget.account.drafts[widget.chatId] = value;
        widget.account.sendTyping(widget.chatId);
      }
    }
    setState(() {});
  }

  List<Widget> _bars(Tokens t) {
    final c = conversation;
    if (c == null) return const [];
    Widget bar(Widget child, VoidCallback onClose) => Container(
          height: 48,
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
          child: Stack(children: [
            Positioned(left: 7, top: 7, bottom: 7, width: 3, child: DecoratedBox(decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(2)))),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
              child: Row(children: [
                Expanded(child: child),
                const SizedBox(width: 8),
                Hover(
                  onTap: onClose,
                  builder: (context, hovered) => Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                    child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
                  ),
                ),
              ]),
            ),
          ]),
        );
    Widget quoted(String name, String text) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Line(name, uiText(12, 700, t.accent, line: 16)),
          Line(text, uiText(12, 400, t.muted, line: 16)),
        ]);
    final reply = c.replyTo, forward = c.forward;
    return [
      if (reply != null) bar(quoted(reply.senderName, c.replyQuote ?? messageSnippet(reply)), c.cancelReply),
      if (forward != null)
        bar(
            quoted('Переслано от ${forward['name'] ?? ''}',
                plainText('${forward['text'] ?? ''}').isEmpty && forward['attachment'] != null ? '📎 Вложение' : plainText('${forward['text'] ?? ''}')),
            c.cancelForward),
      if (c.editing != null)
        bar(Align(alignment: Alignment.centerLeft, child: Line('Редактирование', uiText(12, 400, t.accent, line: 16))), c.cancelEditing),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final ready = _text.text.trim().isNotEmpty || conversation?.forward != null;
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
    final bars = _bars(t);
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: const Cubic(.32, .72, 0, 1),
                alignment: Alignment.topCenter,
                child: bars.isEmpty
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                          for (final (i, bar) in bars.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: bar),
                        ]),
                      ),
              ),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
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
                        // Нажатие по ленте или меню не должно отбирать фокус у поля
                        onTapOutside: (_) {},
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
