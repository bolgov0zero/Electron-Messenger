// Одно сообщение в ленте (renderMsgIRC и стили .irc-… / .msg-bubble). Размеры сняты с нынешнего клиента.
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'dart:math';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/appearance.dart';
import '../core/attachment.dart';
import '../core/conversation.dart';
import '../core/flag.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/media_cache.dart';
import '../core/outbox.dart';
import 'attachments.dart';
import 'cached_image.dart';
import 'chat_row.dart' show Ticks;
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/motion.dart';
import 'design/secret_dust.dart';
import 'design/tokens.dart';

String clock(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Плашка посередине: дата или «Непрочитанные сообщения».
class DividerPill extends StatelessWidget {
  const DividerPill(this.label, {super.key, this.unread = false, this.first = false});

  final String label;
  final bool unread, first;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // .date-divider: по 6 точек сверху и снизу (плюс промежуток ленты); самая верхняя плашка «прилипает» на 2 точки ниже
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Transform.translate(
        offset: Offset(0, first ? 2 : 0),
        child: Center(
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: unread ? t.accentSoft : t.chip, borderRadius: BorderRadius.circular(10)),
          child: Center(
            widthFactor: 1,
            child: Text(label, style: uiText(12, 600, unread ? t.accentInk : t.text2, line: 16), textScaler: TextScaler.noScaling),
          ),
        ),
        ),
      ),
    );
  }
}

/// Служебная строка: добавили или убрали участника, объявление.
class SystemNote extends StatelessWidget {
  const SystemNote(this.message, {super.key});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final (icon, background, color) = switch (message.systemKind) {
      'member_add' => (AppIcon.memberAdd, t.accentSoft, t.accentInk),
      'member_remove' => (AppIcon.memberRemove, t.chip, t.text2),
      _ => (AppIcon.bell, Color.lerp(t.sideBg, t.danger, .11)!, t.danger),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Ic(icon, size: 13, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: ExactLines(
                line: 16.2,
                child: Text.rich(TextSpan(children: emojiSpans(message.text, uiText(12, 400, color, line: 16.2))), textScaler: TextScaler.noScaling),
              ),
            ),
            const SizedBox(width: 8),
            Text(clock(message.sentAt), style: uiText(11, 400, color.withValues(alpha: .6), line: 15), textScaler: TextScaler.noScaling),
          ]),
        ),
      ),
    );
  }
}

/// Что можно сделать с сообщением мышью.
class MessageActions {
  const MessageActions({required this.menu, required this.reply, required this.react, required this.jump, required this.link, required this.mention, required this.device, required this.open});

  /// Нажатие на фото или видео.
  final void Function(Message message, Att att) open;

  /// Нажатие на ссылку или карточку ссылки.
  final void Function(String url) link;
  /// Нажатие на имя автора — вставить его в поле ввода.
  final void Function(String name) mention;

  /// Правый клик: сообщение и выделенный в нём фрагмент.
  final void Function(Message message, String? selected) menu;
  final void Function(Message message) reply;
  final void Function(int messageId, String emoji) react;
  /// Нажатие на цитату — переход к исходному сообщению.
  final void Function(int messageId) jump;
  /// Кнопка об устройстве в служебном сообщении.
  final void Function(int deviceId, bool block) device;
}

/// Данные для пузыря: своё сообщение с сервера или ещё не отправленное.
class MessageRow extends StatefulWidget {
  const MessageRow({
    super.key,
    required this.account,
    required this.message,
    required this.mine,
    required this.first,
    required this.tail,
    required this.group,
    this.pending,
    this.actions,
    this.bubbleKey,
    this.highlight = 0,
    this.mentions = const {},
    this.search,
    this.fresh = const {},
  });

  /// Кого можно упомянуть в этом чате: имя или логин → цвет.
  final Map<String, String> mentions;
  /// Что подсвечивать по поиску в чате; [current] — это найденное выбрано.
  final ({List<String> terms, bool current})? search;

  /// Реакции, поставленные только что.
  final Set<String> fresh;

  final AccountSession account;
  final Message message;
  final bool mine;

  /// Первое и последнее в серии.
  final bool first, tail;

  /// Группа или комната: имя и аватарка собеседника.
  final bool group;
  final Pending? pending;

  /// null — строка только показывается (копия под меню) или сообщение ещё не на сервере.
  final MessageActions? actions;
  final Key? bubbleKey;
  /// Растёт при каждом переходе к этому сообщению: пузырь подсвечивается.
  final int highlight;

  @override
  State<MessageRow> createState() => _MessageRowState();
}

class _MessageRowState extends State<MessageRow> {
  String? _selected;
  // Клик по реакции или цитате — не половина двойного клика по сообщению
  var _claimed = false;
  Duration? _lastDown;
  Offset _lastAt = Offset.zero;

  void _down(PointerDownEvent e) {
    final actions = widget.actions;
    final claimed = _claimed;
    _claimed = false;
    if (actions == null || widget.message.deleted) return;
    final macControl = defaultTargetPlatform == TargetPlatform.macOS && HardwareKeyboard.instance.isControlPressed;
    if (e.buttons == kSecondaryMouseButton || (e.buttons == kPrimaryMouseButton && macControl)) {
      actions.menu(widget.message, _selected);
      return;
    }
    if (e.buttons != kPrimaryMouseButton || claimed) {
      _lastDown = null;
      return;
    }
    final last = _lastDown;
    if (last != null && e.timeStamp - last < const Duration(milliseconds: 400) && (e.position - _lastAt).distance < 6) {
      _lastDown = null;
      // Телефон: двойное нажатие ставит «сердце», а отвечают смахиванием
      isMobile ? actions.react(widget.message.id, '❤️') : actions.reply(widget.message);
      if (isMobile) bump();
    } else {
      _lastDown = e.timeStamp;
      _lastAt = e.position;
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message, mine = widget.mine, tail = widget.tail, pending = widget.pending, account = widget.account;
    final avatarColumn = widget.group && !mine;
    final actions = widget.actions;
    final row = GestureDetector(
      // Телефон: меню сообщения — долгим нажатием
      onLongPress: !isMobile || actions == null || message.deleted
          ? null
          : () {
              bump();
              hideKeyboard();
              actions.menu(message, null);
            },
      child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        child: LayoutBuilder(builder: (context, constraints) {
          final content = min(560.0, constraints.maxWidth * .82);
          final bubble = KeyedSubtree(
            key: widget.bubbleKey,
            child: _Bubble(
              account: account,
              message: message,
              mine: mine,
              first: widget.first,
              tail: tail,
              group: widget.group,
              pending: pending,
              actions: widget.actions,
              highlight: widget.highlight,
              claim: () => _claimed = true,
              onSelection: (text) => _selected = text,
              mentions: widget.mentions,
              search: widget.search,
              fresh: widget.fresh,
            ),
          );
          final column = Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: content),
              child: avatarColumn
                  ? Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      // Аватарка только у последнего в серии, место под неё держат все
                      SizedBox(
                        width: 36,
                        height: tail ? 36 : 0,
                        child: tail
                            ? Avatar(
                                size: 36,
                                fontSize: 12,
                                letters: initials(message.senderName),
                                color: avatarColorName(message.senderId ?? 0, message.senderTag),
                                url: message.senderId == null ? null : account.avatarUrl('users', message.senderId!),
                              )
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: bubble),
                    ])
                  : bubble,
            ),
            if (pending?.state == SendState.failed)
              _FailNote(label: 'Не отправлено', retry: () => account.outbox.retry(pending!.clientId), remove: () => account.dropPending(pending!.clientId))
            else if (mine && message.undelivered != null)
              _FailNote(label: 'Не доставлено', retry: () => account.resendMessage(message.id), remove: () => account.deleteMessage(message.id)),
          ]);
          // Ещё не принятое сервером — бледнее (.msg-optimistic)
          return pending == null ? column : Opacity(opacity: .6, child: column);
        }),
      ),
    ),
    );
    return !isMobile || actions == null || message.deleted || pending != null ? row : _SwipeReply(onReply: () => actions.reply(message), child: row);
  }
}

const _failRed = Color(0xFFE5484D);

class _FailNote extends StatelessWidget {
  const _FailNote({required this.label, required this.retry, required this.remove});

  final String label;
  final VoidCallback retry, remove;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget link(String label, VoidCallback onTap) => Hover(
          onTap: onTap,
          builder: (context, hovered) => Text(label,
              style: uiText(12, 600, t.accent, line: 17).copyWith(decoration: hovered ? TextDecoration.underline : TextDecoration.none),
              textScaler: TextScaler.noScaling),
        );
    final plain = uiText(12, 400, _failRed, line: 17);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 3, 4, 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$label · ', style: plain, textScaler: TextScaler.noScaling),
        link('Повторить', retry),
        Text(' · ', style: plain, textScaler: TextScaler.noScaling),
        link('Удалить', remove),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.account,
    required this.message,
    required this.mine,
    required this.first,
    required this.tail,
    required this.group,
    required this.claim,
    required this.onSelection,
    this.pending,
    this.actions,
    this.highlight = 0,
    this.mentions = const {},
    this.search,
    this.fresh = const {},
  });

  final Set<String> fresh;
  final Map<String, String> mentions;
  final ({List<String> terms, bool current})? search;
  final AccountSession account;
  final Message message;
  final bool mine, first, tail, group;
  final Pending? pending;
  final MessageActions? actions;
  final int highlight;
  final VoidCallback claim;
  final ValueChanged<String?> onSelection;

  // Углы как в Telegram: внутри серии срезаны, у последнего — «хвостик»
  BorderRadius get _radius {
    const big = Radius.circular(18), small = Radius.circular(5), none = Radius.zero;
    final top = first ? big : small;
    final bottom = tail ? none : small;
    return mine
        ? BorderRadius.only(topLeft: big, bottomLeft: big, topRight: top, bottomRight: bottom)
        : BorderRadius.only(topRight: big, bottomRight: big, topLeft: top, bottomLeft: bottom);
  }

  String get _metaTime => clock(message.sentAt);

  // У неотправленного — одна галочка «отправлено», как в клиенте
  Map<String, dynamic>? get _status => pending != null ? const {'delivered': 0, 'read': 0, 'total': 1} : (message.undelivered != null ? null : message.status);

  Widget _meta(BuildContext context, Color color, {bool onPhoto = false}) {
    final status = _status;
    final forwards = message.forwardCount;
    final markColor = mine || onPhoto ? color : Tokens.of(context).muted;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      // «Переслали N раз» — перед временем (.fwd-mark)
      if (forwards > 0) ...[
        Ic(AppIcon.forwardMark, size: 12, color: markColor),
        const SizedBox(width: 2),
        Text('$forwards', style: tabular(uiText(11, 600, markColor, line: 14)), textScaler: TextScaler.noScaling),
        const SizedBox(width: 7),
      ],
      if (message.edited) ...[Text('изм.', style: uiText(11.5, 400, color, line: 16.33), textScaler: TextScaler.noScaling), const SizedBox(width: 4)],
      Text(_metaTime, style: tabular(uiText(11.5, 400, color, line: 16.33)), textScaler: TextScaler.noScaling),
      const SizedBox(width: 4),
      if (mine && status != null) Ticks(status: status, color: onPhoto ? Colors.white : const Color(0xD9FFFFFF)),
    ]);
  }

  /// Место в конце последней строки, чтобы время не легло на буквы: у клиента оно постоянное
  /// (.irc-text::after — 50 у чужих, 60 у своих, «изм.» ещё 28, отметка пересылок ещё 27 и по 7 за цифру).
  double get _reserve =>
      (mine ? 60.0 : 50.0) +
      (message.edited ? 28 : 0) +
      (message.forwardCount > 0 ? 27 + 7 * ('${message.forwardCount}'.length - 1) : 0);

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final color = mine ? Colors.white : t.text;
    final metaColor = mine ? const Color(0xEBFFFFFF) : t.text2;
    final size = appearance.textFactor;
    final style = uiText(14.5 * size, 400, color, line: 20.59 * size);
    final deleted = message.deleted;
    final forward = message.forward;
    final emojiOnly = !deleted && message.attachment == null && message.replyTo == null && forward == null && isEmojiOnly(message.text);
    final reactions = message.reactions;
    // Новая реакция выпрыгивает, смена числа подбрасывает — как у счётчиков непрочитанного
    Widget chips({bool card = false, bool overlay = false}) => Wrap(spacing: 4, runSpacing: 4, children: [
          for (final r in reactions)
            PopBadge(
              key: ValueKey(r.emoji),
              label: '${r.count}',
              appear: fresh.contains(r.emoji),
              builder: (_) => _ReactionChip(
                reaction: r,
                mine: r.users.contains(account.userId),
                ownBubble: mine,
                card: card,
                overlay: overlay,
                onTap: actions == null
                    ? null
                    : () => actions!.react(message.id, r.emoji),
                claim: claim,
                who: actions == null ? null : (account: account, messageId: message.id),
              ),
            ),
        ]);

    if (emojiOnly) {
      final big = Hover(
        cursor: MouseCursor.defer,
        builder: (context, hovered) => Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(12, 7, 12 + _reserve, 6.04),
            child: ExactLines(
              line: 64.4,
              child: Text.rich(TextSpan(children: emojiSpans(message.text.trim(), uiText(56, 400, color, line: 64.4))), textScaler: TextScaler.noScaling),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 4.3,
            child: Opacity(
              opacity: hovered || isMobile ? 1 : 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                decoration: BoxDecoration(color: mine ? t.accentFill : t.chip, borderRadius: BorderRadius.circular(8)),
                child: _meta(context, mine ? metaColor : t.text2),
              ),
            ),
          ),
        ]),
      );
      final highlighted = _Highlight(serial: highlight, radius: BorderRadius.circular(18), child: big);
      if (reactions.isEmpty) return highlighted;
      return Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        highlighted,
        Padding(padding: const EdgeInsets.only(top: 4), child: chips(card: true)),
      ]);
    }

    final showName = group && !mine && first && !deleted;
    final bot = flag(message.json['sender_is_bot']);
    final blocks = deleted ? const <Block>[] : (bot ? parseBot(cleanText(message.text)) : parseMessage(cleanText(message.text)));
    // Пересланное вложение показывается так же, как своё
    final att = deleted ? null : Att.of(message.attachment ?? forward?['attachment']);
    // Файл секретного чата, имя которого ещё не расшифровано
    final sealed = att != null && att.encrypted && att.name.isEmpty && !att.expired;
    final shown = sealed ? null : att;
    // Текст секретного чата без ключа: серые полоски, длина — по шифротексту
    final locked = deleted ? null : message.json['sc_locked'] as int?;
    final voice = shown != null && shown.isVoice ? shown : null;
    final gif = shown?.gif;
    final missing = shown == null || gif != null ? null : missingNote(shown);
    final items = shown == null || voice != null || gif != null || missing != null ? const <Att>[] : shown.all;
    final media = items.where((a) => a.isMedia).toList();
    final files = items.where((a) => !a.isMedia && (a.url.isNotEmpty || a.unavailable != null)).toList();
    // Пузырь, в котором нет ничего, кроме кадра: тот занимает его целиком, время ложится поверх
    // Картинка секретного чата кадром во весь пузырь не становится: время под ней (scRenderMessage)
    final bare = !deleted && locked == null && message.text.isEmpty && message.replyTo == null && forward == null &&
        (gif != null || (media.isNotEmpty && files.isEmpty && !media.first.encrypted));
    final preview = message.linkPreview;
    // Код и карточка ссылки идут краями пузыря: такой пузырь собирается из полос (.bubble-comp)
    final compound = !deleted && (preview != null || blocks.any((b) => b.code != null));
    final endsCode = compound && blocks.isNotEmpty && blocks.last.code != null;

    Widget name() {
      final label = ExactLines(
        line: 15.6,
        child: Line(message.senderName, uiText(13, 600, nameColor(avatarColorName(message.senderId ?? 0, message.senderTag), t), line: 15.6)),
      );
      return Listener(
        onPointerDown: (_) => claim(),
        child: MouseRegion(
          cursor: actions == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(onTap: actions == null ? null : () => actions!.mention(message.senderName), child: label),
        ),
      );
    }

    final quoted = <Widget>[
      if (message.replyTo != null && !deleted)
        _Reply(
          message: message,
          mine: mine,
          myId: account.userId,
          claim: claim,
          onTap: actions == null ? null : () => actions!.jump(message.replyTo!),
        ),
      if (forward != null) _Forward(data: forward, mine: mine, attached: att != null && !sealed, onLink: actions?.link),
    ];
    final file = !sealed
        ? null
        // Карточка заезжает в поля пузыря: по 5 с боков и по 1 сверху и снизу
        : SizedBox(
            width: 290,
            height: 32,
            child: OverflowBox(
              maxWidth: 300,
              maxHeight: 34,
              child: Container(
                width: 300,
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                    color: mine ? const Color(0x29FFFFFF) : Color.lerp(t.bubbleBg, t.text, .06), borderRadius: BorderRadius.circular(12)),
                child: Line('Вложение', uiText(14, 600, mine ? Colors.white : t.text, line: 18)),
              ),
            ),
          );
    Widget cards() => SizedBox(
          width: 300,
          // Между карточками зазор 4: впритык они сливались в одну
          height: 62.0 * files.length - 4,
          child: Stack(clipBehavior: Clip.none, children: [
            for (final (i, a) in files.indexed)
              Positioned(
                left: 0,
                top: 62.0 * i,
                child: a.unavailable != null
                    ? Line('Вложение не удалось получить', style.copyWith(color: color.withValues(alpha: .55), fontStyle: FontStyle.italic))
                    : FileCard(account: account, att: a, mine: mine, claim: claim),
              ),
          ]),
        );
    Widget frames(double width, BorderRadius radius, {double hidden = 0}) => ClipRRect(
          borderRadius: radius,
          child: gif != null
              ? GifBlock(gif: gif, width: width, height: width * gifSize(gif).height / gifSize(gif).width, via: account.gifVia, hidden: hidden)
              : MediaBlock(account: account, items: media, width: width, claim: claim, onOpen: (a) => actions?.open(message, a)),
        );
    Widget text(Block block, bool last) => _RichText(
          runs: block.runs,
          style: style,
          mine: mine,
          // С реакциями время уходит в их строку: ни запаса в тексте, ни отступа под ним
          reserve: reactions.isEmpty && last ? _reserve : 0,
          onSelection: onSelection,
          mentions: mentions,
          search: search,
          onLink: actions?.link,
        );
    // Цитата бота — с полосой слева
    Widget rich(Block block, bool last) => !block.quote
        ? text(block, last)
        : Container(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            decoration: BoxDecoration(
              color: mine ? const Color(0x2E000000) : t.accentSoft,
              borderRadius: BorderRadius.circular(6),
              border: Border(left: BorderSide(color: mine ? const Color(0xD9FFFFFF) : t.accent, width: 3)),
            ),
            child: text(block, last),
          );
    // Кнопки в служебном сообщении: решение принято — вместо них одна надпись (msgActionsHtml)
    final buttons = deleted || message.json['actions'] is! List ? const <Map<String, dynamic>>[] : (message.json['actions'] as List).cast<Map<String, dynamic>>();
    Widget? decisions() {
      if (buttons.isEmpty) return null;
      final done = buttons.where((a) => const ['done', 'blocked', 'confirmed'].contains(a['state'])).firstOrNull;
      Widget pill(String label, Color background, Color color, VoidCallback? onTap) => Listener(
            onPointerDown: (_) => claim(),
            child: Hover(
              onTap: onTap,
              builder: (context, hovered) => Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
                child: Center(widthFactor: 1, child: Text(label, style: uiText(12.5, 600, color, line: 16), textScaler: TextScaler.noScaling)),
              ),
            ),
          );
      return Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          if (done != null)
            pill(done['state'] == 'confirmed' ? 'Подтверждено' : 'Заблокировано', t.hover, t.muted, null)
          else
            for (final a in buttons)
              pill(
                '${a['label'] ?? 'Действие'}',
                a['id'] == 'confirm_device' ? t.accentSoft : t.danger.withValues(alpha: .12),
                a['id'] == 'confirm_device' ? t.accentInk : t.danger,
                actions == null || !const ['confirm_device', 'block_device'].contains(a['id'])
                    ? null
                    : () => actions!.device((a['device'] as num?)?.toInt() ?? 0, a['id'] == 'block_device'),
              ),
        ]),
      );
    }


    final Widget body;
    if (compound) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (showName) Padding(padding: const EdgeInsets.fromLTRB(12, 7, 12, 5), child: name()),
        if (quoted.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: quoted),
          ),
        if (preview != null)
          _LinkCard(
            account: account,
            data: preview,
            mine: mine,
            // Без имени и цитаты карточка — верх пузыря и повторяет его углы
            top: !showName && quoted.isEmpty,
            tail: tail,
            radius: _radius,
            claim: claim,
            onTap: actions == null ? null : () => actions!.link(preview['url'] as String? ?? ''),
          ),
        if (file != null) Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 4), child: file),
        if (media.isNotEmpty || gif != null) frames(300, BorderRadius.zero),
        if (files.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4), child: cards()),
        for (final (i, block) in blocks.indexed)
          if (block.code != null)
            _CodeBlock(code: block.code!, footer: i == blocks.length - 1, claim: claim)
          else
            Padding(padding: const EdgeInsets.fromLTRB(12, 7, 12, 9.54), child: rich(block, i == blocks.length - 1)),
        if (reactions.isNotEmpty) Padding(padding: EdgeInsets.fromLTRB(12, 7, 12 + _reserve, 6), child: chips()),
      ]);
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (showName) Padding(padding: const EdgeInsets.only(bottom: 2), child: name()),
        ...quoted,
        ?file,
        if (voice != null)
          VoiceMessage(account: account, att: voice, mine: mine, messageId: message.id, meta: _meta(context, metaColor), claim: claim),
        if (missing != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2.54),
            child: Opacity(
              opacity: .55,
              child: ExactLines(
                line: 20.59,
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: missing),
                    if (reactions.isEmpty && blocks.isEmpty) WidgetSpan(child: SizedBox(width: _reserve, height: 1)),
                  ]),
                  style: style.copyWith(fontStyle: FontStyle.italic),
                  textScaler: TextScaler.noScaling,
                ),
              ),
            ),
          ),
        if (deleted)
          Padding(
            padding: const EdgeInsets.only(bottom: 2.54),
            // .irc-deleted вложен дважды: прозрачность .55 умножается сама на себя
            child: Opacity(
              opacity: .3025,
              child: ExactLines(
                line: 20.59,
                child: Text('Сообщение удалено', style: style.copyWith(fontStyle: FontStyle.italic), textScaler: TextScaler.noScaling),
              ),
            ),
          ),
        if (locked != null) _Skeleton(length: locked, spacer: reactions.isEmpty),
        for (final (i, block) in blocks.indexed)
          Padding(
            padding: EdgeInsets.only(bottom: reactions.isNotEmpty && i == blocks.length - 1 ? 0 : 2.54),
            child: rich(block, i == blocks.length - 1),
          ),
        ?decisions(),
        if (reactions.isNotEmpty) Padding(padding: EdgeInsets.fromLTRB(0, 1, _reserve, 3), child: chips()),
      ]);
    }

    final attached = !compound && !bare && voice == null && (media.isNotEmpty || files.isNotEmpty || gif != null);
    Widget? sized;
    if (attached) {
      // Пузырь с кадром или файлами: они идут краями пузыря, остальное — с обычными отступами
      final framed = media.isNotEmpty || gif != null;
      final width = !framed
          ? null
          : files.isNotEmpty
              ? 314.0
              : gif != null
                  ? max(180.0, gifSize(gif).width)
                  : mediaWidth(media, bare: false);
      final head = showName || quoted.isNotEmpty;
      const side = EdgeInsets.symmetric(horizontal: 12);
      final column = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (showName) Padding(padding: const EdgeInsets.fromLTRB(12, 7, 12, 0), child: name()),
        if (quoted.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(12, showName ? 2 : 7, 12, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: quoted),
          ),
        if (framed) ...[
          if (showName && quoted.isEmpty) const SizedBox(height: 6),
          if (forward != null) const SizedBox(height: 3),
          frames(width!, head ? BorderRadius.zero : BorderRadius.only(topLeft: _radius.topLeft, topRight: _radius.topRight)),
          if (files.isNotEmpty) const SizedBox(height: 5) else if (blocks.isNotEmpty) const SizedBox(height: 6),
        ] else
          SizedBox(height: !head ? 6 : (quoted.isEmpty ? 1 : 0)),
        if (files.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 7), child: cards()),
        for (final (i, block) in blocks.indexed)
          Padding(
            padding: side.copyWith(bottom: reactions.isNotEmpty && i == blocks.length - 1 ? 0 : (i == blocks.length - 1 ? 6.04 : 2.54)),
            child: rich(block, i == blocks.length - 1),
          ),
        if (reactions.isNotEmpty) Padding(padding: EdgeInsets.fromLTRB(12, blocks.isEmpty ? 6 : 1, 12 + _reserve, 6), child: chips()),
        if (reactions.isEmpty && blocks.isEmpty) SizedBox(height: framed && files.isEmpty ? 32 : 26),
      ]);
      sized = width == null ? IntrinsicWidth(child: column) : SizedBox(width: width, child: column);
    }

    if (bare) {
      final single = gif != null || media.length == 1;
      final inner = gif != null ? gifSize(gif).width : mediaWidth(media, bare: true);
      // Кадр с хвостиком шире на 8 точек самого хвостика
      final width = inner + (tail && single ? 8 : 0);
      final radius = tail
          ? BorderRadius.zero
          : showName
              ? BorderRadius.only(bottomLeft: _radius.bottomLeft, bottomRight: _radius.bottomRight)
              : _radius;
      Widget box = Container(
        width: width,
        decoration: BoxDecoration(
            color: mine ? t.accentFill : t.bubbleBg, borderRadius: tail ? null : _radius, boxShadow: mine || tail ? null : t.bubbleShadow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          // С хвостиком пузырь сдвинут на его 8 точек влево: без них имя прижималось бы к краю
          if (showName) Padding(padding: EdgeInsets.fromLTRB(tail ? 20 : 12, 7, 12, 5), child: Align(alignment: Alignment.centerLeft, child: name())),
          frames(width, radius, hidden: tail && !mine ? 8 : 0),
        ]),
      );
      if (tail) box = ClipPath(clipper: _PhotoTail(mine: mine, radius: _radius), child: box);
      final picture = _Highlight(
        serial: highlight,
        radius: _radius,
        child: Stack(children: [
          box,
          Positioned(
            right: mine && tail ? 17 : 9,
            bottom: 9,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: const Color(0x80000000), borderRadius: BorderRadius.circular(9)),
              child: _meta(context, Colors.white, onPhoto: true),
            ),
          ),
          if (reactions.isNotEmpty) Positioned(left: !mine && tail ? 16 : 8, right: 90, bottom: 8, child: chips(overlay: true)),
        ]),
      );
      return tail ? Transform.translate(offset: Offset(mine ? 8 : -8, 0), child: picture) : picture;
    }

    // Пузырь оканчивается кодом: низ и хвостик его цвета
    final codeEnd = endsCode && reactions.isEmpty;
    final fill = mine ? t.accentFill : t.bubbleBg;
    return _Highlight(
      serial: highlight,
      radius: _radius,
      child: CustomPaint(
      painter: tail ? _Tail(mine: mine, color: codeEnd ? _codeBg : fill) : null,
      child: Container(
        decoration: _bubbleFill(fill, codeEnd: codeEnd, radius: _radius, shadow: mine ? null : t.bubbleShadow),
        foregroundDecoration: pending?.state == SendState.failed || (mine && message.undelivered != null)
            ? BoxDecoration(borderRadius: _radius, border: Border.all(color: _failRed, width: 1.5, strokeAlign: -1 / 3))
            : null,
        clipBehavior: compound ? Clip.antiAlias : Clip.none,
        child: Stack(children: [
          if (sized != null)
            sized
          else if (compound)
            // Карточка ссылки задаёт ширину пузыря, код — не уже 260
            preview != null
                ? SizedBox(width: 300, child: body)
                : ConstrainedBox(constraints: const BoxConstraints(minWidth: 260), child: IntrinsicWidth(child: body))
          else
            Padding(
              // Без своего текста (только пересланное или вложение) время получает отдельное место снизу
              padding: EdgeInsets.fromLTRB(12, 7, 12, !deleted && blocks.isEmpty && missing == null && locked == null ? 26 : 3.5),
              child: IntrinsicWidth(child: body),
            ),
          // Рядом с реакциями время стоит выше — на середине их строки
          // У голосового время стоит в строке под волной
          if (!deleted && voice == null)
            Positioned(
              right: 12,
              bottom: endsCode ? 4 : (reactions.isEmpty || compound ? 4.3 : 10),
              child: _meta(context, endsCode && reactions.isEmpty ? const Color(0xFF8B9AAA) : metaColor),
            ),
        ]),
      ),
      ),
    );
  }
}

/// Реакция под текстом: эмодзи и сколько человек.
/// Заглушка вместо текста секретного чата (scSkelHtml): одна или две переливающиеся полоски.
class _Skeleton extends StatefulWidget {
  const _Skeleton({required this.length, required this.spacer});

  final int length;
  /// Под полосками остаётся строка для времени.
  final bool spacer;

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton> with SingleTickerProviderStateMixin {
  late final _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  Widget _bar(Tokens t, double width) => AnimatedBuilder(
        animation: _shimmer,
        builder: (context, _) {
          // background-size 200%: полоса светлее бежит справа налево
          final x = 2 - 4 * _shimmer.value;
          return Container(
            width: width,
            height: 12,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              gradient: LinearGradient(
                  begin: Alignment(x - 2, 0), end: Alignment(x + 2, 0), tileMode: TileMode.repeated, colors: [t.hover, t.line, t.hover], stops: const [.25, .5, .75]),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final n = widget.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2.54),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 2),
        _bar(t, (n * .5).round().clamp(90, 220).toDouble()),
        const SizedBox(height: 6),
        if (n > 120) ...[_bar(t, (n * .3).round().clamp(50, 140).toDouble()), const SizedBox(height: 6)],
        if (widget.spacer) const SizedBox(height: 20.59),
      ]),
    );
  }
}

class _ReactionChip extends StatefulWidget {
  const _ReactionChip(
      {required this.reaction, required this.mine, required this.ownBubble, required this.card, required this.onTap, required this.claim, this.who, this.overlay = false});

  /// Поверх кадра — на тёмной подложке.
  final bool overlay;

  /// Откуда взять имена для подсказки.
  final ({AccountSession account, int messageId})? who;

  final Reaction reaction;
  final bool mine, ownBubble, card;
  final VoidCallback? onTap;
  final VoidCallback claim;

  @override
  State<_ReactionChip> createState() => _ReactionChipState();
}

/// Наведение на реакцию дольше 0,7 с — подсказка, кто её поставил.
class _ReactionChipState extends State<_ReactionChip> {
  final _link = LayerLink();
  final _tip = OverlayPortalController();
  Timer? _timer;
  List<Map<String, dynamic>> _people = const [];
  var _right = false;

  void _enter() {
    final who = widget.who;
    if (who == null) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), () async {
      final all = await who.account.reactionUsers(who.messageId);
      final people = (all?[widget.reaction.emoji] as List?)?.cast<Map<String, dynamic>>();
      // Пока ждали имена, указатель могли увести
      if (!mounted || _timer == null || people == null || people.isEmpty) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null) return;
      setState(() {
        _people = people;
        // У чипа в правой половине окна подсказка уходит влево от его правого края
        _right = box.localToGlobal(Offset(box.size.width / 2, 0)).dx > MediaQuery.sizeOf(context).width / 2;
        _tip.show();
      });
    });
  }

  void _exit() {
    _timer?.cancel();
    _timer = null;
    if (_tip.isShowing) setState(_tip.hide);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _tooltip(BuildContext context) {
    final t = Tokens.of(context);
    final account = widget.who!.account;
    const max = 15;
    final shown = _people.take(max).toList();
    return Positioned(
      width: 190,
      child: CompositedTransformFollower(
        link: _link,
        targetAnchor: _right ? Alignment.topRight : Alignment.topLeft,
        followerAnchor: _right ? Alignment.bottomRight : Alignment.bottomLeft,
        offset: const Offset(0, -8),
        child: IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(10), boxShadow: t.popShadow),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                for (final p in shown)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(children: [
                      Avatar(
                        size: 24,
                        fontSize: 10,
                        letters: initials('${p['display_name']}'),
                        color: avatarColorName((p['user_id'] as num?)?.toInt() ?? 0, null),
                        url: account.avatarUrl('users', (p['user_id'] as num?)?.toInt() ?? 0),
                      ),
                      const SizedBox(width: 9),
                      Expanded(child: Line('${p['display_name']}', uiText(13, 400, t.text, line: 18.2))),
                    ]),
                  ),
                if (_people.length > max)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text('и ещё ${_people.length - max}', style: uiText(13, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final reaction = widget.reaction, mine = widget.mine, ownBubble = widget.ownBubble, card = widget.card;
    final onTap = widget.onTap, claim = widget.claim;
    final (Color background, Color color) = widget.overlay
        ? (mine ? (Colors.white, t.accentFill) : (const Color(0x80000000), Colors.white))
        : card
        ? (mine ? (t.accentFill, Colors.white) : (t.bubbleBg, t.text))
        : ownBubble
            ? (mine ? (Colors.white, t.accentFill) : (const Color(0x2E000000), Colors.white))
            : mine
                ? (t.accentFill, Colors.white)
                : (Color.lerp(t.bubbleBg, t.text.withValues(alpha: 1), .08)!, t.text);
    return OverlayPortal(
      controller: _tip,
      overlayChildBuilder: _tooltip,
      child: CompositedTransformTarget(
        link: _link,
        child: MouseRegion(
          onEnter: (_) => _enter(),
          onExit: (_) => _exit(),
          child: Listener(
      onPointerDown: (_) {
        _exit();
        claim();
      },
      child: Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: hovered && !mine ? Color.alphaBlend(color.withValues(alpha: .08), background) : background,
            borderRadius: BorderRadius.circular(10),
            boxShadow: card && !mine ? t.bubbleShadow : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 16,
              child: Text.rich(TextSpan(children: emojiSpans(reaction.emoji, uiText(14, 400, color, line: 14))),
                  textScaler: TextScaler.noScaling, maxLines: 1, softWrap: false, overflow: TextOverflow.visible),
            ),
            const SizedBox(width: 3),
            Text('${reaction.count}', style: uiText(12.5, 700, color, line: 12.5), textScaler: TextScaler.noScaling),
          ]),
        ),
      ),
    ),
        ),
      ),
    );
  }
}

/// Шапка пересланного: «Переслано от …» и исходный текст.
class _Forward extends StatelessWidget {
  const _Forward({required this.data, required this.mine, this.attached = false, this.onLink});

  /// Само вложение нарисовано следом — названием его подменять не нужно.
  final bool attached;

  final Map<String, dynamic> data;
  final bool mine;
  final ValueChanged<String>? onLink;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final attachment = data['attachment'] as Map?;
    var text = data['text'] as String? ?? '';
    if (text.isEmpty && attachment != null && !attached) text = '📎 ${attachment['name'] ?? 'Файл'}';
    final color = mine ? Colors.white : t.accentInk;
    final name = uiText(13, 600, color, line: 18.46);
    final body = uiText(14.5, 400, mine ? const Color(0xEBFFFFFF) : t.text2, line: 20.59);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ExactLines(
          line: 18.46,
          child: Text.rich(
            TextSpan(style: name, children: [
              const TextSpan(text: 'Переслано от '),
              TextSpan(text: '${data['name'] ?? ''}', style: uiText(13, 700, color, line: 18.46)),
            ]),
            textScaler: TextScaler.noScaling,
          ),
        ),
        // Пересланное от бота сохраняет его оформление
        if (text.isNotEmpty && flag(data['is_bot']))
          _RichText(runs: botRuns(text), style: body, mine: mine, reserve: 0, onSelection: (_) {}, mentions: const {}, onLink: onLink)
        else if (text.isNotEmpty)
          ExactLines(
            line: 20.59,
            child: Text.rich(TextSpan(children: emojiSpans(plainText(text), body)), textScaler: TextScaler.noScaling),
          ),
      ]),
    );
  }
}

/// Подсветка сообщения, к которому перешли (@keyframes msgHighlight).
class _Highlight extends StatefulWidget {
  const _Highlight({required this.serial, required this.radius, required this.child});

  final int serial;
  final BorderRadius radius;
  final Widget child;

  @override
  State<_Highlight> createState() => _HighlightState();
}

class _HighlightState extends State<_Highlight> with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900), value: 1);

  @override
  void initState() {
    super.initState();
    if (widget.serial > 0) _animation.forward(from: 0);
  }

  @override
  void didUpdateWidget(_Highlight old) {
    super.didUpdateWidget(old);
    if (widget.serial > 0 && widget.serial != old.serial) _animation.forward(from: 0);
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _Glow(_animation, Tokens.of(context).accent, widget.radius), child: widget.child);
}

class _Glow extends CustomPainter {
  _Glow(this.time, this.color, this.radius) : super(repaint: time);

  final Animation<double> time;
  final Color color;
  final BorderRadius radius;

  // Ключевые кадры: доля времени, ширина и непрозрачность обводки, ширина и непрозрачность расходящегося кольца
  static const _frames = [
    (0.0, 0.0, 0.0, 0.0, .38),
    (.12, 2.0, 1.0, 0.0, .38),
    (.5, 2.0, 1.0, 12.0, 0.0),
    (.78, 2.0, .9, 12.0, 0.0),
    (1.0, 2.0, 0.0, 12.0, 0.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final v = time.value;
    if (v >= 1) return;
    var i = 1;
    while (v > _frames[i].$1) {
      i++;
    }
    final a = _frames[i - 1], b = _frames[i];
    final k = const Cubic(.3, .6, .3, 1).transform((v - a.$1) / (b.$1 - a.$1));
    double mix(double x, double y) => x + (y - x) * k;
    final box = radius.toRRect(Offset.zero & size);
    void ring(double width, double alpha) {
      if (width > 0 && alpha > 0) canvas.drawDRRect(box.inflate(width), box, Paint()..color = color.withValues(alpha: alpha));
    }

    ring(mix(a.$4, b.$4), mix(a.$5, b.$5));
    ring(mix(a.$2, b.$2), mix(a.$3, b.$3));
  }

  @override
  bool shouldRepaint(_Glow old) => old.color != color || old.radius != radius;
}

/// «Хвостик» у последнего пузыря серии: тот же контур, что маска в стилях клиента.
class _Tail extends CustomPainter {
  _Tail({required this.mine, required this.color});

  final bool mine;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(9, 0)
      ..lineTo(9, 13)
      ..lineTo(1, 13)
      ..cubicTo(5, 12.5, 9, 9, 9, 0)
      ..close();
    canvas.save();
    if (mine) {
      canvas.translate(size.width + 8, size.height - 13);
      canvas.scale(-1, 1);
    } else {
      canvas.translate(-8, size.height - 13);
    }
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Tail old) => old.mine != mine || old.color != color;
}

class _Reply extends StatelessWidget {
  const _Reply({required this.message, required this.mine, required this.myId, required this.claim, this.onTap});

  final Message message;
  final bool mine;
  final int myId;
  final VoidCallback claim;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final json = message.json;
    final gone = flag(json['reply_deleted']);
    final authorId = (json['reply_sender_id'] as num?)?.toInt();
    final tag = json['reply_sender_tag'] as String?;
    final color = authorId == myId
        ? t.accent
        : (tag == null || tag.isEmpty ? t.accent : nameColor(avatarColorName(authorId ?? 0, tag), t));
    final attachment = json['reply_attachment'] as Map?;
    var text = gone ? 'Сообщение удалено' : (json['reply_quote'] as String? ?? json['reply_text'] as String? ?? '');
    if (text.isEmpty && attachment != null) text = '📎 ${attachment['name'] ?? 'Файл'}';
    final style = uiText(13, 400, mine ? const Color(0xEBFFFFFF) : t.text2, line: 18.46);
    // Ответ боту показывает его оформление; выделенная цитата — простой текст
    final bot = !gone && json['reply_quote'] == null && flag(json['reply_sender_is_bot']);
    final spans = bot
        ? [
            for (final run in botRuns(text))
              ...emojiSpans(
                  run.text,
                  style.copyWith(
                    fontWeight: run.bold ? FontWeight.w700 : null,
                    fontVariations: run.bold ? const [FontVariation('wght', 700)] : null,
                    fontStyle: run.italic ? FontStyle.italic : null,
                    decoration: run.underline || run.link != null ? TextDecoration.underline : null,
                  ))
          ]
        : emojiSpans(plainText(text).replaceAll(RegExp(r'\s*\n\s*'), ' '), style);
    final bar = mine ? Colors.white : color;
    final box = Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: mine ? const Color(0x2E000000) : color.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        Positioned(left: 0, top: 0, bottom: 0, child: Container(width: 3, color: bar)),
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 5, 10, 5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            ExactLines(
              line: 17.75,
              child: Line(json['reply_sender_name'] as String? ?? '', uiText(12.5, 600, mine ? const Color(0xF2FFFFFF) : color, line: 17.75)),
            ),
            ExactLines(
              line: 18.46,
              child: Text.rich(
                TextSpan(children: spans),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
              ),
            ),
          ]),
        ),
      ]),
    );
    return Listener(
      onPointerDown: (_) => claim(),
      child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: onTap, child: box)),
    );
  }
}

const _codeBg = Color(0xFF0B0E13);

/// Фон пузыря. Под кодом в конце он того же цвета, что и код: иначе на сглаженном нижнем крае из-под блока
/// проступает полоска цвета пузыря. Заливка одна, цвет меняется внутри последнего блока, где его не видно.
BoxDecoration _bubbleFill(Color color, {required bool codeEnd, required BorderRadius radius, List<BoxShadow>? shadow}) => BoxDecoration(
      color: codeEnd ? null : color,
      gradient: codeEnd
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color, color, _codeBg, _codeBg],
              stops: const [0, .5, .5, 1],
              transform: const _FromBottom(20),
            )
          : null,
      borderRadius: radius,
      boxShadow: shadow,
    );

/// Сдвигает середину вертикальной заливки на [height] точек выше нижнего края.
class _FromBottom extends GradientTransform {
  const _FromBottom(this.height);

  final double height;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(0, bounds.height / 2 - height, 0);
}

/// Блок кода: шапка с «Копировать» и сам код (.cblk). Цвета одни в обеих темах.
class _CodeBlock extends StatefulWidget {
  const _CodeBlock({required this.code, required this.footer, required this.claim});

  final String code;
  /// Замыкает пузырь: внизу полоса под время.
  final bool footer;
  final VoidCallback claim;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  var _done = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.code)));
    setState(() => _done = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _done = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    const muted = Color(0xFF8B9AAA), ink = Color(0xFFD6E2EE);
    final label = _done ? const Color(0xFF4ADE80) : muted;
    return ColoredBox(
      color: _codeBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Container(
          height: 22,
          color: const Color(0xFF151A21),
          padding: const EdgeInsets.only(left: 12, right: 10),
          child: Row(children: [
            Text('Код', style: uiText(11, 400, muted, line: 14), textScaler: TextScaler.noScaling),
            const SizedBox(width: 12),
            const Spacer(),
            Listener(
              onPointerDown: (_) => widget.claim(),
              child: Hover(
                onTap: _copy,
                builder: (context, hovered) {
                  final color = hovered && !_done ? Colors.white : label;
                  return Opacity(
                    opacity: hovered || _done ? 1 : .8,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Ic(AppIcon.copy, size: 14, color: color),
                      const SizedBox(width: 5),
                      Text(_done ? 'Скопировано' : 'Копировать', style: uiText(11, 400, color, line: 14), textScaler: TextScaler.noScaling),
                    ]),
                  );
                },
              ),
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: ExactLines(line: 18.75, child: Text(widget.code, style: monoText(12.5, ink, line: 18.75), softWrap: false, textScaler: TextScaler.noScaling)),
        ),
        if (widget.footer) const SizedBox(height: 22),
      ]),
    );
  }
}

/// Карточка ссылки: картинка, заголовок и сайт (.lcard).
class _LinkCard extends StatelessWidget {
  const _LinkCard(
      {required this.account, required this.data, required this.mine, required this.top, required this.tail, required this.radius, required this.claim, this.onTap});

  final AccountSession account;
  final Map<String, dynamic> data;
  final bool mine, top, tail;
  final BorderRadius radius;
  final VoidCallback claim;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    var host = data['site'] as String? ?? '';
    if (host.isEmpty) host = (Uri.tryParse(data['url'] as String? ?? '')?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');
    final title = data['title'] as String? ?? '';
    final path = data['image'] as String?;
    final image = path == null ? null : account.fileUrl(path);
    const corner = Radius.circular(12);
    return Listener(
      onPointerDown: (_) => claim(),
      child: Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          // Картинку скругления карточки обрезают только у верха последнего в серии пузыря (overflow: hidden
          // там же); в остальных случаях она прямоугольная, а скруглён один фон
          clipBehavior: top && tail ? Clip.antiAlias : Clip.none,
          decoration: BoxDecoration(
            color: mine ? const Color(0x29FFFFFF) : Color.alphaBlend(t.text.withValues(alpha: .05), t.bubbleBg),
            borderRadius: top ? BorderRadius.only(topLeft: radius.topLeft, topRight: radius.topRight, bottomLeft: corner, bottomRight: corner) : const BorderRadius.all(corner),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (image != null)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(
                  color: t.hover,
                  child: Image(frameBuilder: fadeLoaded, image: CachedImage(image.toString(), MediaKind.other, MediaTier.small),
                      fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (title.isNotEmpty)
                  ExactLines(
                    line: 16.9,
                    child: Text.rich(
                      TextSpan(children: emojiSpans(title, uiText(13, 600, mine ? Colors.white : (hovered ? t.accent : t.text), line: 16.9))),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Line(host, uiText(11.5, 400, mine ? const Color(0xBFFFFFFF) : t.muted, line: 15)),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Текст с разметкой; в конце последней строки держится место под время.
class _RichText extends StatefulWidget {
  const _RichText(
      {required this.runs,
      required this.style,
      required this.mine,
      required this.reserve,
      required this.onSelection,
      required this.mentions,
      this.search,
      this.onLink,
      this.chipRadius = 6});

  final Map<String, String> mentions;
  final ({List<String> terms, bool current})? search;
  final ValueChanged<String>? onLink;
  final ValueChanged<String?> onSelection;
  final List<Run> runs;
  final TextStyle style;
  final bool mine;
  final double reserve;
  final double chipRadius;

  @override
  State<_RichText> createState() => _RichTextState();
}

class _RichTextState extends State<_RichText> {
  // Правый клик вызывает меню. Система при этом выделяет слово под указателем, и оно оставалось после закрытия меню
  final _area = GlobalKey<SelectionAreaState>();
  var _menuClick = false;
  String? _marked;

  void _pointer(PointerDownEvent e) => _menuClick = e.buttons == kSecondaryMouseButton ||
      (e.buttons == kPrimaryMouseButton && defaultTargetPlatform == TargetPlatform.macOS && HardwareKeyboard.instance.isControlPressed);

  void _select(String? text) {
    // То, что человек выделил сам, правый клик по нему не трогает: для «Цитировать» оно уже передано в меню
    if (_menuClick && (text ?? '').isNotEmpty && text != _marked) {
      _menuClick = false;
      scheduleMicrotask(() {
        if (mounted) _area.currentState?.selectableRegion.clearSelection();
      });
      return;
    }
    _marked = text;
    widget.onSelection(text);
  }

  final _links = <TapGestureRecognizer>[];
  final _revealed = <int>{};
  /// Секреты, над которыми пыль как раз гаснет.
  final _opening = <int>{};

  @override
  void dispose() {
    for (final r in _links) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    for (final r in _links) {
      r.dispose();
    }
    _links.clear();
    final spans = <InlineSpan>[];
    for (final (i, run) in widget.runs.indexed) {
      var style = widget.style;
      if (run.bold) style = style.copyWith(fontWeight: FontWeight.w700, fontVariations: const [FontVariation('wght', 700)]);
      if (run.italic) style = style.copyWith(fontStyle: FontStyle.italic);
      if (run.underline) style = style.copyWith(decoration: TextDecoration.underline, decorationColor: style.color);
      if (run.code) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
                color: widget.mine ? const Color(0x33FFFFFF) : t.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(widget.chipRadius)),
            child: Text(run.text, style: monoText(12.76, widget.style.color!, line: 19), textScaler: TextScaler.noScaling),
          ),
        ));
      } else if (run.secret && !_revealed.contains(i)) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: SecretDust(
            key: ValueKey(i),
            text: run.text,
            style: style,
            open: _opening.contains(i),
            onTap: () => setState(() => _opening.add(i)),
            onRevealed: () => setState(() {
              _opening.remove(i);
              _revealed.add(i);
            }),
          ),
        ));
      } else if (run.secret) {
        // Открытый секрет нажатием закрывается обратно
        final recognizer = TapGestureRecognizer()..onTap = () => setState(() => _revealed.remove(i));
        _links.add(recognizer);
        spans.add(TextSpan(text: run.text, style: style, recognizer: recognizer, mouseCursor: SystemMouseCursors.click));
      } else if (run.link != null) {
        final recognizer = TapGestureRecognizer()..onTap = () => widget.onLink?.call(run.link!);
        _links.add(recognizer);
        final color = widget.mine ? Colors.white : t.accentInk;
        spans.add(TextSpan(
            text: run.text,
            recognizer: recognizer,
            mouseCursor: SystemMouseCursors.click,
            style: style.copyWith(color: color, decoration: TextDecoration.underline, decorationColor: color)));
      } else {
        // @упоминания участников — их цветом и жирным; в своём сообщении белым
        for (final part in splitMentions(run.text, widget.mentions.keys)) {
          final name = part.name;
          final own = name == null
              ? style
              : style.copyWith(
                  color: widget.mine ? Colors.white : avatarGradient(widget.mentions[name]!).$1,
                  fontWeight: FontWeight.w700,
                  fontVariations: const [FontVariation('wght', 700)]);
          // Найденное поиском — на подложке
          for (final piece in splitTerms(part.text, widget.search?.terms ?? const [])) {
            spans.addAll(emojiSpans(piece.text,
                piece.found ? own.copyWith(backgroundColor: t.accent.withValues(alpha: widget.search!.current ? .65 : .3)) : own));
          }
        }
      }
    }
    if (widget.reserve > 0) spans.add(WidgetSpan(child: SizedBox(width: widget.reserve, height: 1)));
    final body = ExactLines(
      line: widget.style.fontSize! * widget.style.height!,
      child: Text.rich(
        TextSpan(children: spans),
        strutStyle: StrutStyle.fromTextStyle(widget.style, forceStrutHeight: true),
        textScaler: TextScaler.noScaling,
      ),
    );
    // На телефоне долгое нажатие — это меню сообщения; выделение мышью ему мешало бы
    if (isMobile) return body;
    return Listener(
      onPointerDown: _pointer,
      child: SelectionArea(
        key: _area,
        onSelectionChanged: (content) => _select(content?.plainText),
        contextMenuBuilder: (context, state) => const SizedBox.shrink(),
        child: body,
      ),
    );
  }
}

/// Набранное так, как его увидят получатели (.fmt-prev-bubble): пузырь без имени, времени и хвостика.
class PreviewBubble extends StatelessWidget {
  const PreviewBubble({super.key, required this.account, required this.text, this.linkPreview, this.mentions = const {}});

  final AccountSession account;
  /// Разметка сообщения.
  final String text;
  final Map<String, dynamic>? linkPreview;
  final Map<String, String> mentions;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final blocks = parseMessage(text);
    final style = uiText(14.4998, 400, t.text, line: 20.59);
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (linkPreview != null)
        _LinkCard(account: account, data: linkPreview!, mine: false, top: false, tail: false, radius: BorderRadius.circular(16), claim: () {}),
      for (final (i, block) in blocks.indexed)
        if (block.code != null)
          _CodeBlock(code: block.code!, footer: i == blocks.length - 1, claim: () {})
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 11.54),
            child: _RichText(runs: block.runs, style: style, mine: false, reserve: 0, onSelection: (_) {}, mentions: mentions, chipRadius: 9),
          ),
    ]);
    // Ширина — по содержимому, но не уже 260; с карточкой ссылки — 300
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: linkPreview != null ? 300 : null,
        constraints: const BoxConstraints(minWidth: 260),
        clipBehavior: Clip.antiAlias,
        decoration: _bubbleFill(t.bubbleBg, codeEnd: blocks.lastOrNull?.code != null, radius: BorderRadius.circular(16)),
        child: linkPreview != null ? body : IntrinsicWidth(child: body),
      ),
    );
  }
}

/// Контур кадра с хвостиком: картинка обрезается по нему целиком (clip-path в flat-base.css).
class _PhotoTail extends CustomClipper<Path> {
  _PhotoTail({required this.mine, required this.radius});

  final bool mine;
  final BorderRadius radius;

  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    // Строится для своего сообщения (хвостик справа); чужое — зеркально
    final tl = (mine ? radius.topLeft : radius.topRight).x;
    final tr = (mine ? radius.topRight : radius.topLeft).x;
    final bl = (mine ? radius.bottomLeft : radius.bottomRight).x;
    Radius r(double v) => Radius.circular(v);
    final path = Path()
      ..moveTo(0, tl)
      ..arcToPoint(Offset(tl, 0), radius: r(tl))
      ..lineTo(w - tr - 8, 0)
      ..arcToPoint(Offset(w - 8, tr), radius: r(tr))
      ..lineTo(w - 7.55, h - 8.24)
      ..lineTo(w - 6.34, h - 4.68)
      ..lineTo(w - 4.54, h - 2.2)
      ..lineTo(w - 2.37, h - .68)
      ..lineTo(w, h)
      ..lineTo(bl, h)
      ..arcToPoint(Offset(0, h - bl), radius: r(bl))
      ..close();
    if (mine) return path;
    return path.transform(Float64List.fromList([-1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, w, 0, 0, 1]));
  }

  @override
  bool shouldReclip(_PhotoTail old) => old.mine != mine || old.radius != radius;
}

/// Телефон: смахнули сообщение влево — ответ на него.
class _SwipeReply extends StatefulWidget {
  const _SwipeReply({required this.onReply, required this.child});

  final VoidCallback onReply;
  final Widget child;

  @override
  State<_SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<_SwipeReply> with SingleTickerProviderStateMixin {
  static const _reach = 56.0;

  late final _offset = AnimationController.unbounded(vsync: this, value: 0);
  var _raw = 0.0;
  var _armed = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _drag(DragUpdateDetails details) {
    _raw = (_raw + details.delta.dx).clamp(-160.0, 0.0);
    // Дальше порога тянется туже
    final x = -_raw <= _reach ? _raw : -(_reach + (-_raw - _reach) * .25);
    _offset.value = x;
    final armed = -_raw >= _reach;
    if (armed != _armed) {
      _armed = armed;
      if (armed) bump();
    }
  }

  void _release() {
    if (_armed) widget.onReply();
    _armed = false;
    _raw = 0;
    _offset.animateTo(0, duration: const Duration(milliseconds: 260), curve: const Cubic(.32, .72, 0, 1));
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return GestureDetector(
      onHorizontalDragUpdate: _drag,
      onHorizontalDragEnd: (_) => _release(),
      onHorizontalDragCancel: _release,
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) {
          // Строение строки во время жеста не меняется: иначе сообщение перестраивалось бы заново и жест обрывался
          final x = _offset.value;
          final share = (-x / _reach).clamp(0.0, 1.0);
          return Stack(clipBehavior: Clip.none, fit: StackFit.passthrough, children: [
            Positioned(
              right: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: Opacity(
                  opacity: share,
                  child: Transform.scale(
                    scale: .5 + .5 * share,
                    child: Container(width: 34, height: 34, decoration: BoxDecoration(color: t.chip, shape: BoxShape.circle), child: Center(child: Ic(AppIcon.reply, size: 18, color: t.accentInk))),
                  ),
                ),
              ),
            ),
            KeyedSubtree(key: const ValueKey('message'), child: Transform.translate(offset: Offset(x, 0), child: child)),
          ]);
        },
      ),
    );
  }
}
