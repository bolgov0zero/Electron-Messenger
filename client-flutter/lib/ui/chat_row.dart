// Строка списка чатов (renderChatRow): высота 66, аватарка 48, имя 14.5/600, подпись 13.
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

class ChatRow extends StatelessWidget {
  const ChatRow({super.key, required this.account, required this.chat, required this.myId});

  final AccountSession account;
  final Chat chat;
  final int myId;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final message = chat.lastMessage;
    final unread = chat.unread;
    final mine = message != null && (message['deleted'] ?? 0) == 0 && (message['sender_id'] as num?)?.toInt() == myId;
    final status = mine ? message['status'] : null;
    final preview = uiText(13, 400, t.text2, line: 17);
    return Hover(
      onTap: () {},
      builder: (context, hovered) => Container(
        height: 66,
        margin: EdgeInsets.zero,
        child: Stack(children: [
          Positioned.fill(
            top: 1,
            bottom: 1,
            child: DecoratedBox(decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(16))),
          ),
          Positioned(left: 12, top: 9, child: ChatAvatar(account: account, chat: chat, myId: myId)),
          Positioned(
            left: 72,
            right: 12,
            top: 0,
            bottom: 0,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 19,
                child: Row(children: [
                  Expanded(child: Line(chat.title(myId), uiText(14.5, 600, t.text, line: 19))),
                  if (chat.pinned) ...[const SizedBox(width: 5), Ic(AppIcon.pin, size: 12, color: t.muted.withValues(alpha: t.muted.a * .7))],
                  if (status is Map) ...[const SizedBox(width: 5), _Ticks(status: status.cast<String, dynamic>())],
                  if (message != null) ...[
                    const SizedBox(width: 5),
                    Text(listTime(chat.lastSentAt), style: tabular(uiText(11.6, 600, unread > 0 ? t.accentInk : t.muted, line: 15)), textScaler: TextScaler.noScaling),
                  ],
                ]),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: unread > 0 ? 22 : 19,
                child: Row(children: [
                  Expanded(
                    child: chat.secret
                        ? const Align(alignment: Alignment.centerLeft, child: _SecretTag())
                        // Подпись в браузере стоит чуть ниже середины своей строки: на Mac на 2 точки, на Windows и Linux на 1
                        : Transform.translate(
                            offset: Offset(0, Platform.isMacOS ? 2 : 1),
                            child: Line(previewText(message), preview, prefix: mine ? 'Вы: ' : null, prefixStyle: preview),
                          ),
                  ),
                  if (unread > 0) ...[const SizedBox(width: 6), _Badge(count: unread)],
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
        height: 22,
        constraints: const BoxConstraints(minWidth: 22),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Tokens.of(context).accentFill, borderRadius: BorderRadius.circular(11)),
        child: Text('$count', style: uiText(12, 600, Colors.white, line: 22), textScaler: TextScaler.noScaling),
      );
}

class _SecretTag extends StatelessWidget {
  const _SecretTag();

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(8)),
      child: Center(widthFactor: 1, child: Text('Скрытый чат', style: uiText(11, 600, t.accentInk, line: 14), textScaler: TextScaler.noScaling)),
    );
  }
}

/// Галочки у своего последнего сообщения (renderStatus).
class _Ticks extends StatelessWidget {
  const _Ticks({required this.status});

  final Map<String, dynamic> status;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    int n(String k) => (status[k] as num?)?.toInt() ?? 0;
    final total = n('total'), read = n('read'), delivered = n('delivered');
    if (total == 0) return const SizedBox.shrink();
    final color = read >= total
        ? const Color(0xFF3EA6FF)
        : delivered > 0 || read > 0
            ? t.muted
            : t.muted.withValues(alpha: t.muted.a * .45);
    return Ic(delivered > 0 || read > 0 ? AppIcon.tickDouble : AppIcon.tickSent, size: 13, height: 6.5, color: color);
  }
}

/// Аватарка: фото, если есть, иначе буквы на градиенте; точка «в сети» у личного чата.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.account, required this.chat, required this.myId});

  final AccountSession account;
  final Chat chat;
  final int myId;

  static const _colors = {
    'blue': (Color(0xFF4F46E5), Color(0xFF332D95)),
    'green': (Color(0xFF059669), Color(0xFF036144)),
    'purple': (Color(0xFF7C3AED), Color(0xFF51269A)),
    'orange': (Color(0xFFD97706), Color(0xFF8D4D04)),
  };

  // --tag-N-av из style.css; второй цвет градиента — 65 % первого и чёрный
  static const _tags = [
    0xFF394374, 0xFF309130, 0xFFA16436, 0xFF388A84, 0xFFA13664, 0xFF8436A1, 0xFF617439, //
    0xFF367DA1, 0xFF743939, 0xFF2B8251, 0xFF2B2B82, 0xFF917E30, 0xFF743972, 0xFFA14436,
  ];

  (Color, Color) get _gradient {
    // chatAvatarClass(): комната всегда оранжевая, группа всегда зелёная
    if (chat.type == 'room') return _colors['orange']!;
    if (chat.type == 'group') return _colors['green']!;
    final peer = chat.peer(myId);
    final name = avatarColorName(peer != null ? (peer['id'] as num).toInt() : chat.id, peer?['tag'] as String?);
    if (name.startsWith('tag-')) {
      final c = Color(_tags[int.parse(name.substring(4)) - 1]);
      return (c, Color.lerp(Colors.black, c, .65)!);
    }
    return _colors[name]!;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final peer = chat.peer(myId);
    final url = peer != null ? account.avatarUrl('users', (peer['id'] as num).toInt()) : account.avatarUrl('chats', chat.id);
    final status = peer != null && !chat.system ? account.presence[(peer['id'] as num).toInt()] : null;
    final (from, to) = _gradient;
    final room = chat.type == 'room';
    final shape = BorderRadius.circular(room ? 16 : 24);
    final letters = Center(child: Text(initials(chat.title(myId)), style: uiText(16, 700, Colors.white, line: 20), textScaler: TextScaler.noScaling));
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: shape,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to])),
              child: url == null
                  ? letters
                  : Image.network(url.toString(), fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, _, _) => letters),
            ),
          ),
        ),
        if (status != null)
          Positioned(
            right: -2.5,
            bottom: -2.5,
            child: Container(
              width: 18,
              height: 18,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(color: t.sideBg.withValues(alpha: .85), shape: BoxShape.circle),
              child: DecoratedBox(decoration: BoxDecoration(color: status == 'away' ? Tokens.away : t.online, shape: BoxShape.circle)),
            ),
          ),
      ]),
    );
  }
}
