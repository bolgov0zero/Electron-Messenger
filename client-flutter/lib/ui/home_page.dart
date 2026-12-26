// Главное окно: боковая панель 376 и панель переписки, как в нынешнем клиенте. Размеры и отступы сняты с него.
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/models.dart';
import '../core/socket.dart';
import 'chat_row.dart';
import 'chat_view.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.account});

  final AccountSession account;

  @override
  State<HomePage> createState() => _HomePageState();
}

enum _Filter {
  all('Все'),
  unread('Новые'),
  direct('Личные'),
  groups('Группы');

  const _Filter(this.label);
  final String label;
}

class _HomePageState extends State<HomePage> {
  var _filter = _Filter.all;
  final _search = TextEditingController();

  AccountSession get account => widget.account;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _menu() async {
    final t = Tokens.of(context);
    // Пока в меню только выход: в нынешнем клиенте он в настройках, они появятся на этапе 3
    final chosen = await showMenu<String>(
      context: context,
      position: const RelativeRect.fromLTRB(230, 62, 800, 0),
      color: t.sideBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: [PopupMenuItem(value: 'logout', height: 38, child: Text('Выйти из учётной записи', style: uiText(13, 500, t.danger)))],
    );
    if (chosen == 'logout') await account.logout(intentional: true);
  }

  List<Chat> get _visible {
    final me = account.session!.userId;
    final query = _search.text.trim().toLowerCase();
    return [
      for (final c in account.chats)
        if (switch (_filter) {
              _Filter.all => true,
              _Filter.unread => c.unread > 0,
              _Filter.direct => c.type == 'direct',
              _Filter.groups => c.type != 'direct',
            } &&
            (query.isEmpty || c.title(me).toLowerCase().contains(query)))
          c,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Stack(children: [
      Padding(
        padding: const EdgeInsets.all(10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 376, child: _sidebar(t)),
          const SizedBox(width: 10),
          Expanded(child: _Panel(child: _main())),
        ]),
      ),
      _ConnectionToast(visible: account.link != LinkState.online),
    ]);
  }

  Widget _main() {
    final conversation = account.conversation;
    final chat = conversation == null ? null : account.chats.where((c) => c.id == conversation.chatId).firstOrNull;
    if (conversation == null || chat == null) return const _EmptyState();
    return ChatView(key: ValueKey(chat.id), account: account, chat: chat, conversation: conversation);
  }

  Widget _sidebar(Tokens t) {
    final me = account.session!.userId;
    final chats = _visible;
    final rooms = [for (final c in chats) if (c.type == 'room') c];
    final pinned = [for (final c in chats) if (c.type != 'room' && c.pinned) c];
    final rest = [for (final c in chats) if (c.type != 'room' && !c.pinned) c];
    final rows = <Widget>[
      for (final (label, group) in [('Комнаты', rooms), ('Закреплённые', pinned), ('Все чаты', rest)])
        if (group.isNotEmpty) ...[
          _SectionLabel(label: label, count: group.length),
          for (final c in group) ChatRow(key: ValueKey(c.id), account: account, chat: c, myId: me),
        ],
    ];
    return _Panel(
      child: Padding(
        padding: const EdgeInsets.only(right: 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Шапка 56: название слева, меню и новый чат справа
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 14),
              child: Row(children: [
                Text('ELECTRON', style: uiText(13, 700, t.text, line: 17, spacing: .9), textScaler: TextScaler.noScaling),
                const SizedBox(width: 6),
                Text('MESSENGER', style: uiText(13, 700, t.accentInk, line: 17, spacing: .9), textScaler: TextScaler.noScaling),
                const Spacer(),
                IconBtn(icon: (color) => Ic(AppIcon.chevron, size: 16, color: color), onTap: _menu),
                const SizedBox(width: 2),
                IconBtn(icon: (color) => Ic(AppIcon.plus, size: 16, color: color), onTap: () {}),
              ]),
            ),
          ),
          // Поиск 54
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: Container(
              height: 40,
              decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.only(left: 15, right: 12),
              child: Row(children: [
                Ic(AppIcon.search, size: 14, color: t.text2),
                const SizedBox(width: 8),
                Expanded(
                  child: PlainInput(
                    controller: _search,
                    style: uiText(13, 400, t.text, line: 17),
                    placeholder: 'Поиск чатов...',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ]),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: _segments(t)),
          Expanded(
            child: ScrollGutter(builder: (context, gutter) => ListView(padding: EdgeInsets.only(left: 8, right: 8 + gutter), children: rows)),
          ),
          _TabBar(),
        ]),
      ),
    );
  }

  Widget _segments(Tokens t) => Container(
        height: 34,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          for (final (i, f) in _Filter.values.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: Hover(
                onTap: () => setState(() => _filter = f),
                builder: (context, hovered) => Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: f == _filter ? (t.dark ? const Color(0xFF2D353F) : t.sideBg) : null,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: f == _filter ? t.segmentShadow : null,
                  ),
                  child: Text(f.label, style: uiText(12.5, 600, f == _filter || hovered ? t.text : t.text2, line: 15), textScaler: TextScaler.noScaling),
                ),
              ),
            ),
          ],
        ]),
      );
}

/// Плоская карточка панели: радиус 22 и мягкая тень.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.panelShadow),
      child: ClipRRect(borderRadius: BorderRadius.circular(22), child: child),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return SizedBox(
      height: 31,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Row(children: [
          Text(label.toUpperCase(), style: uiText(11.5, 600, t.muted, line: 15, spacing: .4), textScaler: TextScaler.noScaling),
          const Spacer(),
          Text('$count',
              style: tabular(uiText(11.5, 500, t.muted.withValues(alpha: t.muted.a * .8), line: 15, spacing: .4)), textScaler: TextScaler.noScaling),
        ]),
      ),
    );
  }
}

/// Нижние вкладки. Работают пока только «Чаты»: остальные экраны — этап 3.
class _TabBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget tab(AppIcon icon, String label, bool active) => Expanded(
          child: Hover(
            onTap: () {},
            builder: (context, hovered) {
              final color = active ? t.accentInk : (hovered ? t.text : t.muted);
              return SizedBox(
                height: 52,
                child: Column(children: [
                  const SizedBox(height: 8),
                  Ic(icon, size: 21, color: color),
                  const SizedBox(height: 3),
                  Text(label, style: uiText(11, 500, color, line: 12), textScaler: TextScaler.noScaling),
                ]),
              );
            },
          ),
        );
    return Container(
      height: 70,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp),
      child: Row(children: [
        tab(AppIcon.bubble, 'Чаты', true),
        tab(AppIcon.people, 'Контакты', false),
        tab(AppIcon.settings, 'Настройки', false),
      ]),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(22)),
          child: Ic(AppIcon.bubble, size: 30, color: t.accent),
        ),
        const SizedBox(height: 12),
        Text('Electron', style: uiText(18, 700, t.text, line: 23), textScaler: TextScaler.noScaling),
        const SizedBox(height: 12),
        Text('Выберите чат или создайте новый', style: uiText(13.5, 400, t.text2, line: 18), textScaler: TextScaler.noScaling),
      ]),
    );
  }
}

/// Плашка «нет соединения»: выезжает сверху по центру, с красной полоской и крутящимся кольцом.
class _ConnectionToast extends StatefulWidget {
  const _ConnectionToast({required this.visible});

  final bool visible;

  @override
  State<_ConnectionToast> createState() => _ConnectionToastState();
}

class _ConnectionToastState extends State<_ConnectionToast> {
  // Первые мгновения после запуска связи ещё нет — это не повод для плашки
  var _armed = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _armed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final shown = widget.visible && _armed;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 350),
      curve: const Cubic(.22, 1, .36, 1),
      top: shown ? 16 : -60,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: shown ? t.popShadow : null),
            child: Stack(children: [
              Positioned(
                left: 0,
                top: 10,
                bottom: 10,
                child: Container(width: 3, decoration: BoxDecoration(color: t.danger, borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)))),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (shown)
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: t.accentFill, backgroundColor: t.line))
                  else
                    const SizedBox(width: 16, height: 16),
                  const SizedBox(width: 10),
                  Text('Нет соединения с сервером. Переподключение…', style: uiText(13, 600, t.text, line: 17), textScaler: TextScaler.noScaling),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
