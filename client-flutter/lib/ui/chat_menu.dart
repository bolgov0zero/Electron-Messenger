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
import 'folders.dart';
import 'secret_ui.dart';

const _width = 192.0, _flyWidth = 184.0, _gap = 6.0;
const _mutes = [('На 1 час', 3600, AppIcon.bellHours), ('На 8 часов', 28800, AppIcon.bellHours), ('На сутки', 86400, AppIcon.bellDay), ('Навсегда', 0, AppIcon.bellOff)];

/// Показать меню чата у точки [at] (координаты окна). [expandMute] — сразу с выбором срока (для снимков).
void showChatMenu(BuildContext context, AccountSession account, Chat chat, Offset at, {bool expandMute = false, bool expandFolder = false}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _ChatMenu(account: account, chat: chat, at: at, host: context, expandMute: expandMute, expandFolder: expandFolder, onClose: () {
      entry.remove();
      entry.dispose();
    }),
  );
  overlay.insert(entry);
}

class _ChatMenu extends StatefulWidget {
  const _ChatMenu({required this.account, required this.chat, required this.at, required this.host, required this.onClose, this.expandMute = false, this.expandFolder = false});

  final bool expandFolder;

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
  late var _fly = widget.expandMute ? _Fly.mute : (widget.expandFolder ? _Fly.folder : null);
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

  void _flyHover(_Fly fly, bool over) {
    _flyOff?.cancel();
    if (over) {
      if (_fly != fly) setState(() => _fly = fly);
    } else {
      _flyOff = Timer(const Duration(milliseconds: 170), () {
        if (mounted) setState(() => _fly = null);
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

  // Подменю «В папку»: нажатие ставит или снимает галочку, меню остаётся открытым
  Widget _folderList(Tokens t) {
    final account = widget.account, id = widget.chat.id;
    Widget row(Widget leading, String label, VoidCallback onTap, {bool checked = false}) => Hover(
          onTap: onTap,
          builder: (context, hovered) => Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              leading,
              const SizedBox(width: 10),
              Expanded(child: Line(label, uiText(12.5, 500, t.text, line: 16))),
              if (checked) Ic(AppIcon.check, size: 15, color: t.accentInk),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final f in account.folders)
        row(
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(color: Color(folderColor(f)).withValues(alpha: .18), borderRadius: BorderRadius.circular(8)),
              child: Center(child: Ic(folderIcon(f), size: 13, color: Color(folderColor(f)))),
            ),
            '${f['name']}', () async {
          final error = await account.toggleInFolder(id, (f['id'] as num).toInt());
          if (error != null && widget.host.mounted) showActionToast(widget.host, error);
        }, checked: account.folderChats(f).contains(id)),
      if (account.folders.isNotEmpty) Container(height: 1, margin: const EdgeInsets.fromLTRB(10, 3, 10, 3), color: t.line.withValues(alpha: t.dark ? .1 : .09)),
      row(const SizedBox(width: 16, height: 16, child: _PlusIcon()), 'Новая папка…', () => _run((host) => folderDialog(host, account, withChat: id))),
    ]);
  }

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

    final unread = account.unreadOf(chat);
    final canRead = unread.unread > 0 || unread.mentions > 0;
    // С пунктом «Прочитать» остальные, а с ними и подменю, стоят на строку ниже
    final shift = canRead ? 1 : 0;
    final items = <Widget>[
      if (canRead)
        _item(t, AppIcon.read, 'Прочитать', () => _run((host) async {
              if (!await account.markChatRead(chat) && host.mounted) showActionToast(host, 'Нет связи с сервером');
            })),
      // Комнатами управляет администратор: закрепить и удалить их нельзя
      if (!room)
        _item(t, AppIcon.pin, chat.pinned ? 'Открепить' : 'Закрепить', () => _run((host) async {
              if (!await account.togglePin(chat.id) && host.mounted) showActionToast(host, 'Нет связи с сервером');
            })),
      MouseRegion(
        onEnter: (_) => _flyHover(_Fly.folder, true),
        onExit: (_) => _flyHover(_Fly.folder, false),
        child: _item(t, AppIcon.folder, 'В папку', () => setState(() => _fly = _fly == _Fly.folder ? null : _Fly.folder), chevron: true, active: _fly == _Fly.folder),
      ),
      if (chat.muted)
        _item(t, AppIcon.bellOff, 'Включить уведомления', () => _run((_) => account.unmute(chat.id)))
      else
        MouseRegion(
          onEnter: (_) => _flyHover(_Fly.mute, true),
          onExit: (_) => _flyHover(_Fly.mute, false),
          child: _item(t, AppIcon.bellOff, 'Уведомления', () => setState(() => _fly = _fly == _Fly.mute ? null : _Fly.mute), chevron: true, active: _fly == _Fly.mute),
        ),
      if (chat.secret) ...[
        if (account.secrets.unlocked(chat.id))
          _item(t, _key, 'Предоставить доступ', () => _run((host) => grantSecretAccess(host, account, chat.id))),
        _item(t, _devices, 'Устройства чата', () => _run((host) => secretDevicesDialog(host, account, chat.id))),
      ],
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
              if (chat.secret) {
                if (await confirmDialog(host, 'Удалить секретный чат на этом устройстве? Ключ будет стёрт — чтобы вернуть доступ, понадобится подтверждение собеседника.')) {
                  await account.forgetSecret(chat.id);
                }
                return;
              }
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
    final muteTop = top + 5 + (shift + (room ? 1 : 2)) * 35.0;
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
        if (_fly == _Fly.folder)
          Positioned(
            left: flyLeft,
            top: max(_gap, min(top + 5 + (shift + (room ? 0 : 1)) * 35.0 - 7, window.height - (account.folders.length + 1) * 32 - 19 - _gap)),
            child: MouseRegion(
              onEnter: (_) => _flyHover(_Fly.folder, true),
              onExit: (_) => _flyHover(_Fly.folder, false),
              child: ListenableBuilder(listenable: account, builder: (context, _) => card(_folderList(t), _flyWidth)),
            ),
          ),
        if (_fly == _Fly.mute && !chat.muted)
          Positioned(
            left: flyLeft,
            top: max(_gap, min(muteTop - 7, window.height - _mutes.length * 32 - 10 - _gap)),
            child: MouseRegion(
              onEnter: (_) => _flyHover(_Fly.mute, true),
              onExit: (_) => _flyHover(_Fly.mute, false),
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

const _key = AppIcon('<path d="m15.5 7.5 2.3 2.3a1 1 0 0 0 1.4 0l2.1-2.1a1 1 0 0 0 0-1.4L19 4"/><path d="m21 2-9.6 9.6"/><circle cx="7.5" cy="15.5" r="5.5"/>');
const _devices = AppIcon('<rect width="20" height="14" x="2" y="3" rx="2"/><line x1="8" x2="16" y1="21" y2="21"/><line x1="12" x2="12" y1="17" y2="21"/>');

enum _Fly { folder, mute }

class _PlusIcon extends StatelessWidget {
  const _PlusIcon();

  @override
  Widget build(BuildContext context) => Ic(const AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>'), size: 16, color: Tokens.of(context).accentInk);
}
