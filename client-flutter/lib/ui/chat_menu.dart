// Меню чата по правой кнопке и по «⋯» в шапке (showChatCtx): закрепить, «без звука», блокировка,
// удалить или выйти. Набор зависит от вида чата и прав.
import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/models.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';

const _width = 192.0, _flyWidth = 184.0, _gap = 6.0;
const _mutes = [('На 1 час', 3600, AppIcon.bellHours), ('На 8 часов', 28800, AppIcon.bellHours), ('На сутки', 86400, AppIcon.bellDay), ('Навсегда', 0, AppIcon.bellOff)];

/// Показать меню чата у точки [at] (координаты окна). [expandMute] — сразу с выбором срока (для снимков).
void showChatMenu(BuildContext context, AccountSession account, Chat chat, Offset at, {bool expandMute = false}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _ChatMenu(account: account, chat: chat, at: at, host: context, expandMute: expandMute, onClose: () {
      entry.remove();
      entry.dispose();
    }),
  );
  overlay.insert(entry);
}

class _ChatMenu extends StatefulWidget {
  const _ChatMenu({required this.account, required this.chat, required this.at, required this.host, required this.onClose, this.expandMute = false});

  final AccountSession account;
  final Chat chat;
  final Offset at;
  /// Откуда открыли: там показываются подтверждения и уведомления.
  final BuildContext host;
  final VoidCallback onClose;
  final bool expandMute;

  @override
  State<_ChatMenu> createState() => _ChatMenuState();
}

class _ChatMenuState extends State<_ChatMenu> {
  late var _fly = widget.expandMute;
  Timer? _flyOff;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_escape);
  }

  @override
  void dispose() {
    _flyOff?.cancel();
    HardwareKeyboard.instance.removeHandler(_escape);
    super.dispose();
  }

  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    widget.onClose();
    return true;
  }

  void _flyHover(bool over) {
    _flyOff?.cancel();
    if (over) {
      if (!_fly) setState(() => _fly = true);
    } else {
      _flyOff = Timer(const Duration(milliseconds: 170), () {
        if (mounted) setState(() => _fly = false);
      });
    }
  }

  // Пункт закрывает меню и делает своё дело
  void _run(Future<void> Function(BuildContext context) action) {
    final host = widget.host;
    widget.onClose();
    if (host.mounted) unawaited(action(host));
  }

  Widget _item(Tokens t, AppIcon icon, String label, VoidCallback? onTap, {bool danger = false, bool chevron = false, bool active = false}) => Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
              color: hovered || active ? (danger ? Color.alphaBlend(t.danger.withValues(alpha: t.dark ? .14 : .11), t.sideBg) : t.hover) : null,
              borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Ic(icon, size: 16, color: danger ? t.danger : t.accentInk),
            const SizedBox(width: 10),
            Expanded(child: Line(label, uiText(13, 500, danger ? t.danger : t.text, line: 17))),
            if (chevron) Ic(AppIcon.next, size: 14, color: t.muted),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final account = widget.account, chat = widget.chat;
    final room = chat.type == 'room', group = chat.type == 'group';
    final user = account.session?.user ?? const {};
    bool flag(Object? v) => v != null && v != 0 && v != false;
    final canDelete = !group || (!chat.mirror && (chat.createdBy == account.userId || flag(user['is_admin']) || flag(user['is_manager'])));
    final peer = chat.type == 'direct' && !chat.system ? (chat.peer(account.userId)?['id'] as num?)?.toInt() : null;
    final peerName = chat.peer(account.userId)?['display_name'] as String? ?? 'собеседника';
    final blocked = peer != null && account.blocked.contains(peer);

    final items = <Widget>[
      // Комнатами управляет администратор: закрепить и удалить их нельзя
      if (!room)
        _item(t, AppIcon.pin, chat.pinned ? 'Открепить' : 'Закрепить', () => _run((host) async {
              if (!await account.togglePin(chat.id) && host.mounted) showActionToast(host, 'Нет связи с сервером');
            })),
      _item(t, AppIcon.folder, 'В папку', () => _run((host) async => showActionToast(host, 'Папки в новом клиенте пока не поддерживаются')), chevron: true),
      if (chat.muted)
        _item(t, AppIcon.bellOff, 'Включить уведомления', () => _run((_) => account.unmute(chat.id)))
      else
        MouseRegion(
          onEnter: (_) => _flyHover(true),
          onExit: (_) => _flyHover(false),
          child: _item(t, AppIcon.bellOff, 'Уведомления', () => setState(() => _fly = !_fly), chevron: true, active: _fly),
        ),
      if (peer != null)
        _item(t, AppIcon.ban, blocked ? 'Разблокировать' : 'Заблокировать', () => _run((host) async {
              if (!blocked &&
                  !await confirmDialog(host,
                      'Заблокировать $peerName? Он не сможет писать вам в личные сообщения. Общие группы и комнаты останутся. Разблокировать можно в настройках, в разделе «Блокировки».',
                      ok: 'Заблокировать')) {
                return;
              }
              final error = await account.setBlocked(peer, !blocked);
              if (host.mounted) showActionToast(host, error ?? '$peerName ${blocked ? 'разблокирован' : 'заблокирован'}');
            })),
    ];
    final danger = <Widget>[
      if (!room && canDelete)
        _item(t, AppIcon.trash, 'Удалить чат', () => _run((host) async {
              if (!await confirmDialog(host, 'Удалить чат? Для вас он исчезнет из списка.')) return;
              if (!await account.removeChat(chat.id) && host.mounted) showActionToast(host, 'Не удалось удалить чат');
            }), danger: true),
      if (group && !canDelete)
        _item(t, AppIcon.leave, 'Выйти из группы', () => _run((host) async {
              if (!await confirmDialog(host, 'Выйти из группы?', ok: 'Выйти')) return;
              if (!await account.removeChat(chat.id, leave: true) && host.mounted) showActionToast(host, 'Не удалось выйти из группы');
            }), danger: true),
    ];

    final window = MediaQuery.sizeOf(context);
    final count = items.length + danger.length;
    final height = 10 + count * 34.0 + (count - 1) + (danger.isEmpty ? 0 : 8);
    // Не помещается вправо или вниз — раскрывается в другую сторону от указателя (placeCtxMenu)
    final x = widget.at.dx + _width + _gap > window.width ? widget.at.dx - _width : widget.at.dx;
    final y = widget.at.dy + height + _gap > window.height ? widget.at.dy - height : widget.at.dy;
    final left = max(_gap, min(x, window.width - _width - _gap));
    final top = max(_gap, min(y, window.height - height - _gap));
    // «Уведомления» — третий пункт (второй у комнаты); выбор срока справа, у края окна — слева
    final muteTop = top + 5 + (room ? 1 : 2) * 35.0;
    final flyLeft = window.width - left - _width >= _flyWidth + _gap ? left + _width - 2 : left - _flyWidth + 2;

    Widget card(Widget child, double width) => Container(
          width: width,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
          child: child,
        );

    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        // Нажатие мимо меню только закрывает его
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => widget.onClose(), onSecondaryTapDown: (_) => widget.onClose())),
        Positioned(
          left: left,
          top: top,
          child: card(
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                for (final (i, item) in items.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 1), child: item),
                if (danger.isNotEmpty)
                  Container(height: 1, margin: const EdgeInsets.fromLTRB(10, 4, 10, 3), color: t.line.withValues(alpha: t.dark ? .1 : .09)),
                ...danger,
              ]),
              _width),
        ),
        if (_fly && !chat.muted)
          Positioned(
            left: flyLeft,
            top: max(_gap, min(muteTop - 7, window.height - _mutes.length * 32 - 10 - _gap)),
            child: MouseRegion(
              onEnter: (_) => _flyHover(true),
              onExit: (_) => _flyHover(false),
              child: card(
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    for (final (label, seconds, icon) in _mutes)
                      Hover(
                        onTap: () => _run((host) async {
                          final error = await account.mute(chat.id, seconds);
                          if (error != null && host.mounted) showActionToast(host, error);
                        }),
                        builder: (context, hovered) => Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(12)),
                          child: Row(children: [
                            Ic(icon, size: 16, color: t.accentInk),
                            const SizedBox(width: 10),
                            Expanded(child: Line(label, uiText(12.5, 500, t.text, line: 16))),
                          ]),
                        ),
                      ),
                  ]),
                  _flyWidth),
            ),
          ),
      ]),
    );
  }
}
