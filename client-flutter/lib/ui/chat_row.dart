// Строка списка чатов (renderChatRow): высота 66, аватарка 48, имя 14.5/600, подпись 13.
import '../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/models.dart';
import 'design/motion.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'folders.dart';
import 'topics_motion.dart';

class ChatRow extends StatelessWidget {
  const ChatRow({super.key, required this.account, required this.chat, required this.myId, this.onTap, this.onMenu, this.selected, this.expanded});

  final VoidCallback? onTap;
  /// Правая кнопка мыши: где нажали.
  final ValueChanged<Offset>? onMenu;
  /// Подсветить строку; по умолчанию — если чат открыт.
  final bool? selected;
  /// У комнаты, темы которой раскрываются под ней: раскрыта ли; null — без стрелки.
  final bool? expanded;

  final AccountSession account;
  final Chat chat;
  final int myId;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final message = chat.lastMessage;
    final (:unread, :mentions) = account.unreadOf(chat);
    final mine = message != null && (message['deleted'] ?? 0) == 0 && (message['sender_id'] as num?)?.toInt() == myId;
    final status = mine && message['undelivered'] == null ? message['status'] : null;
    final preview = uiText(13, 400, t.text2, line: 17);
    final active = selected ?? account.conversation?.chatId == chat.id;
    final draft = active ? null : account.drafts[chat.id];
    // Свёрнут в колонку аватарок: текст гаснет, счётчик переезжает на аватарку
    final column = ChatColumn.of(context);
    final textShown = 1 - motionSpan(column, 0, .6);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
      onLongPressStart: !isMobile || onMenu == null ? null : (d) => onMenu!(d.globalPosition),
      child: Hover(
      onTap: onTap ?? () => account.openChat(chat.id),
      builder: (context, hovered) => Container(
        height: 66,
        margin: EdgeInsets.zero,
        child: Stack(children: [
          Positioned.fill(top: 1, bottom: 1, child: rowBack(context, id: chat.id, active: active)),
          if (column > 0 && active)
            Positioned(
              left: 0,
              top: 17,
              width: 3,
              height: 32,
              child: DecoratedBox(
                  decoration: BoxDecoration(color: t.accent.withValues(alpha: column), borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)))),
            ),
          Positioned(left: 12, top: 9, child: ChatAvatar(account: account, chat: chat, myId: myId)),
          // Внутри папки значок лишний: и так понятно, где вы
          if (account.folder == null)
            if (account.folderOf(chat.id) case final folder?) Positioned(left: 9, top: 6, child: FolderBadge(folder: folder)),
          if (column > 0 && (unread > 0 || mentions > 0))
            Positioned(
              left: 38,
              top: 37,
              child: Opacity(
                opacity: motionSpan(column, .4, 1),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(13)),
                  child: Padding(padding: const EdgeInsets.all(2), child: UnreadBadge(label: unread > 0 ? (unread > 99 ? '99+' : '$unread') : '@')),
                ),
              ),
            ),
          Positioned(
            left: 72,
            right: 12,
            top: 0,
            bottom: 0,
            child: Opacity(
              opacity: textShown,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 19,
                child: Row(children: [
                  Expanded(child: Line(chat.title(myId), uiText(14.5, 600, t.text, line: 19))),
                  if (chat.pinned) ...[const SizedBox(width: 5), Ic(AppIcon.pin, size: 12, color: t.muted.withValues(alpha: t.muted.a * .7))],
                  if (chat.muted) ...[const SizedBox(width: 5), Ic(AppIcon.bellOff, size: 12, color: t.muted.withValues(alpha: t.muted.a * .7))],
                  if (account.calls.groups.containsKey(chat.id)) ...const [SizedBox(width: 5), Tooltip(message: 'Идёт звонок', child: Ic(AppIcon.phone, size: 13, color: Color(0xFF1FA84C)))],
                  if (status is Map) ...[const SizedBox(width: 5), Ticks(status: status.cast<String, dynamic>())],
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
                    // «печатает…» и черновик вытесняют последнее сообщение
                    child: ListenableBuilder(listenable: account.activity, builder: (context, _) {
                      final typing = account.typing[chat.id]?.keys.toList();
                      return typing != null
                        ? Line(typingLabel(typing, withName: chat.type != 'direct', voice: account.typingVoice[chat.id] ?? const {}), preview.copyWith(color: t.accentInk))
                        // Черновик секретного чата в списке не показывается
                        : draft != null && !chat.secret
                        ? Line(draft, preview, prefix: 'Черновик: ', prefixStyle: preview.copyWith(color: t.danger))
                        : chat.secret
                        ? const Align(alignment: Alignment.centerLeft, child: _SecretTag())
                        // Подпись в браузере стоит на точку ниже середины своей строки
                        : Transform.translate(
                            offset: const Offset(0, 1),
                            child: Line(previewText(message), preview, prefix: mine ? 'Вы: ' : null, prefixStyle: preview),
                          );
                    }),
                  ),
                  // «Вас упомянули» — отдельным значком перед счётчиком
                  rowBadge(mentions > 0 ? '@' : null),
                  rowBadge(unread > 0 ? '$unread' : null),
                  if (expanded case final open?) ...[
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: open ? 0 : -.25,
                      duration: const Duration(milliseconds: 300),
                      child: Ic(AppIcon.chevron, size: 14, color: t.muted),
                    ),
                  ],
                ]),
              ),
            ]),
            ),
          ),
        ]),
      ),
      ),
    );
  }
}

/// Фон строки списка: выбранный — плашкой, которая переезжает (если список это умеет), иначе на месте.
Widget rowBack(BuildContext context, {required Object id, required bool active}) {
  final t = Tokens.of(context);
  final sliding = SlideSelection.covers(context);
  final box = DecoratedBox(
    decoration: BoxDecoration(
      // Подсветки под указателем нет: после клика она гасла, а плашка выбора только начинала ехать к строке
      color: active && !sliding ? t.sel : null,
      borderRadius: BorderRadius.circular(16),
      boxShadow: active && !sliding ? t.selShadow : null,
    ),
  );
  return SlideTarget(id: id, child: box);
}

/// Плашка выбранной строки в списках чатов и тем.
BoxDecoration rowPill(Tokens t) => BoxDecoration(color: t.sel, borderRadius: BorderRadius.circular(16), boxShadow: t.selShadow);

/// Счётчик в строке списка вместе с отступом перед ним.
Widget rowBadge(String? label) => PopBadge(label: label, builder: (label) => Padding(padding: const EdgeInsets.only(left: 6), child: UnreadBadge(label: label)));

/// Счётчик непрочитанного и «@».
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
        height: 22,
        constraints: const BoxConstraints(minWidth: 22),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Tokens.of(context).accentFill, borderRadius: BorderRadius.circular(11)),
        child: Text(label, style: tabular(uiText(12, 600, Colors.white, line: 22)), textScaler: TextScaler.noScaling),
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
class Ticks extends StatelessWidget {
  const Ticks({super.key, required this.status, this.color});

  /// Цвет непрочитанных галочек; по умолчанию — как в списке чатов.
  final Color? color;

  final Map<String, dynamic> status;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    int n(String k) => (status[k] as num?)?.toInt() ?? 0;
    final total = n('total'), read = n('read'), delivered = n('delivered');
    if (total == 0) return const SizedBox.shrink();
    const blue = Color(0xFF3EA6FF);
    final base = color ?? t.muted;
    Widget tick(AppIcon icon, Color tint) => Ic(icon, size: 13, height: 6.5, color: tint);
    if (read >= total) return tick(AppIcon.tickDouble, blue);
    // Прочитали не все: синяя только первая галочка
    if (read > 0) return Stack(children: [tick(AppIcon.tickSecond, base), tick(AppIcon.tickFirst, blue)]);
    if (delivered > 0) return tick(AppIcon.tickDouble, base);
    return tick(AppIcon.tickSent, base.withValues(alpha: base.a * .45));
  }
}

/// Аватарка чата с точкой «в сети» у личного.
class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.account, required this.chat, required this.myId, this.size = 48, this.fontSize = 16, this.dot = true});

  /// Точка «в сети» у личного чата.
  final bool dot;

  final AccountSession account;
  final Chat chat;
  final int myId;
  final double size, fontSize;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final peer = chat.peer(myId);
    final peerId = (peer?['id'] as num?)?.toInt();
    final url = peerId != null ? account.avatarUrl('users', peerId) : account.avatarUrl('chats', chat.id);
    // chatAvatarClass(): комната всегда оранжевая, группа всегда зелёная
    final color = chat.type == 'room'
        ? 'orange'
        : chat.type == 'group'
            ? 'green'
            : avatarColorName(peerId ?? chat.id, peer?['tag'] as String?);
    // Комната — оранжевая с домиком, квадратнее, если в ней темы; тема — «#» цвета своего названия
    final topic = chat.parentId != null;
    final name = chat.json['name'] as String? ?? '';
    final room = chat.type == 'room' && !topic;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Avatar(
          size: size,
          fontSize: topic && size == 48 ? 22 : fontSize,
          radius: room && chat.hasTopics ? size / 3 : null,
          letters: topic ? '#' : initials(chat.title(myId)),
          color: topic ? avatarColorName(0, name.isEmpty ? '#' : name) : color,
          url: url,
          icon: room ? Ic(AppIcon.house, size: fontSize * 1.15, color: Colors.white) : null,
        ),
        if (dot && peerId != null && !chat.system)
          ListenableBuilder(listenable: account.activity, builder: (context, _) {
            final status = account.presence[peerId];
            return status == null || status == 'offline'
                ? const SizedBox.shrink()
                : PresenceMark(status: status, mobile: account.presenceMobile.contains(peerId), halo: t.sideBg.withValues(alpha: .85));
          }),
      ]),
    );
  }
}
