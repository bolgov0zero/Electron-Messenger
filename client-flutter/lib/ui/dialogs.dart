// Окна и короткие уведомления клиента: подтверждение (#modal-confirm), «Переслать в…» (#modal-forward),
// плашка действия (#action-toast).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import '../core/models.dart';
import 'chat_row.dart' show ChatAvatar;
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/motion.dart';
import 'design/tokens.dart';

Future<T?> _modal<T>(BuildContext context, Widget Function(BuildContext context) builder) => showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Закрыть',
      barrierColor: Tokens.of(context).dark ? const Color(0x80000000) : const Color(0x52281C10),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => Center(child: Material(type: MaterialType.transparency, child: builder(context))),
      transitionBuilder: (context, animation, _, child) {
        final t = CurvedAnimation(parent: animation, curve: const Cubic(.22, 1, .36, 1));
        return FadeTransition(opacity: t, child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(t), child: child));
      },
    );

BoxDecoration _card(Tokens t) => BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow);

/// Окно поверх затемнения для других разделов интерфейса: та же рамка и анимация, что у окон этого файла.
Future<T?> showModal<T>(BuildContext context, Widget Function(BuildContext context) builder) => _modal<T>(context, builder);
BoxDecoration modalCard(Tokens t) => _card(t);

/// «Подтверждение»: true — человек согласился.
Future<bool> confirmDialog(BuildContext context, String text, {String ok = 'Удалить', bool danger = true}) async {
  final result = await _modal<bool>(context, (context) {
    final t = Tokens.of(context);
    Widget button(String label, Color background, Color color, bool value) => Hover(
          onTap: () => Navigator.of(context).pop(value),
          builder: (context, hovered) => Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: hovered ? Color.alphaBlend(t.text.withValues(alpha: .06), background) : background, borderRadius: BorderRadius.circular(12)),
            child: Text(label, style: uiText(13, 600, color, line: 17), textScaler: TextScaler.noScaling),
          ),
        );
    return Container(
      width: 360,
      decoration: _card(t),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 18, 8),
          child: Text('Подтверждение', style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 10),
          child: ExactLines(line: 21, child: Text(text, style: uiText(14, 400, t.text, line: 21), textScaler: TextScaler.noScaling)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            button('Отмена', Color.lerp(t.sideBg, t.text.withValues(alpha: 1), .08)!, t.text, false),
            const SizedBox(width: 8),
            button(ok, danger ? t.danger : t.accent, Colors.white, true),
          ]),
        ),
      ]),
    );
  });
  return result ?? false;
}

/// «Внешняя ссылка» (#modal-link): true — открыть.
Future<bool> linkDialog(BuildContext context, String url) async {
  final result = await _modal<bool>(context, (context) {
    final t = Tokens.of(context);
    Widget button(String label, Color background, Color color, bool value, {AppIcon? icon}) => Hover(
          onTap: () => Navigator.of(context).pop(value),
          builder: (context, hovered) => Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
                color: hovered ? Color.alphaBlend(t.text.withValues(alpha: .06), background) : background, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Ic(icon, size: 16, color: color), const SizedBox(width: 8)],
              Text(label, style: uiText(13, 600, color, line: 17), textScaler: TextScaler.noScaling),
            ]),
          ),
        );
    const warn = Color(0xFFFF9F0A);
    return Container(
      width: 380,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 22),
      decoration: _card(t),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: warn.withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
          child: const Ic(AppIcon.warning, size: 26, color: warn),
        ),
        const SizedBox(height: 14),
        Text('Внешняя ссылка', style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
        const SizedBox(height: 8),
        ExactLines(
          line: 20.8,
          child: Text('Эта страница может быть потенциально опасной. Вы уверены, что хотите её открыть?',
              textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 20.8), textScaler: TextScaler.noScaling),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Text(url, maxLines: 4, overflow: TextOverflow.ellipsis, style: monoText(12, t.text2, line: 18), textScaler: TextScaler.noScaling),
        ),
        const SizedBox(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          button('Отмена', Color.lerp(t.sideBg, t.text.withValues(alpha: 1), .08)!, t.text, false),
          const SizedBox(width: 8),
          button('Открыть', t.accentFill, Colors.white, true, icon: AppIcon.external),
        ]),
      ]),
    );
  });
  return result ?? false;
}

/// Выбранное в «Переслать в…»: чат или человек, с которым чата ещё нет.
typedef ForwardTarget = ({int? chatId, int? userId});

Future<ForwardTarget?> forwardDialog(BuildContext context, AccountSession account) =>
    _modal<ForwardTarget>(context, (context) => _ForwardPicker(account: account));

class _ForwardPicker extends StatefulWidget {
  const _ForwardPicker({required this.account});

  final AccountSession account;

  @override
  State<_ForwardPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends State<_ForwardPicker> {
  final _search = TextEditingController();
  @override
  void initState() {
    super.initState();
    unawaited(widget.account.loadPeople());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Чаты и люди обновляются, пока окно открыто
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.account, builder: (context, _) => _window(context));

  Widget _window(BuildContext context) {
    final t = Tokens.of(context);
    final account = widget.account, me = account.userId;
    final q = _search.text.trim().toLowerCase();
    // В секретные чаты не пересылают
    final chats = [for (final c in account.chats) if (!c.secret && (q.isEmpty || c.title(me).toLowerCase().contains(q))) c];
    final direct = {for (final c in account.chats) if (c.type == 'direct' && !c.secret) (c.peer(me)?['id'] as num?)?.toInt()};
    final users = [
      for (final u in account.people)
        if ((u['id'] as num).toInt() != me &&
            u['rel'] != 'chat' &&
            !direct.contains((u['id'] as num).toInt()) &&
            (q.isEmpty || '${u['display_name']}'.toLowerCase().contains(q) || '${u['username']}'.toLowerCase().contains(q)))
          u
    ];

    Widget label(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Text(text.toUpperCase(), style: uiText(11.5, 600, t.muted, line: 15, spacing: .4), textScaler: TextScaler.noScaling),
        );
    // Промежуток в 3 точки — только между строками раздела
    Widget row(Widget avatar, String name, ForwardTarget target, {required bool first}) => Padding(
          padding: EdgeInsets.only(top: first ? 0 : 3),
          child: Hover(
            onTap: () => Navigator.of(context).pop(target),
            builder: (context, hovered) => Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(16)),
              child: Row(children: [
                avatar,
                const SizedBox(width: 12),
                Expanded(child: Text(name, style: uiText(14, 400, t.text, line: 18), textScaler: TextScaler.noScaling)),
              ]),
            ),
          ),
        );

    return Container(
      width: 380,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
      decoration: _card(t),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 18, 8),
          child: Row(children: [
            Expanded(child: Text('Переслать в...', style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling)),
            Hover(
              onTap: () => Navigator.of(context).pop(),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Ic(AppIcon.search, size: 14, color: t.muted),
              const SizedBox(width: 8),
              Expanded(
                child: EdgeCaret(child: TextField(
                  contextMenuBuilder: inputMenu,
                  controller: _search,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  style: uiText(14, 400, t.text, line: 17),
                  cursorColor: t.text,
                  cursorWidth: 1,
                  decoration: InputDecoration.collapsed(hintText: 'Поиск...', hintStyle: uiText(14, 400, t.muted, line: 17)),
                )),
              ),
            ]),
          ),
        ),
        Flexible(
          child: ScrollGutter(
            builder: (context, gutter) => ListView(
              shrinkWrap: true,
              padding: EdgeInsets.fromLTRB(26, 0, 26 + gutter, 8),
              children: [
                if (chats.isNotEmpty) label('Чаты'),
                for (final (i, Chat c) in chats.indexed)
                  row(ChatAvatar(account: account, chat: c, myId: me, size: 32, fontSize: 13, dot: false), c.title(me), (chatId: c.id, userId: null), first: i == 0),
                if (users.isNotEmpty) label('Пользователи'),
                for (final (i, u) in users.indexed)
                  row(
                      Avatar(
                        size: 32,
                        fontSize: 13,
                        letters: initials('${u['display_name']}'),
                        color: 'blue',
                        url: account.avatarUrl('users', (u['id'] as num).toInt()),
                      ),
                      '${u['display_name']}',
                      (chatId: null, userId: (u['id'] as num).toInt()),
                      first: i == 0),
                if (chats.isEmpty && users.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text('Нет результатов', textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

OverlayEntry? _toast;
Timer? _toastTimer;

/// Короткое уведомление сверху по центру (showActionToast).
void showActionToast(BuildContext context, String text) {
  _toastTimer?.cancel();
  _toast?.remove();
  final overlay = Overlay.of(context, rootOverlay: true);
  // Выезжает сверху и так же уезжает, как плашка «Нет соединения»
  final shown = ValueNotifier(true);
  late final OverlayEntry entry;
  entry = _toast = OverlayEntry(builder: (context) {
    final t = Tokens.of(context);
    return Positioned(
      top: 16,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Material(
          type: MaterialType.transparency,
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: shown,
              builder: (context, value, _) => Pop(
                shown: value,
                from: 1,
                shift: const Offset(0, -44),
                enter: const Duration(milliseconds: 320),
                exit: const Duration(milliseconds: 220),
                onGone: () {
                  entry.remove();
                  if (_toast == entry) _toast = null;
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.popShadow),
                  child: Text(text, style: uiText(13, 600, t.text, line: 17), textScaler: TextScaler.noScaling),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  });
  overlay.insert(entry);
  _toastTimer = Timer(const Duration(milliseconds: 2500), () => shown.value = false);
}
