// Боковая панель (#sidebar): шапка, поиск, фильтр, список чатов или темы комнаты, найденные сообщения и вкладки.
import 'mobile/swipe_row.dart';
import '../platform/mobile.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/flag.dart';
import '../core/update.dart';
import '../core/account_session.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../smoke.dart';
import 'call_links.dart';
import 'call_ui.dart';
import 'chat_menu.dart';
import 'chat_row.dart';
import 'design/motion.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'contacts.dart';
import 'nav.dart';
import '../core/appearance.dart';
import 'popup.dart';
import 'topics_motion.dart';
import 'announce.dart';
import 'people_dialogs.dart';
import 'folders.dart';
import 'settings/kit.dart';
import 'settings/settings_list.dart';

enum ChatFilter {
  all('Все', 'Нет чатов'),
  unread('Новые', 'Нет новых сообщений'),
  direct('Личные', 'Нет личных чатов'),
  group('Группы', 'Нет групп');

  const ChatFilter(this.label, this.empty);
  final String label, empty;
}

class Sidebar extends StatefulWidget {
  const Sidebar({super.key, required this.account, this.nav, this.onDrawer});

  /// Телефон: открыть шторку пространств и папок.
  final VoidCallback? onDrawer;

  final AccountSession account;
  /// Вкладки и разделы настроек; без них панель всегда показывает чаты.
  final Nav? nav;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  late var _filter = ChatFilter.values.asNameMap()[account.listFilter] ?? ChatFilter.all;
  final _search = TextEditingController();
  final _people = TextEditingController();
  Timer? _searchTimer;
  /// Найденные сообщения; null — поиск по ним не идёт.
  List<Map<String, dynamic>>? _found;

  AccountSession get account => widget.account;

  @override
  void initState() {
    super.initState();
    if (smokeEnabled) smokeCommand.addListener(_smoke);
  }

  @override
  void dispose() {
    if (smokeEnabled) smokeCommand.removeListener(_smoke);
    _searchTimer?.cancel();
    _search.dispose();
    _people.dispose();
    super.dispose();
  }

  // Действие, заказанное проверкой без человека (CHAT_SMOKE_DO)
  void _smoke() {
    final parts = (smokeCommand.value ?? '').split(':');
    final id = int.tryParse(parts.last);
    switch (parts.first) {
      case 'room' when id != null:
        account.openRoom(id);
      case 'topic' when parts.length == 3:
        account.openRoom(int.parse(parts[1]));
        account.openChat(id!);
      case 'headmenu':
        _menu();
      case 'folder':
        account.selectFolder(id);
      case 'find':
        _search.text = parts.last;
        _query(parts.last);
      case 'filter':
        setState(() => _filter = ChatFilter.values.asNameMap()[parts.last] ?? ChatFilter.all);
      case 'ctx' || 'ctxmute' || 'ctxfolder' when id != null:
        final chat = account.findChat(id);
        // Точка — там же, где эталон щёлкает по строке: 150 вправо и 30 вниз от её угла
        final box = _rows[id]?.currentContext?.findRenderObject() as RenderBox?;
        if (chat != null && box != null) showChatMenu(context, account, chat, box.localToGlobal(const Offset(150, 30)), expandMute: parts.first == 'ctxmute', expandFolder: parts.first == 'ctxfolder');
    }
  }

  final _rows = <int, GlobalKey>{};

  void _query(String value) {
    setState(() {});
    _searchTimer?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() => _found = null);
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 300), () async {
      final found = await account.searchMessages(query);
      // Пока ждали ответ, запрос могли изменить
      if (mounted && _search.text.trim() == query) setState(() => _found = found ?? const []);
    });
  }

  void _clearSearch() {
    _searchTimer?.cancel();
    _search.clear();
    setState(() => _found = null);
  }

  void _openFound(Map<String, dynamic> result) {
    final chatId = (result['chat_id'] as num).toInt(), id = (result['id'] as num).toInt();
    _clearSearch();
    // Сообщение из темы: сначала открывается её комната
    final room = account.topics.entries.where((e) => e.value.any((t) => t.id == chatId)).firstOrNull?.key;
    if (room != null) {
      account.openRoom(room);
    } else {
      account.activeRoom = null;
    }
    account.openChat(chatId);
    unawaited(account.conversation?.jumpToMessage(id) ?? Future<void>.value());
  }

  // Открытый чат остаётся в списке при любом фильтре: иначе в «Новых» он исчез бы из-под курсора
  bool _pass(Chat c) {
    if (_filter == ChatFilter.all || c.id == account.conversation?.chatId || c.id == account.activeRoom) return true;
    if (_filter == ChatFilter.unread) {
      final n = account.unreadOf(c);
      return n.unread + n.mentions > 0;
    }
    return c.type == (_filter == ChatFilter.direct ? 'direct' : 'group');
  }

  List<Widget> _list(Tokens t) {
    final me = account.session!.userId;
    final query = _search.text.trim().toLowerCase();
    // Поиск идёт по всем чатам, а не только по отобранным фильтром
    final searching = query.isNotEmpty || _found != null;
    final folder = account.folderById(account.folder);
    final inFolder = folder == null ? null : account.folderChats(folder).toSet();
    final chats = [
      for (final c in account.chats)
        if (c.title(me).toLowerCase().contains(query) &&
            (searching || ((inFolder?.contains(c.id) ?? true) && account.chatInSpace(c, account.space) && _pass(c))))
          c
    ];
    final rooms = [for (final c in chats) if (c.type == 'room') c]..sort((a, b) => naturalCompare(a.title(me), b.title(me)));
    final rest = [for (final c in chats) if (c.type != 'room') c]..sort((a, b) => b.lastSentAt - a.lastSentAt);
    final pinned = [for (final c in rest) if (c.pinned) c];
    final other = [for (final c in rest) if (!c.pinned) c];

    final motion = appearance.topicsMotion;
    final unfold = motion == TopicsMotion.unfold;
    Widget row(Chat c) => _swipe(c, ChatRow(
          key: _rows.putIfAbsent(c.id, GlobalKey.new),
          expanded: unfold && c.hasTopics ? account.activeRoom == c.id : null,
          account: account,
          chat: c,
          myId: me,
          selected: account.conversation?.chatId == c.id || account.activeRoom == c.id,
          onTap: c.hasTopics
              // Повторное нажатие закрывает темы: в «Раскрытии» и «Колонке» комната остаётся на виду
              ? () => account.activeRoom == c.id ? account.leaveRoom() : account.openRoom(c.id)
              : () {
                  account.activeRoom = null;
                  account.openChat(c.id);
                },
          onMenu: (at) => showChatMenu(context, account, c, at),
        ));
    Widget note(String text) => Padding(
          key: const ValueKey('note'),
          padding: const EdgeInsets.all(20),
          child: Text(text, textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
        );

    return [
      if (chats.isEmpty)
        note(query.isEmpty && _found == null ? _filter.empty : 'Нет чатов')
      else
        for (final (label, group) in [('Комнаты', rooms), ('Закреплённые', pinned), (!searching && folder != null ? '${folder['name']}' : 'Все чаты', other)])
          if (group.isNotEmpty) ...[
            SectionLabel(key: ValueKey('section-$label'), label: label, count: group.length),
            for (final c in group) ...[
              row(c),
              if (unfold && c.hasTopics)
                Unfold(key: ValueKey('unfold-${c.id}'), open: account.activeRoom == c.id, children: [
                  for (final topic in account.topics[c.id] ?? const <Chat>[]) _unfoldedTopic(t, topic),
                ]),
            ],
          ],
      if (_found != null) ...[
        SectionLabel(key: const ValueKey('section-found'), label: 'Сообщения', count: _found!.length),
        if (_found!.isEmpty)
          Padding(
            key: const ValueKey('none'),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Text('Ничего не найдено', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
          )
        else
          for (final r in _found!) _result(t, me, r),
      ],
    ];
  }

  Widget _swipe(Chat chat, Widget row) =>
      !isMobile ? row : SwipeRow(key: ValueKey('swipe-${chat.id}'), actions: () => chatSwipeActions(context, account, chat), child: row);

  // Строка найденного сообщения (renderSearchRow)
  Widget _result(Tokens t, int me, Map<String, dynamic> r) {
    final chatId = (r['chat_id'] as num).toInt();
    final chat = account.findChat(chatId);
    final sender = r['sender_name'] as String? ?? '';
    final senderId = (r['sender_id'] as num?)?.toInt() ?? 0;
    final preview = uiText(13, 400, t.text2, line: 17);
    final bold = preview.copyWith(fontWeight: FontWeight.w700, fontVariations: [FontVariation('wght', t.dark ? 675 : 700)]);
    // Найденное во фрагменте стоит между знаками U+0001 и U+0002
    final spans = <InlineSpan>[TextSpan(text: '$sender: ')];
    var found = '${r['snippet'] ?? ''}';
    // Фрагмент из сообщения бота приходит с тегами; знаки U+0001 и U+0002 остаются на месте
    if (flag(r['sender_is_bot'])) found = bareText(found);
    for (final (i, part) in found.replaceAll('\n', ' ').split('\u0001').indexed) {
      final pieces = i == 0 ? ['', part] : part.split('\u0002');
      if (pieces.first.isNotEmpty) spans.add(TextSpan(text: pieces.first, style: bold));
      spans.add(TextSpan(text: pieces.skip(1).join()));
    }
    return _Row(
      key: ValueKey('found-${r['id']}'),
      id: 'found-${r['id']}',
      onTap: () => _openFound(r),
      avatar: Avatar(size: 48, letters: initials(sender.isEmpty ? '?' : sender), color: avatarColorName(senderId, null)),
      title: chat?.title(me) ?? sender,
      time: _clock((r['sent_at'] as num).toInt()),
      unread: 0,
      preview: Text.rich(TextSpan(style: preview, children: spans), maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling),
    );
  }

  // Что показать в строке темы: кто написал, начало сообщения и время
  ({String sender, String who, String text, String time}) _topicLast(Chat topic) {
    final m = topic.lastMessage;
    var text = m == null ? 'Нет сообщений' : previewText({...m, 'forward_data': null});
    if (text.length > 38) text = '${text.substring(0, 38)}…';
    final deleted = m != null && (flag(m['deleted']));
    final mine = m != null && (m['sender_id'] as num?)?.toInt() == account.userId;
    final sender = m == null || deleted ? '' : '${m['sender_name'] ?? ''}';
    final who = sender.isEmpty && !mine ? '' : (mine ? 'Вы' : sender.split(' ').first);
    return (sender: mine ? 'Вы' : sender, who: deleted || m == null ? '' : who, text: text, time: m == null ? '' : listTime(topic.lastSentAt));
  }

  // Темы комнаты (renderTopicsPanel); [column] — узкие строки рядом с колонкой чатов
  List<Widget> _topics(Tokens t, int room, {required bool column}) {
    final list = account.topics[room] ?? const <Chat>[];
    final me = account.userId;
    final preview = uiText(13, 400, t.text2, line: 17);
    return [
      if (list.isNotEmpty && !column) SectionLabel(key: const ValueKey('section-topics'), label: 'Темы', count: list.length),
      for (final topic in list)
        Builder(key: ValueKey('topic-${topic.id}'), builder: (context) {
          final last = _topicLast(topic);
          if (column) return _columnTopic(t, topic, last);
          return _Row(
            id: topic.id,
            selected: account.conversation?.chatId == topic.id,
            onTap: () => account.openChat(topic.id),
            avatar: ChatAvatar(account: account, chat: topic, myId: me),
            title: topic.title(me),
            time: last.time,
            unread: topic.unread,
            mentions: topic.unreadMentions,
            preview: Line(last.text, preview, prefix: last.who.isEmpty ? null : '${last.who}: ', prefixStyle: preview),
          );
        }),
    ];
  }

  // Узкая строка темы: маленький значок у названия, отправитель и начало сообщения
  Widget _columnTopic(Tokens t, Chat topic, ({String sender, String who, String text, String time}) last) {
    final me = account.userId;
    final unread = topic.unread, mentions = topic.unreadMentions;
    return Hover(
      onTap: () => account.openChat(topic.id),
      builder: (context, hovered) => SizedBox(
        height: 74,
        child: Stack(children: [
          Positioned.fill(top: 1, bottom: 1, child: rowBack(context, id: topic.id, active: account.conversation?.chatId == topic.id)),
          Positioned(left: 8, top: 9, child: ChatAvatar(account: account, chat: topic, myId: me, size: 18, fontSize: 11, dot: false)),
          Positioned(
            left: 34,
            right: 6,
            top: 8,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: 19,
                child: Row(children: [
                  Expanded(child: Line(topic.title(me), uiText(14, 600, t.text, line: 19))),
                  const SizedBox(width: 5),
                  Text(last.time, style: tabular(uiText(11.6, 600, unread > 0 ? t.accentInk : t.muted, line: 15)), textScaler: TextScaler.noScaling),
                ]),
              ),
              // Без отправителя (пустая тема) подпись встаёт сразу под название
              if (last.sender.isNotEmpty) SizedBox(height: 17, child: Line(last.sender, uiText(13, 500, t.text, line: 17))),
              SizedBox(
                height: 22,
                child: Row(children: [
                  Expanded(child: Line(last.text, uiText(13, 400, t.muted, line: 17))),
                  rowBadge(mentions > 0 ? '@' : null),
                  rowBadge(unread > 0 ? (unread > 99 ? '99+' : '$unread') : null),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  // Строка темы под комнатой
  Widget _unfoldedTopic(Tokens t, Chat topic) {
    final me = account.userId;
    final unread = topic.unread, mentions = topic.unreadMentions;
    return Hover(
      key: ValueKey('topic-${topic.id}'),
      onTap: () => account.openChat(topic.id),
      builder: (context, hovered) => SizedBox(
        height: 48,
        child: Stack(children: [
          Positioned.fill(left: 44, top: 1, bottom: 1, child: rowBack(context, id: topic.id, active: account.conversation?.chatId == topic.id)),
          Positioned(left: 52, top: 8, child: ChatAvatar(account: account, chat: topic, myId: me, size: 32, fontSize: 15, dot: false)),
          Positioned(
            left: 94,
            right: 12,
            top: 0,
            bottom: 0,
            child: Row(children: [
              Expanded(child: Line(topic.title(me), uiText(14, 600, t.text, line: 19))),
              const SizedBox(width: 5),
              Text(_topicLast(topic).time, style: tabular(uiText(11.6, 600, unread > 0 ? t.accentInk : t.muted, line: 15)), textScaler: TextScaler.noScaling),
              rowBadge(mentions > 0 ? '@' : null),
              rowBadge(unread > 0 ? (unread > 99 ? '99+' : '$unread') : null),
            ]),
          ),
        ]),
      ),
    );
  }

  // Прокручиваемый список строк с переезжающей плашкой выбора
  Widget _scroll(Tokens t, {Key? key, required Object? selected, required Object view, required List<Widget> rows}) => ScrollGutter(
        key: key,
        builder: (context, gutter) => SingleChildScrollView(
          padding: EdgeInsets.only(left: 8, right: 8 + gutter),
          child: Builder(builder: (context) {
            // В колонке аватарок плашку заменяет полоска у края
            final shown = 1 - ChatColumn.of(context);
            final pill = rowPill(t);
            return SlideSelection(
              selected: selected,
              decoration: shown == 1
                  ? pill
                  : BoxDecoration(color: t.sel.withValues(alpha: t.sel.a * shown), borderRadius: pill.borderRadius),
              // Новый вид (фильтр, папка, поиск) подменяется целиком; внутри одного вида строки переезжают
              child: AnimatedRows(view: view, rows: rows, wrap: (i, child) => CascadeRow(index: i, child: child)),
            );
          }),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final room = account.activeRoom == null ? null : account.chats.where((c) => c.id == account.activeRoom).firstOrNull;
    final tab = widget.nav?.tab ?? SideTab.chats;
    return Padding(
      padding: EdgeInsets.only(right: isMobile ? 0 : 2),
      child: Stack(fit: StackFit.expand, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(t),
        if (tab == SideTab.settings) ...[
          Expanded(child: SettingsList(account: account, nav: widget.nav!)),
        ] else if (tab == SideTab.contacts) ...[
          _field(t, _people, 'Поиск контактов...', (_) => setState(() {}), () => setState(_people.clear)),
          Expanded(
            // Люди разложены по присутствию — список следит и за ним
            child: ListenableBuilder(
              listenable: account.activity,
              builder: (context, _) =>
                  ScrollGutter(builder: (context, gutter) => ListView(padding: EdgeInsets.only(left: 8, right: 8 + gutter), children: _contacts(t))),
            ),
          ),
        ] else ...[
          Expanded(
            child: ListenableBuilder(
              listenable: appearance,
              builder: (context, _) {
                final motion = appearance.topicsMotion;
                return TopicsStage(
                  motion: motion,
                  // «Раскрытие» остаётся в списке чатов: отдельной панели тем у него нет
                  room: motion == TopicsMotion.unfold ? null : room?.id,
                  chatsHead: (column) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _searchField(t, column),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                      child: IgnorePointer(ignoring: column > 0, child: Opacity(opacity: 1 - motionSpan(column, 0, .5), child: _segments(t))),
                    ),
                  ]),
                  chats: _scroll(
                    t,
                    selected: account.conversation?.chatId ?? account.activeRoom,
                    view: (account, _filter, account.folder, account.space, _search.text.trim(), _found == null),
                    rows: _list(t),
                  ),
                  topicsHead: (id) {
                    final shown = account.chats.where((c) => c.id == id).firstOrNull;
                    return shown == null ? const SizedBox.shrink() : _roomHeader(t, shown);
                  },
                  topics: (id) => _scroll(
                    t,
                    selected: account.conversation?.chatId,
                    view: (account, id, motion),
                    rows: _topics(t, id, column: motion == TopicsMotion.column),
                  ),
                );
              },
            ),
          ),
        ],
        _TabBar(tab: tab, onTab: _tab),
        ]),
        // Идущий звонок — над нижней панелью вкладок
        if (account.calls.call != null) Positioned(left: 10, right: 10, bottom: 76, child: CallDock(account: account)),
      ]),
    );
  }

  void _tab(SideTab tab) {
    final nav = widget.nav;
    if (nav == null) return;
    // Уход с чатов закрывает панель тем
    if (tab != SideTab.chats && account.activeRoom != null) account.leaveRoom();
    nav.open(tab);
  }

  // Меню под стрелкой: пока в нём только выход — в нынешнем клиенте он в настройках, они следующей частью этапа 3
  final _menuKey = GlobalKey();

  // Меню под стрелкой: узкий столбец значков с подписями сбоку
  void _menu() {
    final box = _menuKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.localToGlobal(Offset(box.size.width / 2, box.size.height + 6));
    // На телефоне подсказок по наведению нет: то же меню с подписями
    if (isMobile) {
      return showPopupCard(context, Offset(at.dx - 200, at.dy), width: 230, [
        PopupItem(Tokens.of(context).dark ? AppIcon.sun : AppIcon.moonFill, 'Сменить тему', () => appearance.change(theme: Tokens.of(context).dark ? ThemeChoice.light : ThemeChoice.navy)),
        if (account.announcements.allowed) PopupItem(AppIcon.megaphone, 'Отправить объявление', () => announceDialog(context, account)),
        if (account.announcements.callLinksAllowed) PopupItem(AppIcon.video, 'Ссылка на видеозвонок', () => callLinksDialog(context, account)),
      ]);
    }
    showHeadMenu(context, at, [
      HeadItem(AppIcon.sidebarHide, 'Скрыть панель', () => toggleSidebar(account)),
      HeadItem(Tokens.of(context).dark ? AppIcon.sun : AppIcon.moonFill, 'Сменить тему', () => appearance.change(theme: Tokens.of(context).dark ? ThemeChoice.light : ThemeChoice.navy)),
      if (account.announcements.allowed) HeadItem(AppIcon.megaphone, 'Отправить объявление', () => announceDialog(context, account)),
      if (account.announcements.callLinksAllowed) HeadItem(AppIcon.video, 'Ссылка на видеозвонок', () => callLinksDialog(context, account)),
    ]);
  }

  // Шапка 56: название слева, меню и новый чат справа
  Widget _header(Tokens t) => SizedBox(
        height: 56,
        child: Padding(
          padding: EdgeInsets.only(left: widget.onDrawer == null ? 16 : 8, right: 14),
          child: Row(children: [
            if (widget.onDrawer != null) ...[
              IconBtn(key: const ValueKey('drawer'), icon: (_) => MobileDrawer.current(context, account), onTap: widget.onDrawer!),
              const SizedBox(width: 6),
            ],
            Text('ELECTRON', style: uiText(13, 700, t.text, line: 17, spacing: .9), textScaler: TextScaler.noScaling),
            const SizedBox(width: 6),
            Text('MESSENGER', style: uiText(13, 700, t.accentInk, line: 17, spacing: .9), textScaler: TextScaler.noScaling),
            const Spacer(),
            IconBtn(key: _menuKey, icon: (color) => Ic(AppIcon.chevron, size: 16, color: color), onTap: _menu),
            const SizedBox(width: 2),
            // На контактах кнопка добавляет контакт, в остальных вкладках — новый чат
            IconBtn(
                key: const ValueKey('new-chat'),
                icon: (color) => Ic(widget.nav?.tab == SideTab.contacts ? AppIcon.userPlus : AppIcon.plus, size: 16, color: color),
                onTap: () => unawaited(widget.nav?.tab == SideTab.contacts ? addContactDialog(context, account) : newChatDialog(context, account, widget.nav))),
          ]),
        ),
      );

  // Шапка комнаты вместо поиска и фильтра: назад, название и сколько тем
  Widget _roomHeader(Tokens t, Chat room) {
    final n = account.topics[room.id]?.length ?? 0;
    final word = n % 10 == 1 && n % 100 != 11 ? 'тема' : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? 'темы' : 'тем');
    return SizedBox(
      height: 54,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Row(children: [
          Hover(
            key: const ValueKey('room-back'),
            onTap: account.leaveRoom,
            builder: (context, hovered) => Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered ? t.hover : t.surf2, borderRadius: BorderRadius.circular(12)),
              child: Ic(AppIcon.back, size: 17, color: t.text),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2.6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(height: 18.75, child: Line(room.title(account.userId), uiText(15, 700, t.text, line: 19))),
                const SizedBox(height: 1),
                SizedBox(height: 15, child: Line('$n $word', uiText(12, 500, t.text2, line: 15))),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  // Поиск 54; в колонке чатов сжимается в кнопку, которая возвращает список
  Widget _searchField(Tokens t, double column) => _field(t, _search, 'Поиск чатов...', _query, _clearSearch, column: column);

  Widget _field(Tokens t, TextEditingController controller, String placeholder, ValueChanged<String> onChanged, VoidCallback onClear, {double column = 0}) {
    final field = Container(
      height: 40,
      decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
      padding: EdgeInsets.only(left: 15, right: 12 * (1 - column)),
      child: Row(children: [
        Ic(AppIcon.search, size: 14, color: t.text2),
        const SizedBox(width: 8),
        Expanded(
          child: Opacity(
            opacity: 1 - motionSpan(column, 0, .4),
            child: PlainInput(key: ValueKey(placeholder), controller: controller, style: uiText(13, 400, t.text, line: 17), placeholder: placeholder, onChanged: onChanged),
          ),
        ),
        if (controller.text.trim().isNotEmpty && column == 0)
          Hover(
            key: const ValueKey('search-clear'),
            onTap: onClear,
            builder: (context, hovered) => Padding(padding: const EdgeInsets.only(left: 8), child: Ic(AppIcon.close, size: 16, color: hovered ? t.text : t.muted)),
          ),
      ]),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
      child: LayoutBuilder(
        builder: (context, box) => Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: box.maxWidth + (48 - box.maxWidth) * column,
            child: Stack(children: [
              field,
              if (column == 1) Positioned.fill(child: Hover(key: const ValueKey('search-collapsed'), onTap: account.leaveRoom, builder: (context, hovered) => const SizedBox.expand())),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _contacts(Tokens t) {
    final query = _people.text.trim().toLowerCase();
    final space = account.space;
    final groups = byPresence(account, [for (final u in account.pickable) if (personMatches(u, query) && (space == null || account.personInSpace(u, space))) u]);
    if (groups.isEmpty) {
      return [
        if (query.isNotEmpty)
          const SettingsStub(icon: AppIcon.search, title: 'Никого не нашлось', about: 'Проверьте написание имени или логина.')
        else ...[
          const SettingsStub(
              icon: AppIcon.csUser,
              title: 'Контактов пока нет',
              about: 'В вашем пространстве больше никого нет. Человека из другого пространства можно добавить по логину.'),
          Center(child: SettingsButton('Добавить контакт', kind: ButtonKind.solid, onTap: () => unawaited(addContactDialog(context, account)))),
        ],
      ];
    }
    return [
      for (final (label, people) in groups) ...[
        SectionLabel(label: label, count: people.length),
        for (final u in people)
          PersonRow(
            key: ValueKey('person-${u['id']}'),
            account: account,
            person: u,
            onTap: () => unawaited(chatKindDialog(context, account, (u['id'] as num).toInt(), widget.nav)),
            onAvatar: () => unawaited(profileDialog(context, account, (u['id'] as num).toInt(), widget.nav)),
            onMenu: (at) => showContactMenu(context, account, u, at, widget.nav),
          ),
      ],
    ];
  }

  Widget _segments(Tokens t) => Container(
        height: 34,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
        child: SlideSelection(
          selected: _filter,
          decoration: BoxDecoration(color: t.dark ? const Color(0xFF2D353F) : t.sideBg, borderRadius: BorderRadius.circular(11), boxShadow: t.segmentShadow),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, f) in ChatFilter.values.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: Hover(
                onTap: () {
                  setState(() => _filter = f);
                  account.listFilter = f.name;
                },
                builder: (context, hovered) => SlideTarget(
                  id: f,
                  child: Center(
                    child: Text(f.label, style: uiText(12.5, 600, f == _filter || hovered ? t.text : t.text2, line: 15), textScaler: TextScaler.noScaling),
                  ),
                ),
              ),
            ),
          ],
        ]),
        ),
      );
}

String _clock(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Строка темы и найденного сообщения: та же раскладка, что у строки чата.
class _Row extends StatelessWidget {
  const _Row(
      {super.key, required this.id, required this.onTap, required this.avatar, required this.title, required this.time, required this.preview, required this.unread, this.mentions = 0, this.selected = false});

  final Object id;

  final VoidCallback onTap;
  final Widget avatar, preview;
  final String title, time;
  final int unread, mentions;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => SizedBox(
        height: 66,
        child: Stack(children: [
          Positioned.fill(top: 1, bottom: 1, child: rowBack(context, id: id, active: selected)),
          Positioned(left: 12, top: 9, child: avatar),
          Positioned(
            left: 72,
            right: 12,
            top: 0,
            bottom: 0,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 19,
                child: Row(children: [
                  Expanded(child: Line(title, uiText(14.5, 600, t.text, line: 19))),
                  const SizedBox(width: 5),
                  Text(time, style: tabular(uiText(11.6, 600, unread > 0 ? t.accentInk : t.muted, line: 15)), textScaler: TextScaler.noScaling),
                ]),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: unread > 0 ? 22 : 19,
                child: Row(children: [
                  Expanded(child: Align(alignment: Alignment.centerLeft, child: Transform.translate(offset: const Offset(0, 1), child: preview))),
                  rowBadge(mentions > 0 ? '@' : null),
                  rowBadge(unread > 0 ? (unread > 99 ? '99+' : '$unread') : null),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Подпись раздела списка с числом строк.
class SectionLabel extends StatelessWidget {
  const SectionLabel({super.key, required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final column = ChatColumn.of(context);
    // В колонке аватарок подписи нет: строки смыкаются
    return SizedBox(
      height: 31 * (1 - column),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 31,
          maxHeight: 31,
          child: Opacity(
            opacity: 1 - motionSpan(column, 0, .5),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(children: [
                Text(label.toUpperCase(), style: uiText(11.5, 600, t.muted, line: 15, spacing: .4), textScaler: TextScaler.noScaling),
                const Spacer(),
                Text('$count',
                    style: tabular(uiText(11.5, 500, t.muted.withValues(alpha: t.muted.a * .8), line: 15, spacing: .4)), textScaler: TextScaler.noScaling),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Нижние вкладки.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.tab, required this.onTab});

  final SideTab tab;
  final ValueChanged<SideTab> onTab;

  // Красная точка: вышло обновление (#update-badge)
  Widget _badged(Widget icon) => ListenableBuilder(
        listenable: Updater.current ?? const AlwaysStoppedAnimation(0),
        builder: (context, _) => Stack(clipBehavior: Clip.none, children: [
          icon,
          if (Updater.current?.badge == true)
            const Positioned(left: 20, top: -1.5, child: SizedBox(width: 7, height: 7, child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle)))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget item(SideTab value, AppIcon icon, String label) => Expanded(
          child: Hover(
            key: ValueKey('tab-${value.name}'),
            onTap: () => onTab(value),
            builder: (context, hovered) {
              final color = value == tab ? t.accentInk : (hovered ? t.text : t.muted);
              return SizedBox(
                height: 52,
                child: Column(children: [
                  const SizedBox(height: 6),
                  if (value == SideTab.settings) _badged(Ic(icon.solid, size: 24, color: color)) else Ic(icon.solid, size: 24, color: color),
                  const SizedBox(height: 2),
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
        item(SideTab.chats, AppIcon.bubble, 'Чаты'),
        item(SideTab.contacts, AppIcon.people, 'Контакты'),
        item(SideTab.settings, AppIcon.settings, 'Настройки'),
      ]),
    );
  }
}
