// Звонки в главном окне: кнопки в шапке переписки и панель идущего звонка над вкладками (btnsHtml и renderDock из calls.js).
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../calls/call_theme.dart';
import '../core/account_session.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

CallColors _colors(Tokens t) => CallColors(t.dark, '#${(t.accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}');

/// Кнопки шапки: две («Аудиозвонок», «Видеозвонок») или «Присоединиться · N», пока в группе идёт звонок.
List<Widget> callHeaderButtons(BuildContext context, AccountSession account, Chat chat) {
  final calls = account.calls;
  if (!calls.canCall(chat)) return const [];
  final group = chat.type == 'group' || chat.type == 'room' ? calls.groups[chat.id] : null;
  if (group != null) {
    final t = Tokens.of(context);
    final count = (group['participants'] as List?)?.length ?? 0;
    return [
      // В стеклянной капсуле телефона сверху и снизу по 4, а сбоку по 2: добавляем, чтобы зазор был ровным
      if (isMobile) const SizedBox(width: 2),
      Tooltip(
        message: 'Присоединиться к звонку',
        child: Hover(
          key: const ValueKey('call-join'),
          onTap: () => calls.start(chat.id, false),
          builder: (context, hovered) => Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: _colors(t).ok, borderRadius: BorderRadius.circular(isMobile ? 18 : 12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Ic(AppIcon.phone, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Text('Присоединиться · $count', style: uiText(12.5, 700, Colors.white), textScaler: TextScaler.noScaling),
            ]),
          ),
        ),
      ),
      const SizedBox(width: 2),
    ];
  }
  Widget button(String key, String tip, AppIcon icon, bool video) => isMobile
      ? NavButton(icon, key: ValueKey(key), size: video ? 24 : 21, onTap: () => calls.start(chat.id, video))
      : IconBtn(key: ValueKey(key), tooltip: tip, icon: (color) => Ic(icon, size: 18, color: color), onTap: () => calls.start(chat.id, video));
  return [
    if (calls.prefs['audio'] != false) ...[button('call-audio', 'Аудиозвонок', AppIcon.phone, false), const SizedBox(width: 2)],
    if (calls.prefs['video'] != false) ...[button('call-video', 'Видеозвонок', AppIcon.video, true), const SizedBox(width: 2)],
  ];
}

/// Панель идущего звонка внизу списка чатов.
class CallDock extends StatefulWidget {
  const CallDock({super.key, required this.account});

  final AccountSession account;

  @override
  State<CallDock> createState() => _CallDockState();
}

class _CallDockState extends State<CallDock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.account.calls.call?.since != 0 && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final colors = _colors(t);
    final account = widget.account;
    final calls = account.calls;
    final c = calls.call;
    if (c == null) return const SizedBox.shrink();
    final seconds = c.since == 0 ? 0 : max(0, (DateTime.now().millisecondsSinceEpoch - c.since) ~/ 1000);
    final status = c.phase == 'live' && c.since != 0
        ? _duration(seconds)
        : switch (c.phase) { 'ringing' => 'Вызов…', 'reconnecting' => 'Восстановление связи…', _ => 'Соединение…' };
    final chat = account.findChat(c.chatId);
    final card2 = Color.lerp(t.sideBg, t.text, t.dark ? .10 : .08)!;
    final hover = Color.lerp(t.sideBg, t.text, .14)!;
    Widget toggle(String what, String tip, bool on, AppIcon icon) => Tooltip(
          message: tip,
          child: Hover(
            key: ValueKey('dock-$what'),
            onTap: () => calls.toggle(what),
            builder: (context, hovered) => Container(
              width: 40,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: !on ? t.text : (hovered ? hover : card2), borderRadius: BorderRadius.circular(12)),
              child: Ic(icon, size: 16, color: on ? t.text : t.sideBg),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => account.openChat(c.chatId),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: t.accent, width: 2, strokeAlign: BorderSide.strokeAlignOutside)),
                child: Avatar(
                    size: 32,
                    fontSize: 13,
                    letters: initials(c.peerName),
                    color: avatarColorName(c.peerId == 0 ? (chat?.id ?? 0) : c.peerId, null),
                    url: c.peerId != 0 ? account.avatarUrl('users', c.peerId) : (chat == null ? null : account.avatarUrl('chats', chat.id))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.peerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(13.5, 700, t.text), textScaler: TextScaler.noScaling),
                  Text(status, style: tabular(uiText(12, 600, t.accentInk)), textScaler: TextScaler.noScaling),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          toggle('mic', 'Микрофон', c.mic, c.mic ? AppIcon.mic : micOffIcon),
          const SizedBox(width: 6),
          toggle('cam', 'Камера', c.cam, c.cam ? AppIcon.video : camOffIcon),
          const SizedBox(width: 6),
          Expanded(
            child: Hover(
              key: const ValueKey('dock-end'),
              onTap: calls.hangup,
              builder: (context, hovered) => Container(
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: hovered ? Color.lerp(colors.no, Colors.white, .08) : colors.no, borderRadius: BorderRadius.circular(12)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Transform.rotate(angle: 135 * pi / 180, child: const Ic(AppIcon.phone, size: 16, color: Colors.white)),
                  const SizedBox(width: 8),
                  Flexible(child: Text('Завершить', maxLines: 1, style: uiText(13, 600, Colors.white), textScaler: TextScaler.noScaling)),
                ]),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  static String _duration(int s) {
    final h = s ~/ 3600, m = s % 3600 ~/ 60, sec = s % 60;
    final two = sec.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$two' : '$m:$two';
  }
}
