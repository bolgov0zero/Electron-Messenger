// Открытый чат: шапка, лента и поле ввода поверх неё (.chat-main).
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/conversation.dart';
import '../core/markup.dart';
import '../core/models.dart';
import 'chat_row.dart' show ChatAvatar;
import 'composer.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'message_view.dart';

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.account, required this.chat, required this.conversation});

  final AccountSession account;
  final Chat chat;
  final Conversation conversation;

  @override
  State<ChatView> createState() => _ChatViewState();
}

/// Элемент ленты: плашка или сообщение.
class _Entry {
  _Entry(this.widget, {this.message});

  final Widget widget;
  final Message? message;
}

class _ChatViewState extends State<ChatView> {
  static const _topPad = 88.0, _headerHeight = 68.0;

  final _scroll = ScrollController();
  final _composerKey = GlobalKey();
  final _viewportKey = GlobalKey();
  final _rows = <int, GlobalKey>{};
  final _center = GlobalKey();

  var _composerHeight = 72.0;
  var _positioned = false;
  var _atBottom = true;
  var _scrollable = false;
  /// Сообщение, с которого начинается «нижняя» часть ленты: всё старше растёт вверх и не сдвигает вид.
  int? _split;
  var _frameQueued = false;

  Conversation get conversation => widget.conversation;
  AccountSession get account => widget.account;

  @override
  void initState() {
    super.initState();
    conversation.addListener(_update);
    _scroll.addListener(_scrolled);
    _afterFrame();
  }

  @override
  void dispose() {
    conversation.removeListener(_update);
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    setState(() {});
    _afterFrame();
  }

  void _scrolled() {
    if (!_scroll.hasClients || !_positioned) return;
    final p = _scroll.position;
    final atBottom = p.maxScrollExtent - p.pixels < 80;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    // Подгрузка заранее, за два экрана до края (feedEdge)
    if (p.pixels - p.minScrollExtent < 1400) conversation.loadOlder();
    if (p.maxScrollExtent - p.pixels < 1400) conversation.loadNewer();
    _markVisible();
  }

  void _afterFrame() {
    if (_frameQueued) return;
    _frameQueued = true;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _frameQueued = false;
      if (!mounted || !_scroll.hasClients || conversation.loading) return;
      final p = _scroll.position;
      final composer = _composerKey.currentContext?.size?.height ?? 72;
      final scrollable = p.maxScrollExtent - p.minScrollExtent > 1;
      if (composer != _composerHeight || scrollable != _scrollable) {
        setState(() {
          _composerHeight = composer;
          _scrollable = scrollable;
        });
        return _afterFrame();
      }
      if (!_positioned) {
        // Открытие: на первом непрочитанном, иначе в самом низу
        _scroll.jumpTo(conversation.firstUnreadId != null ? 0.0.clamp(p.minScrollExtent, p.maxScrollExtent) : p.maxScrollExtent);
        _positioned = true;
        _atBottom = p.maxScrollExtent - p.pixels < 80;
        setState(() {});
        _afterFrame();
      } else if (_atBottom && p.pixels != p.maxScrollExtent) {
        // Длина списка сначала лишь оценка: после прыжка проверяем ещё раз
        _scroll.jumpTo(p.maxScrollExtent);
        _afterFrame();
      }
      _markVisible();
    });
  }

  // «Прочитано» — до последнего сообщения, которое видно целиком над полем ввода
  void _markVisible() {
    final viewport = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return;
    final limit = viewport.localToGlobal(Offset(0, viewport.size.height - _composerHeight)).dy;
    for (final message in conversation.messages.reversed) {
      final box = _rows[message.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset(0, box.size.height)).dy <= limit + 8) {
        conversation.markRead(message.id);
        return;
      }
    }
  }

  List<_Entry> _entries() {
    final group = widget.chat.type != 'direct';
    final myId = account.userId;
    final entries = <_Entry>[];
    final pending = {
      for (final p in conversation.pending)
        p: Message({'id': -p.createdAt, 'chat_id': p.chatId, 'sender_id': myId, 'sender_name': account.session!.displayName, 'text': p.text, 'sent_at': p.createdAt}),
    };
    final all = [...conversation.messages, ...pending.values];
    Message? previous;
    for (var i = 0; i < all.length; i++) {
      final m = all[i];
      if (previous == null || !m.sameDay(previous)) {
        entries.add(_Entry(DividerPill(dayLabel(m.time), first: entries.isEmpty)));
        previous = null;
      }
      if (m.id == conversation.firstUnreadId) {
        entries.add(_Entry(const DividerPill('Непрочитанные сообщения', unread: true), message: m));
        previous = null;
      }
      final first = !m.follows(previous);
      final tail = i + 1 >= all.length || !all[i + 1].follows(m);
      final waiting = i >= conversation.messages.length ? pending.keys.elementAt(i - conversation.messages.length) : null;
      final Widget row = m.system
          ? SystemNote(m)
          : MessageRow(
              account: account,
              message: m,
              mine: m.senderId == myId,
              first: first,
              tail: tail,
              group: group,
              pending: waiting,
            );
      entries.add(_Entry(
        KeyedSubtree(key: waiting == null ? _rows.putIfAbsent(m.id, GlobalKey.new) : ValueKey(waiting.clientId), child: row),
        message: m,
      ));
      previous = m;
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final entries = _entries();
    if (!conversation.loading) _split ??= conversation.firstUnreadId ?? conversation.messages.firstOrNull?.id;
    var split = 0;
    final splitAt = _split;
    if (splitAt != null) {
      final found = entries.indexWhere((e) => e.message != null && e.message!.id >= splitAt);
      if (found > 0) split = entries[found - 1].message == null && found == 1 ? 0 : found;
    }
    final older = entries.sublist(0, split);
    final newer = entries.sublist(split);
    // Справа, когда есть что прокручивать, клиент на Electron держит место под полосу прокрутки
    final side = EdgeInsets.only(left: 28, right: _scrollable ? 33 : 28);
    Widget item(_Entry e) => Padding(padding: const EdgeInsets.only(bottom: 4), child: e.widget);

    return ColoredBox(
      color: t.chatBg,
      child: Stack(children: [
        Positioned.fill(
          key: _viewportKey,
          child: NotificationListener<ScrollMetricsNotification>(
            // Высота ленты изменилась (досчитались строки, загрузилась картинка) — внизу остаёмся внизу
            onNotification: (_) {
              _afterFrame();
              return false;
            },
            child: LayoutBuilder(
            builder: (context, constraints) => CustomScrollView(
              controller: _scroll,
              center: _center,
              anchor: (_topPad / constraints.maxHeight).clamp(0, 1),
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: _topPad)),
                SliverPadding(
                  padding: side,
                  sliver: SliverList.builder(itemCount: older.length, itemBuilder: (context, i) => item(older[older.length - 1 - i])),
                ),
                SliverPadding(
                  key: _center,
                  // у нижнего элемента свой промежуток в 4 точки уже есть
                  padding: side.copyWith(bottom: _composerHeight + 28 - 4),
                  sliver: SliverList.builder(itemCount: newer.length, itemBuilder: (context, i) => item(newer[i])),
                ),
              ],
            ),
            ),
          ),
        ),
        if (conversation.loading) const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
        if (!conversation.loading && entries.isEmpty)
          Center(
            child: Text(conversation.error ?? 'Нет сообщений', style: uiText(13.5, 400, t.text2, line: 18), textScaler: TextScaler.noScaling),
          ),
        Positioned(left: 0, right: 0, top: 0, height: _headerHeight, child: _Header(account: account, chat: widget.chat)),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _afterFrame();
              return true;
            },
            child: SizeChangedLayoutNotifier(
              child: KeyedSubtree(key: _composerKey, child: Composer(account: account, chatId: widget.chat.id)),
            ),
          ),
        ),
        _Typing(account: account, chat: widget.chat, bottom: _composerHeight - 8),
        if (!_atBottom && _positioned)
          Positioned(
            right: 14,
            bottom: _composerHeight + 14,
            child: Hover(
              onTap: () => _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
              builder: (context, hovered) => Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.panelShadow),
                child: Ic(AppIcon.down, size: 18, color: hovered ? t.text : t.text2),
              ),
            ),
          ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.account, required this.chat});

  final AccountSession account;
  final Chat chat;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final me = account.userId;
    final sub = uiText(12.5, 400, t.text2, line: 15);
    final typing = account.typing[chat.id]?.keys.toList();
    final Widget subtitle;
    if (typing != null) {
      subtitle = Text(typingLabel(typing, withName: chat.type != 'direct'), style: sub.copyWith(color: t.accentInk), textScaler: TextScaler.noScaling);
    } else if (chat.type != 'direct') {
      final online = account.online[chat.id];
      subtitle = Row(mainAxisSize: MainAxisSize.min, children: [
        if (online != null) ...[
          Container(width: 7, height: 7, decoration: BoxDecoration(color: t.online, shape: BoxShape.circle)),
          const SizedBox(width: 6),
        ],
        Text(online != null ? 'в сети ${online.online} из ${online.total}' : membersLabel(chat.members.length),
            style: sub, textScaler: TextScaler.noScaling),
      ]);
    } else {
      final peerId = (chat.peer(me)?['id'] as num?)?.toInt();
      final status = account.presence[peerId];
      final text = chat.system
          ? ''
          : account.presence.isNotEmpty && status == null
              ? 'Был давно'
              : status == 'online'
                  ? 'Онлайн'
                  : status == 'away'
                      ? 'Отошёл'
                      : lastSeenText(account.lastSeen[peerId]);
      subtitle = Text(text, style: sub, textScaler: TextScaler.noScaling);
    }
    Widget action(AppIcon icon) => IconBtn(icon: (color) => Ic(icon, size: 18, color: color), onTap: () {});
    return DecoratedBox(
      decoration: BoxDecoration(color: t.sideBg, boxShadow: t.headerShadow),
      child: Padding(
        padding: const EdgeInsets.only(left: 17, right: 14),
        child: Row(children: [
          Padding(padding: const EdgeInsets.only(top: 0), child: ChatAvatar(account: account, chat: chat, myId: me, size: 44, fontSize: 15)),
          const SizedBox(width: 24),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(chat.title(me), maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(16, 700, t.text, line: 21), textScaler: TextScaler.noScaling),
              // в браузере подпись стоит на точку ниже
              Transform.translate(offset: const Offset(0, 1), child: SizedBox(height: 15, child: subtitle)),
            ]),
          ),
          action(AppIcon.video),
          const SizedBox(width: 2),
          action(AppIcon.search),
          const SizedBox(width: 2),
          action(AppIcon.more),
        ]),
      ),
    );
  }
}

/// «… печатает» плашкой над полем ввода.
class _Typing extends StatelessWidget {
  const _Typing({required this.account, required this.chat, required this.bottom});

  final AccountSession account;
  final Chat chat;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final names = account.typing[chat.id]?.keys.toList();
    if (names == null) return const SizedBox.shrink();
    return Positioned(
      left: 18,
      bottom: bottom + 8,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: t.chip, borderRadius: BorderRadius.circular(10)),
        child: Center(
          widthFactor: 1,
          child: Text(typingLabel(names, withName: true), style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
        ),
      ),
    );
  }
}
