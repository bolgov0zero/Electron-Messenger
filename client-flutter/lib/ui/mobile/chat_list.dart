// «Чаты» и темы комнаты на телефоне: крупный заголовок, поиск и фильтр под ним, строки как в «Сообщениях» iOS.
// Что и в каком порядке показывать — то же, что в боковой панели компьютера (sidebar.dart).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/flag.dart';
import '../../core/format.dart';
import '../../core/markup.dart';
import '../../core/models.dart';
import '../chat_menu.dart';
import '../chat_row.dart';
import '../contacts.dart' show naturalCompare;
import '../design/avatar.dart';
import '../design/emoji.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../folders.dart';
import '../nav.dart';
import '../people_dialogs.dart';
import '../sidebar.dart' show ChatFilter;
import 'glass.dart';
import 'ios.dart';
import 'large_title.dart';
import 'swipe_row.dart';

/// Заголовок раздела списка.
Widget listHeader(BuildContext context, String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(label, style: uiText(13, 600, Tokens.of(context).muted, line: 16), textScaler: TextScaler.noScaling),
    );

/// Строка списка: аватарка, название, до двух строк подписи, время и счётчики. Черта — от текста.
class ListRow extends StatelessWidget {
  const ListRow({super.key, required this.avatar, required this.title, required this.subtitle, this.time = '', this.unread = 0, this.mention = false, this.icons = const [], this.onTap, this.chevron = false, this.selected = false, this.last = false, this.height = 76, this.avatarSize = 56});

  final Widget avatar, subtitle;
  final String title, time;
  final int unread;
  final bool mention, chevron, selected, last;
  final List<Widget> icons;
  final VoidCallback? onTap;
  final double height, avatarSize;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Press(
      onTap: onTap,
      color: selected ? t.sel : null,
      child: SizedBox(
        height: height,
        child: Row(children: [
          const SizedBox(width: 16),
          avatar,
          const SizedBox(width: 12),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: t.line, width: .5))),
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Line(title, uiText(17, 600, t.text, line: 22))),
                    for (final icon in icons) Padding(padding: const EdgeInsets.only(left: 5), child: icon),
                    if (time.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(time, style: tabular(uiText(15, 400, unread > 0 ? t.accentInk : t.muted, line: 20)), textScaler: TextScaler.noScaling),
                    ],
                    if (chevron) ...[const SizedBox(width: 6), Ic(AppIcon.next, size: 14, color: t.muted)],
                  ]),
                  const SizedBox(height: 3),
                  Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                    Expanded(child: subtitle),
                    if (mention) const Padding(padding: EdgeInsets.only(left: 8), child: UnreadBadge(label: '@')),
                    if (unread > 0) Padding(padding: const EdgeInsets.only(left: 8), child: UnreadBadge(label: unread > 99 ? '99+' : '$unread')),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key, required this.account, required this.nav, required this.onDrawer});

  final AccountSession account;
  final Nav nav;
  final VoidCallback onDrawer;

  @override
  State<ChatListScreen> createState() => ChatListScreenState();
}

class ChatListScreenState extends State<ChatListScreen> {
  late var _filter = ChatFilter.values.asNameMap()[account.listFilter] ?? ChatFilter.all;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _searchTimer;
  List<Map<String, dynamic>>? _found;

  AccountSession get account => widget.account;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Нажали на уже открытую вкладку — к началу списка.
  void scrollToTop() {
    if (_scroll.hasClients) unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic));
  }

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
      if (mounted && _search.text.trim() == query) setState(() => _found = found ?? const []);
    });
  }

  void _openFound(Map<String, dynamic> result) {
    hideKeyboard();
    final chatId = (result['chat_id'] as num).toInt(), id = (result['id'] as num).toInt();
    account.openFromAlert(chatId);
    unawaited(account.conversation?.jumpToMessage(id) ?? Future<void>.value());
  }

  bool _pass(Chat c) {
    if (_filter == ChatFilter.all) return true;
    if (_filter == ChatFilter.unread) {
      final n = account.unreadOf(c);
      return n.unread + n.mentions > 0;
    }
    return c.type == (_filter == ChatFilter.direct ? 'direct' : 'group');
  }

  /// Название вкладки: выбранная папка или пространство.
  String get _title {
    final folder = account.folderById(account.folder);
    if (folder != null) return '${folder['name']}';
    final space = account.spaces.where((s) => (s['id'] as num).toInt() == account.space).firstOrNull;
    return space == null ? 'Чаты' : '${space['name']}';
  }

  Widget _chat(Chat c, {required bool last}) => ChatListRow(key: ValueKey('chat-${c.id}'), account: account, chat: c, last: last);

  Widget _foundRow(Tokens t, Map<String, dynamic> r, {required bool last}) {
    final chat = account.findChat((r['chat_id'] as num).toInt());
    final sender = r['sender_name'] as String? ?? '';
    var text = '${r['snippet'] ?? ''}'.replaceAll('\u0001', '').replaceAll('\u0002', '').replaceAll('\n', ' ');
    if (flag(r['sender_is_bot'])) text = bareText(text);
    return ListRow(
      avatar: Avatar(size: 48, letters: initials(sender.isEmpty ? '?' : sender), color: avatarColorName((r['sender_id'] as num?)?.toInt() ?? 0, null)),
      title: chat?.title(account.userId) ?? sender,
      time: listTime((r['sent_at'] as num).toInt()),
      last: last,
      onTap: () => _openFound(r),
      subtitle: Text('$sender: $text', maxLines: 2, overflow: TextOverflow.ellipsis, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final t = Tokens.of(context);
          final me = account.userId;
          final query = _search.text.trim().toLowerCase();
          final searching = query.isNotEmpty || _found != null;
          final folder = account.folderById(account.folder);
          final inFolder = folder == null ? null : account.folderChats(folder).toSet();
          final chats = [
            for (final c in account.chats)
              if (c.title(me).toLowerCase().contains(query) && (searching || ((inFolder?.contains(c.id) ?? true) && account.chatInSpace(c, account.space) && _pass(c)))) c
          ];
          final rooms = [for (final c in chats) if (c.type == 'room') c]..sort((a, b) => naturalCompare(a.title(me), b.title(me)));
          final rest = [for (final c in chats) if (c.type != 'room') c]..sort((a, b) => b.lastSentAt - a.lastSentAt);
          final sections = [
            ('Комнаты', rooms),
            ('Закреплённые', [for (final c in rest) if (c.pinned) c]),
            (rooms.isEmpty && rest.every((c) => !c.pinned) ? '' : 'Чаты', [for (final c in rest) if (!c.pinned) c]),
          ];
          final items = <Widget Function()>[
            for (final (label, group) in sections)
              if (group.isNotEmpty) ...[
                if (label.isNotEmpty) () => listHeader(context, label),
                for (final (i, c) in group.indexed) () => _chat(c, last: i == group.length - 1),
              ],
            if (_found != null) ...[
              () => listHeader(context, 'Сообщения'),
              for (final (i, r) in _found!.indexed) () => _foundRow(t, r, last: i == _found!.length - 1),
            ],
          ];
          return NotificationListener<ScrollStartNotification>(
            onNotification: (_) {
              SwipeRow.closeAll();
              return false;
            },
            child: LargeTitlePage(
              title: _title,
              controller: _scroll,
              onRefresh: account.loadChats,
              leading: NavButton(AppIcon.folder,
                  onTap: widget.onDrawer,
                  symbol: MobileDrawer.face(context, account).symbol,
                  title: MobileDrawer.face(context, account).title,
                  color: MobileDrawer.face(context, account).color,
                  child: MobileDrawer.current(context, account)),
              trailing: NavButton(AppIcon.edit, onTap: () => unawaited(newChatDialog(context, account, widget.nav))),
              top: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: iosSearch(context, _search, onChanged: _query, onClear: () {
                  _search.clear();
                  _query('');
                }),
              ),
              pinned: searching
                  ? null
                  : Segments<ChatFilter>(
                      items: [for (final f in ChatFilter.values) (f, f.label)],
                      value: _filter,
                      onChanged: (f) {
                        setState(() => _filter = f);
                        account.listFilter = f.name;
                      },
                    ),
              slivers: [
                if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Text(searching ? 'Ничего не найдено' : _filter.empty, style: uiText(17, 400, t.muted, line: 22), textScaler: TextScaler.noScaling),
                    ),
                  )
                else
                  SliverList.builder(itemCount: items.length, itemBuilder: (context, i) => items[i]()),
                // Под нижней панелью вкладок
                SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 12)),
              ],
            ),
          );
        },
      );
}

/// Строка чата или темы: всё то же, что в списке на компьютере — черновик, «печатает», галочки.
class ChatListRow extends StatelessWidget {
  const ChatListRow({super.key, required this.account, required this.chat, this.last = false, this.topic = false});

  final AccountSession account;
  final Chat chat;
  final bool last, topic;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final me = account.userId;
    final message = chat.lastMessage;
    final (:unread, :mentions) = account.unreadOf(chat);
    final mine = message != null && !flag(message['deleted']) && (message['sender_id'] as num?)?.toInt() == me;
    final status = mine && message['undelivered'] == null ? message['status'] : null;
    final style = uiText(15, 400, t.muted, line: 20);
    final draft = account.drafts[chat.id];
    Widget two(InlineSpan span) => Text.rich(span, maxLines: 2, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling);
    final subtitle = ListenableBuilder(
      listenable: account.activity,
      builder: (context, _) {
        final typing = account.typing[chat.id]?.keys.toList();
        if (typing != null) {
          return two(TextSpan(text: typingLabel(typing, withName: chat.type != 'direct', voice: account.typingVoice[chat.id] ?? const {}), style: style.copyWith(color: t.accentInk)));
        }
        if (draft != null && !chat.secret) return two(TextSpan(children: [TextSpan(text: 'Черновик: ', style: style.copyWith(color: t.danger)), TextSpan(text: draft, style: style)]));
        if (chat.secret) return two(TextSpan(text: 'Скрытый чат', style: style.copyWith(color: t.accentInk)));
        var who = '';
        if (mine) who = 'Вы: ';
        if (topic && !mine && message != null && !flag(message['deleted'])) who = '${'${message['sender_name'] ?? ''}'.split(' ').first}: ';
        return two(TextSpan(style: style, text: message == null ? 'Нет сообщений' : '$who${previewText(message)}'));
      },
    );
    final row = ListRow(
      avatar: ChatAvatar(account: account, chat: chat, myId: me, size: topic ? 48 : 56, fontSize: 19),
      title: chat.title(me),
      subtitle: subtitle,
      time: message == null ? '' : listTime(chat.lastSentAt),
      unread: unread,
      mention: mentions > 0,
      last: last,
      chevron: chat.hasTopics,
      icons: [
        if (chat.pinned) Ic(AppIcon.pin, size: 13, color: t.muted),
        if (chat.muted) Ic(AppIcon.bellOff, size: 13, color: t.muted),
        if (account.calls.groups.containsKey(chat.id)) const Ic(AppIcon.phone, size: 14, color: Color(0xFF34C759)),
        if (status is Map) Ticks(status: status.cast<String, dynamic>()),
      ],
      onTap: () {
        hideKeyboard();
        SwipeRow.closeAll();
        if (chat.hasTopics) return account.openRoom(chat.id);
        if (!topic) account.activeRoom = null;
        account.openChat(chat.id);
      },
    );
    final held = GestureDetector(
      onLongPress: () {
        bump();
        showChatMenu(context, account, chat, Offset.zero);
      },
      child: row,
    );
    return topic ? held : SwipeRow(actions: () => chatSwipeActions(context, account, chat), child: held);
  }
}

/// Темы комнаты — отдельным экраном поверх списка чатов.
class TopicsScreen extends StatelessWidget {
  const TopicsScreen({super.key, required this.account, required this.room});

  final AccountSession account;
  final int room;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final t = Tokens.of(context);
          final chat = account.findChat(room);
          final topics = account.topics[room] ?? const <Chat>[];
          return Material(
            color: t.sideBg,
            child: LargeTitlePage(
              title: chat?.title(account.userId) ?? 'Темы',
              onRefresh: () => account.loadTopics(room),
              leading: NavButton(AppIcon.back, size: 24, onTap: () => unawaited(Navigator.of(context).maybePop())),
              trailing: chat == null ? null : NavButton(AppIcon.people, onTap: () => unawaited(groupDialog(context, account, room, null))),
              slivers: [
                SliverList.builder(
                  itemCount: topics.length,
                  itemBuilder: (context, i) => ChatListRow(key: ValueKey('topic-${topics[i].id}'), account: account, chat: topics[i], topic: true, last: i == topics.length - 1),
                ),
                SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 12)),
              ],
            ),
          );
        },
      );
}
