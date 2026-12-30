// Открытый чат: шапка, лента и поле ввода поверх неё (.chat-main), меню сообщения, закреплённые, переход
// к сообщению и плавающая дата.
import 'mobile/glass.dart';
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/appearance.dart';
import '../core/attachment.dart';
import '../core/audio.dart';
import '../core/conversation.dart';
import '../core/flag.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/models.dart';
import '../core/uploads.dart';
import '../platform/open_url.dart';
import '../smoke.dart';
import 'attachments.dart' show attImage;
import 'call_note.dart';
import 'call_ui.dart';
import 'chat_row.dart' show ChatAvatar;
import 'chat_menu.dart';
import 'composer.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/motion.dart';
import 'design/tokens.dart';
import 'chat_states.dart';
import 'dialogs.dart';
import 'message_menu.dart';
import 'message_view.dart';
import 'people_dialogs.dart';
import 'pin_bar.dart';
import 'search_bar.dart';
import 'secret_ui.dart';
import 'viewer.dart';

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.account, required this.chat, required this.conversation});

  /// Боковая панель смайлов.

  final AccountSession account;
  final Chat chat;
  final Conversation conversation;

  @override
  State<ChatView> createState() => _ChatViewState();
}

/// Элемент ленты: плашка или сообщение.
class _Entry {
  _Entry(this.widget, {this.message, this.day, this.divider = false});

  final Widget widget;
  final Message? message;
  final DateTime? day;
  /// Плашка даты (не сообщение).
  final bool divider;
}

class _ChatViewState extends State<ChatView> {
  // На телефоне шапка ниже — как панель навигации iOS
  static final _topPad = isMobile ? 64.0 : 88.0, _headerHeight = isMobile ? 52.0 : 68.0, _stuckTop = isMobile ? 76.0 : 96.0;

  final _scroll = ScrollController();
  final _composerKey = GlobalKey();
  final _viewportKey = GlobalKey();
  final _rows = <int, GlobalKey>{};
  final _center = GlobalKey();

  var _composerHeight = 72.0;
  var _positioned = false;
  var _atBottom = true;
  /// Конец ленты и высота окна в прошлый раз: вниз возвращаем, только когда они изменились.
  (double, double)? _pinned;
  /// Ушли от конца дальше 300 точек — показывается кнопка «вниз».
  var _farFromBottom = false;
  var _scrollable = false;
  /// Сообщение, с которого начинается «нижняя» часть ленты: всё старше растёт вверх и не сдвигает вид.
  int? _split;
  var _frameQueued = false;
  final _composer = GlobalKey<ComposerState>();
  // «Печатает» живёт в поле ввода; шапка пишет его, только когда там негде
  final _typingElsewhere = ValueNotifier(false);
  final _banner = GlobalKey<SecretBannerState>();

  // Поиск по чату
  var _searching = false;
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode();
  List<int> _matches = const [];
  var _match = -1;
  var _searchBusy = false;
  Timer? _searchTimer;

  Timer? _trimTimer;
  /// «Был в сети 5 мин. назад» в шапке не должно замирать.
  late final Timer _seenTimer;

  final _bubbles = <int, GlobalKey>{};
  final _days = <DateTime, GlobalKey>{};
  List<_Entry> _list = const [];
  // Что нужно, чтобы нарисовать копию сообщения под меню
  final _series = <int, ({Message message, bool first, bool tail})>{};
  /// Раскрытые серии звонков: номера их записей.
  final _openCalls = <int>{};

  OverlayEntry? _menu;
  final _menuKey = GlobalKey<MessageMenuState>();
  int? _menuFor;

  var _jumpSeen = 0;
  int? _highlighted;
  Timer? _highlightTimer;

  // Плавающая дата: какой день прилип, где стоит и видна ли (гаснет через полторы секунды покоя)
  DateTime? _stuckDay;
  var _stuckAt = _stuckTop;
  var _stuckShown = false;
  Timer? _stuckIdle;

  Conversation get conversation => widget.conversation;
  AccountSession get account => widget.account;

  @override
  void initState() {
    super.initState();
    _seenTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    conversation.addListener(_update);
    _scroll.addListener(_scrolled);
    HardwareKeyboard.instance.addHandler(_escape);
    if (smokeEnabled) smokeCommand.addListener(_smoke);
    _afterFrame();
  }

  @override
  void dispose() {
    _seenTimer.cancel();
    conversation.removeListener(_update);
    HardwareKeyboard.instance.removeHandler(_escape);
    if (smokeEnabled) smokeCommand.removeListener(_smoke);
    _removeMenu();
    _highlightTimer?.cancel();
    _typingElsewhere.dispose();
    _stuckIdle?.cancel();
    _searchTimer?.cancel();
    _trimTimer?.cancel();
    _searchText.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    // Лента перечитывается целиком (вернулись к последним): встаём заново
    if (conversation.loading) {
      _positioned = false;
      _split = null;
      _atBottom = true;
    }
    if (conversation.jumpSerial != _jumpSeen) {
      _jumpSeen = conversation.jumpSerial;
      _jump(conversation.jumpId!);
    }
    // Сообщение под меню удалили — меню больше ни к чему
    if (_menuFor != null && conversation.messages.any((m) => m.id == _menuFor && m.deleted)) _menuKey.currentState?.close();
    setState(() {});
    _afterFrame();
  }

  // Escape разбирает открытое по одному уровню: меню, правка, сам чат
  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape || !(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    // Переписка другой учётной записи не на экране
    if (!Visibility.of(context)) return false;
    if (_menu != null) {
      _menuKey.currentState?.close();
    } else if (_composer.currentState?.escape() ?? false) {
      // закрыли подсказку или панель смайлов
    } else if (_searching) {
      _closeSearch();
    } else if (conversation.editing != null) {
      conversation.cancelEditing();
    } else {
      account.closeChat();
    }
    return true;
  }

  // Действие, заказанное проверкой без человека (CHAT_SMOKE_DO)
  void _smoke() {
    final parts = (smokeCommand.value ?? '').split(':');
    final composer = _composer.currentState;
    const article = 'https://example.com/article';
    switch (parts.first) {
      // Секретный чат: поле кода, ввод кода, выдача доступа, список устройств
      case 'sccode':
        return _banner.currentState?.open();
      case 'redeem':
        unawaited(account.secrets.redeem(widget.chat.id, parts.last));
        return;
      case 'grant':
        unawaited(grantSecretAccess(context, account, widget.chat.id));
        return;
      case 'scnew':
        unawaited(account.secrets.create(int.parse(parts.last)).then((r) async {
          debugPrint('SMOKE создан секретный чат: ${r.chatId ?? r.error}');
          if (r.chatId == null) return;
          await account.loadChats();
          account.openChat(r.chatId!);
        }));
        return;
      case 'scforget':
        unawaited(account.forgetSecret(widget.chat.id));
        return;
      case 'devices':
        unawaited(secretDevicesDialog(context, account, widget.chat.id));
        return;
      case 'pop':
        return composer?.smokePopup();
      case 'mention':
        return composer?.insert('@');
      case 'fmtlink':
        composer?.smokeFormat('fmtlink');
        return composer?.smokeLink({
          'url': article,
          'title': 'Как мы переписывали клиент и что из этого вышло',
          'site': 'example.com',
          'image': '/lp/a1b2c3d4e5f60718293a4b5c6d7e8f90.jpg',
        }, 'Просто **жирный** текст\nвторая строка с ||секретом|| и $article ');
      case 'upmenu' || 'upmenuon' || 'fmtbar' || 'fmttext' || 'fmtprev' || 'fmtempty' || 'fmtplain' || 'fmtstate' || 'fmtspell' || 'inmenu':
        return composer?.smokeFormat(parts.first);
      case 'search':
        _toggleSearch();
        _searchText.text = parts.last;
        return _search(parts.last);
      case 'linkask':
        return unawaited(_openLink(article));
      case 'lprev':
        return composer?.smokeLink({
          'url': article,
          'title': 'Как мы переписывали клиент и что из этого вышло',
          'site': 'example.com',
          'image': '/lp/a1b2c3d4e5f60718293a4b5c6d7e8f90.jpg',
        }, '$article ');
      case 'hover':
        return GestureBinding.instance.handlePointerEvent(PointerHoverEvent(
            kind: PointerDeviceKind.mouse, position: Offset(double.parse(parts[1]), double.parse(parts[2]))));
    }
    // «attach:путь|путь» — приложить файлы без окна выбора
    if (parts.first == 'attach') return composer?.attach([for (final path in parts.last.split('|')) UploadSource.file(path)]);
    if (parts.first == 'submit') return composer?.smokeSubmit();
    if (parts.first == 'type') {
      composer?.insert(parts.sublist(1).join(':'));
      return composer?.smokeSubmit();
    }
    if (parts.first == 'rec') return composer?.smokeRecord(parts.last);
    if (parts.first == 'gifon') {
      widget.account.setPreference('module-gif', true);
      return widget.account.refresh();
    }
    if (parts.first == 'gifpop') return composer?.smokeGif(parts.last != 'emoji');
    final id = int.tryParse(parts.last);
    // Переход работает и к сообщению, которого ещё нет в загруженном
    if (parts.first == 'jump' && id != null) return unawaited(conversation.jumpToMessage(id));
    final message = conversation.messages.where((m) => m.id == id).firstOrNull;
    if (message == null) return;
    switch (parts.first) {
      case 'menu':
        _openMenu(message, null);
      case 'reactions':
        _openMenu(message, null);
        WidgetsBinding.instance.addPostFrameCallback((_) => _menuKey.currentState?.expand());
      case 'reply':
        conversation.setReply(message);
      case 'edit':
        conversation.setEditing(message);
      case 'forward':
        unawaited(_forward(message));
      case 'delete':
        unawaited(_delete(message));
      case 'play':
        // Проверка проигрывателя: положение пишется в вывод
        final voice = Att.of(message.attachment);
        final url = voice == null ? null : widget.account.fileUrl(voice.url);
        if (url == null) return;
        unawaited(voicePlayer.toggle('$url', id: '${message.id}'));
        Timer(const Duration(seconds: 2), () => debugPrint('SMOKE голосовое: играет=${voicePlayer.playing} позиция=${voicePlayer.position.inMilliseconds} мс'));
      case 'viewer':
        final att = Att.of(message.attachment);
        if (att != null) unawaited(_openViewer(message, att));
    }
  }

  // ── Поиск по чату ──

  void _toggleSearch() {
    if (_searching) return _closeSearch();
    setState(() {
      _searching = true;
      _searchText.clear();
      _matches = const [];
      _match = -1;
      _searchBusy = false;
    });
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    _searchTimer?.cancel();
    // Строка поиска ещё догасает — набранное дальше в неё уходить не должно
    _searchFocus.unfocus();
    setState(() {
      _searching = false;
      _searchText.clear();
      _matches = const [];
      _match = -1;
    });
  }

  void _search(String value) {
    setState(() {});
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 250), () async {
      final term = value.trim();
      if (term.length < 2) {
        setState(() {
          _matches = const [];
          _match = -1;
          _searchBusy = false;
        });
        return;
      }
      setState(() => _searchBusy = true);
      final ids = await account.searchChat(widget.chat.id, term);
      // Пока ждали ответ, запрос могли изменить, а поиск — закрыть
      if (!mounted || !_searching || _searchText.text.trim() != term) return;
      setState(() {
        _searchBusy = false;
        _matches = ids ?? const [];
        _match = -1;
      });
      // Начинаем с самого нового совпадения
      if (_matches.isNotEmpty) _goTo(_matches.length - 1);
    });
  }

  void _goTo(int i) {
    setState(() => _match = i);
    unawaited(conversation.jumpToMessage(_matches[i]));
  }

  String get _searchCount {
    if (_searchText.text.trim().length < 2) return '';
    if (_searchBusy) return '…';
    return _matches.isEmpty ? 'Нет совпадений' : '${_match + 1} из ${_matches.length}';
  }

  // ── Ссылки ──

  /// Просмотр всех фото и видео открытого чата, начиная с нажатого.
  Future<void> _openViewer(Message message, Att att) async {
    final account = widget.account;
    final conversation = account.conversation;
    if (conversation == null) return;
    final items = <ViewerItem>[];
    var index = 0;
    for (final m in conversation.messages) {
      final own = Att.of(m.attachment ?? m.forward?['attachment']);
      if (m.deleted || own == null) continue;
      final media = own.all.where((a) => a.isMedia).toList();
      for (final a in media) {
        final url = account.fileUrl(a.url);
        if (url == null) continue;
        if (m.id == message.id && a.url == att.url) index = items.length;
        items.add(ViewerItem(
          url: url,
          image: a.encrypted ? attImage(account, a, url) : null,
          bytes: a.encrypted ? () => account.secrets.attachment(a.secretChat, url, a.fiv) : null,
          thumb: a.thumb.isEmpty ? (a.isVideo ? null : account.fileUrl(a.previewPath)) : account.fileUrl(a.thumb),
          name: a.name.isEmpty ? (a.isVideo ? 'video' : 'image') : a.name,
          video: a.isVideo,
          sender: m.senderName,
          sentAt: m.sentAt,
          caption: m.text.length > 300 ? m.text.substring(0, 300) : m.text,
          messageId: m.id,
          mine: m.senderId == account.userId,
          total: media.length,
        ));
      }
    }
    if (items.isEmpty) return;
    // Голосовое не должно звучать поверх ролика
    if (voicePlayer.playing) await voicePlayer.stop();
    if (!mounted) return;
    final result = await showViewer(context, items, index);
    if (result == null || !mounted) return;
    final target = conversation.messages.where((m) => m.id == result.item.messageId).firstOrNull;
    if (target == null) return;
    if (result.action == ViewerAction.forward) {
      await _forward(target);
    } else {
      final total = result.item.total;
      await _delete(target,
          question: total > 1 ? 'Удалить сообщение со всеми вложениями ($total)? Оно исчезнет у всех участников.' : null);
    }
  }

  Future<void> _openLink(String url) async {
    if (webUrl(url) == null) return;
    // Ссылка на звонок этого сервера открывается как обычный звонок, без браузера
    if (callLinkToken(url, account.siteUrl) case final token?) return account.calls.joinLink(token);
    if (!await linkDialog(context, url)) return;
    if (!await openInBrowser(url) && mounted) showActionToast(context, 'Не удалось открыть ссылку');
  }

  Future<void> _decideDevice(int device, bool block) async {
    final error = await account.decideDevice(device, block: block);
    if (mounted) showActionToast(context, error ?? (block ? 'Устройство заблокировано' : 'Спасибо, устройство подтверждено'));
  }

  Future<void> _answerInvite(bool accept) async {
    final error = await account.answerInvite(widget.chat.id, accept: accept);
    if (error != null && mounted) showActionToast(context, error);
  }

  Future<void> _nextMention() async {
    final id = await account.nextMention(widget.chat.id);
    if (id != null && mounted) await conversation.jumpToMessage(id);
  }

  // ── Переход к сообщению ──

  void _jump(int id) {
    conversation.restore = null;
    _split = id;
    _atBottom = false;
    if (conversation.messages.any((m) => m.id == id && m.call != null)) _openCalls.add(id);
    _highlighted = id;
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlighted = null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _positioned = true;
      _scroll.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _rows[id]?.currentContext?.size?.height;
        if (!mounted || row == null) return;
        // Середина сообщения — в середине ленты (scrollToMsg)
        final p = _scroll.position;
        // Сообщение у самого конца: ниже него меньше экрана, и середина недостижима
        if (p.maxScrollExtent <= 0 && _split != conversation.messages.firstOrNull?.id) {
          setState(() {
            _split = conversation.messages.firstOrNull?.id;
            _atBottom = true;
            _positioned = false;
          });
          return _afterFrame();
        }
        _scroll.jumpTo((_topPad - p.viewportDimension / 2 + row / 2).clamp(p.minScrollExtent, p.maxScrollExtent));
        setState(() {
          _atBottom = p.maxScrollExtent - p.pixels < 120;
          _farFromBottom = p.maxScrollExtent - p.pixels > 300;
        });
        _updateSticky();
      });
    });
  }

  void _toBottom() {
    if (conversation.hasMoreAfter) {
      conversation.loadLatest();
    } else {
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  // ── Плавающая дата ──

  void _updateSticky() {
    final viewport = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize || !mounted) return;
    double? topOf(GlobalKey? key) {
      final box = key?.currentContext?.findRenderObject() as RenderBox?;
      return box == null || !box.attached || !box.hasSize ? null : box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    }

    DateTime? day;
    var at = _stuckTop;
    for (var i = 0; i < _list.length; i++) {
      final e = _list[i];
      final key = e.divider ? _days[e.day] : (e.message == null ? null : _rows[e.message!.id]);
      final top = topOf(key);
      if (top == null || e.day == null) continue;
      final height = (key!.currentContext!.findRenderObject() as RenderBox).size.height;
      if (top + height <= _stuckTop) continue;
      if (e.divider && top + 6 >= _stuckTop - 2) {
        // Плашка этого дня на своём месте; выше может тянуться предыдущий день
        final previous = i > 0 ? _list[i - 1].day : null;
        if (previous != null) {
          day = previous;
          at = (top - 4 - 30).clamp(double.negativeInfinity, _stuckTop);
        }
      } else {
        day = e.day;
        for (final next in _list.skip(i + 1)) {
          if (!next.divider) continue;
          final nextTop = topOf(_days[next.day]);
          if (nextTop != null) at = (nextTop - 34).clamp(double.negativeInfinity, _stuckTop);
          break;
        }
      }
      break;
    }
    // Своя плашка дня ещё ниже места прилипания — прилипать нечему
    final natural = day == null ? null : topOf(_days[day]);
    if (natural != null && natural + 6 >= _stuckTop - 2) day = null;

    if (day != _stuckDay || at != _stuckAt || !_stuckShown) {
      setState(() {
        _stuckDay = day;
        _stuckAt = at;
        _stuckShown = true;
      });
    }
    _stuckIdle?.cancel();
    _stuckIdle = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _stuckShown = false);
    });
  }

  // ── Меню сообщения ──

  void _removeMenu() {
    _menu?.remove();
    _menu?.dispose();
    _menu = null;
  }

  // Карточка выше 40 точек, строка списка ниже — по этому видно, что копировать
  Widget _callClone(Message message, bool mine, bool card) => Builder(builder: (context) {
        final t = Tokens.of(context);
        return DecoratedBox(
          decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(card ? 16 : 10), border: Border.all(color: t.line)),
          child: card ? CallCard(message: message, mine: mine) : CallLine(message: message, mine: mine),
        );
      });

  void _openMenu(Message message, String? selected) {
    if (_menu != null || message.system || message.deleted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final space = overlay.context.findRenderObject() as RenderBox;
    Rect? rectOf(BuildContext? c) {
      final box = c?.findRenderObject() as RenderBox?;
      return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero, ancestor: space) & box.size;
    }

    final call = message.call;
    final bubble = rectOf(_bubbles[message.id]?.currentContext);
    // У записи о звонке копия под меню — сама карточка или строка блока
    final panel = rectOf(context), row = call == null ? rectOf(_rows[message.id]?.currentContext) : bubble;
    final series = _series[message.id];
    if (panel == null || row == null || bubble == null || (series == null && call == null)) return;

    final mine = message.senderId == account.userId;
    final chat = widget.chat;
    final pinned = conversation.pins.any((p) => p['message_id'] == message.id);
    final canEdit = mine && !chat.secret && DateTime.now().millisecondsSinceEpoch / 1000 - message.sentAt < account.editLimit;
    final quote = selected?.trim() ?? '';

    // Пункт закрывает меню и делает своё дело
    MenuAction item(String label, AppIcon icon, void Function() run, {bool danger = false}) => MenuAction(label, icon, () {
          _menuKey.currentState?.close();
          run();
        }, danger: danger);
    void offline(bool sent) {
      if (!sent) showActionToast(context, 'Нет связи с сервером');
    }

    final status = message.status ?? const {};
    int n(String k) => (status[k] as num?)?.toInt() ?? 0;
    final data = MessageMenuData(
      panel: panel,
      row: row,
      bubble: bubble,
      mine: mine,
      clone: series == null || call != null
          ? _callClone(message, mine, row.height > 40)
          : MessageRow(
              account: account,
              message: series.message,
              mine: mine,
              first: series.first,
              tail: series.tail,
              group: chat.type != 'direct',
              mentions: _mentionColors(),
            ),
      actions: [
        item('Ответить', AppIcon.reply, () => conversation.setReply(message)),
        if (quote.isNotEmpty && !chat.secret) item('Цитировать', AppIcon.quote, () => conversation.setReply(message, quote: quote)),
        if (!chat.secret && call == null) item('Переслать', AppIcon.forward, () => unawaited(_forward(message))),
        item('Скопировать', AppIcon.copy, () => unawaited(Clipboard.setData(ClipboardData(text: _copyText(message))))),
      ],
      pinActions: [
        item(pinned ? 'Открепить' : 'Закрепить', AppIcon.pin, () => offline(pinned ? account.unpin(message.id) : account.pin(message.id))),
        if (canEdit && call == null) item('Изменить', AppIcon.edit, () => conversation.setEditing(message)),
      ],
      dangerActions: [if (mine) item('Удалить', AppIcon.trash, () => unawaited(_delete(message)), danger: true)],
      read: mine
          ? ReadState(direct: chat.type == 'direct', read: n('read'), delivered: n('delivered'), total: n('total'), info: account.readInfo(message.id),
              changes: account.events.where((e) => e['type'] == 'status_update' || e['type'] == 'status_range'), reload: () => account.readInfo(message.id))
          : null,
      caption: '${dayLabel(message.time)}, ${clock(message.sentAt)}${message.edited ? ' · изменено' : ''}',
      reacted: {for (final r in message.reactions) if (r.users.contains(account.userId)) r.emoji},
      account: account,
      onReact: (emoji) {
        _menuKey.currentState?.close();
        offline(account.react(message.id, emoji));
      },
    );

    _menu = OverlayEntry(
      builder: (context) => MessageMenu(
        key: _menuKey,
        data: data,
        onClosed: () {
          _removeMenu();
          if (mounted) setState(() => _menuFor = null);
        },
      ),
    );
    overlay.insert(_menu!);
    setState(() => _menuFor = message.id);
  }

  // Сообщение с блоком кода копируется исходной разметкой: ограждения сохраняют границы блока
  String _copyText(Message message) {
    // У бота копируется то, что видно на экране, без тегов
    final text = cleanText(message.text);
    final blocks = flag(message.json['sender_is_bot']) ? parseBot(text) : parseMessage(text);
    if (blocks.any((b) => b.code != null)) return message.text;
    final body = blocks.map((b) => b.runs.map((r) => r.text).join()).join('\n');
    return body.isNotEmpty ? body : '${message.forward?['text'] ?? messageSnippet(message)}';
  }

  Future<void> _delete(Message message, {String? question}) async {
    if (!await confirmDialog(context, question ?? 'Удалить сообщение? Оно исчезнет у всех участников.')) return;
    if (!mounted) return;
    if (!account.deleteMessage(message.id)) showActionToast(context, 'Нет связи с сервером');
  }

  Future<void> _forward(Message message) async {
    // Пересланное дальше остаётся от первого автора
    final data = <String, dynamic>{
      ...message.forward ??
          {
            'user_id': message.senderId,
            'name': message.senderName,
            'text': message.text.length > 200 ? message.text.substring(0, 200) : message.text,
            'attachment': message.attachment,
            'is_bot': flag(message.json['sender_is_bot']),
          },
      'src': message.id,
    };
    final session = account;
    final target = await forwardDialog(context, session);
    if (target == null) return;
    final chatId = target.chatId ?? await session.directChat(target.userId!);
    if (chatId == null) return;
    session.openChat(chatId);
    session.conversation?.setForward(data);
  }

  void _scrolled() {
    if (!_scroll.hasClients || !_positioned) return;
    final p = _scroll.position;
    // Следим за новыми, пока до конца меньше 120 точек; кнопка «вниз» — дальше 300 (как в клиенте)
    final distance = p.maxScrollExtent - p.pixels;
    final atBottom = distance < 120, far = distance > 300;
    if (atBottom != _atBottom || far != _farFromBottom) {
      setState(() {
        _atBottom = atBottom;
        _farFromBottom = far;
      });
    }
    _updateSticky();
    // Подгрузка заранее, за два экрана до края (feedEdge)
    if (p.pixels - p.minScrollExtent < 1400) conversation.loadOlder();
    if (p.maxScrollExtent - p.pixels < 1400) conversation.loadNewer();
    _markVisible();
    _remember();
    // Лента не должна расти без конца: лишнее убирается, когда прокрутка остановилась
    if (conversation.messages.length > 320) {
      _trimTimer?.cancel();
      _trimTimer = Timer(const Duration(milliseconds: 500), _trim);
    }
  }

  // Остаётся по 200 сообщений вокруг первого видимого (feedTrim)
  void _trim() {
    if (!mounted || !_positioned || conversation.loading || conversation.messages.length <= 320) return;
    final messages = conversation.messages;
    for (var i = 0; i < messages.length; i++) {
      final top = _topOfRow(messages[i].id);
      if (top == null || top + (_rows[messages[i].id]!.currentContext!.findRenderObject() as RenderBox).size.height <= 1) continue;
      final from = i - 200 < 0 ? 0 : i - 200, to = i + 200;
      // Встаём заново на то же место: часть ленты, от которой она растёт, могла выпасть
      conversation.restore = (id: messages[i].id, offset: top);
      _positioned = false;
      _split = null;
      conversation.trim(from, to);
      return;
    }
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
      if (!_positioned && conversation.restore != null) return _restore(conversation.restore!);
      if (!_positioned) {
        // Открытие: плашка «Непрочитанные» под шапкой (и закреплённым), но не выше, чем позволяет низ ленты
        final unread = conversation.firstUnreadId;
        final first = conversation.messages.firstOrNull?.id;
        final inset = conversation.pins.isEmpty ? _headerHeight : _headerHeight + 58;
        final target = _topPad + 6 - inset - 8;
        if (unread != null && _split == unread && unread != first && (p.maxScrollExtent <= 0 || target > p.maxScrollExtent)) {
          // Непрочитанного меньше экрана: делим ленту в начале и встаём вниз, как браузер
          setState(() => _split = first);
          return _afterFrame();
        }
        _scroll.jumpTo(unread != null && _split == unread ? target.clamp(p.minScrollExtent, p.maxScrollExtent) : p.maxScrollExtent);
        _positioned = true;
        _atBottom = p.maxScrollExtent - p.pixels < 120;
        _farFromBottom = p.maxScrollExtent - p.pixels > 300;
        setState(() {});
        _afterFrame();
        WidgetsBinding.instance.addPostFrameCallback((_) => _updateSticky());
      } else if (_atBottom && p.pixels != p.maxScrollExtent && (p.maxScrollExtent, p.viewportDimension) != _pinned) {
        // Низ уехал: пришло сообщение, догрузилась картинка, вырос ввод, или длина списка была лишь оценкой.
        // Пока он на месте, человека не возвращаем — иначе от последнего сообщения не уйти вверх
        _scroll.jumpTo(p.maxScrollExtent);
        _afterFrame();
      }
      _pinned = (p.maxScrollExtent, p.viewportDimension);
      _markVisible();
      _remember();
    });
  }

  // Вернулись в чат, из которого ушли с историей выше: первое видимое тогда сообщение встаёт на то же место
  void _restore(FeedPlace place) {
    final target = conversation.messages.where((m) => m.id >= place.id).firstOrNull;
    conversation.restore = null;
    // Сообщения не стало, а новее ничего нет — открываемся как обычно, снизу
    if (target == null) return _afterFrame();
    _positioned = true;
    _atBottom = false;
    final p = _scroll.position;
    _scroll.jumpTo((_topPad - place.offset).clamp(p.minScrollExtent, p.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final top = _topOfRow(target.id);
      if (!mounted || top == null) return;
      // Плашка даты над сообщением и оценочные высоты: доводим по тому, что получилось
      _scroll.jumpTo((p.pixels + top - place.offset).clamp(p.minScrollExtent, p.maxScrollExtent));
      setState(() {
        _atBottom = p.maxScrollExtent - p.pixels < 120;
        _farFromBottom = p.maxScrollExtent - p.pixels > 300;
      });
      _afterFrame();
      _updateSticky();
    });
    setState(() {});
  }

  double? _topOfRow(int id) {
    final viewport = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    final box = _rows[id]?.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: viewport).dy;
  }

  // Место запоминается по ходу прокрутки: когда чат закрывают, ленты уже нет
  void _remember() {
    if (!_positioned || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.maxScrollExtent - p.pixels < 300 && !conversation.hasMoreAfter) {
      account.places.remove(widget.chat.id);
      return;
    }
    for (final message in conversation.messages) {
      final top = _topOfRow(message.id);
      if (top == null || top + (_rows[message.id]!.currentContext!.findRenderObject() as RenderBox).size.height <= 1) continue;
      account.places[widget.chat.id] = (id: message.id, offset: top);
      return;
    }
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

  // Имя или логин участника → цвет, которым он подсвечивается
  Map<String, String> _mentionColors() {
    final out = <String, String>{};
    for (final m in widget.chat.members) {
      final color = avatarColorName((m['id'] as num?)?.toInt() ?? 0, m['tag'] as String?);
      for (final name in [m['display_name'], m['username']]) {
        if (name is String && name.isNotEmpty) out.putIfAbsent(name, () => color);
      }
    }
    return out;
  }

  // ── Что появилось при открытом чате ──

  /// Виденные сообщения и реакции: то, чего здесь ещё не было, пришло только что.
  final _known = <String>{}, _knownReactions = <String>{};
  var _primed = false, _newest = 0;
  /// Когда появилось (время кадра): строка, перестроенная на полпути, продолжает с того же места.
  final _arrivals = <String, Duration>{}, _reactionArrivals = <String, Duration>{};

  static String _key(Message m, String? waiting) {
    final client = waiting ?? m.clientId;
    return client != null ? 'c:$client' : 'm:${m.id}';
  }

  void _noteArrivals(List<Message> all, List<String> waiting) {
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final loaded = all.length - waiting.length;
    final messages = <String>[];
    for (var i = 0; i < all.length; i++) {
      final m = all[i], mine = i >= loaded;
      final key = _key(m, mine ? waiting[i - loaded] : null);
      final seen = !_known.add(key);
      // История, догруженная выше, старше самого нового: она не «приходит»
      if (!seen && _primed && (mine || m.id > _newest)) messages.add(key);
      for (final r in m.reactions) {
        if (_knownReactions.add('$key ${r.emoji}') && _primed && seen) _reactionArrivals['$key ${r.emoji}'] = now;
      }
    }
    // Пачка после обрыва связи — не повод для движения
    if (messages.length <= 3) {
      for (final key in messages) {
        _arrivals[key] = now;
      }
    }
    for (var i = 0; i < loaded; i++) {
      _newest = max(_newest, all[i].id);
    }
    _primed = !conversation.loading && !conversation.stale && !conversation.hasMoreAfter;
  }

  /// Реакции этого сообщения, поставленные только что.
  Set<String> _fresh(String key) {
    if (_reactionArrivals.isEmpty) return const {};
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    _reactionArrivals.removeWhere((_, since) => now - since > Arrive.duration * 2);
    return {for (final k in _reactionArrivals.keys) if (k.startsWith('$key ')) k.substring(key.length + 1)};
  }

  List<_Entry> _entries() {
    final group = widget.chat.type != 'direct';
    final myId = account.userId;
    final entries = <_Entry>[];
    final pending = {
      for (final p in conversation.pending)
        p: conversation.shown(Message({
          ...p.view,
          ...p.extra,
          'id': -p.createdAt,
          'chat_id': p.chatId,
          'sender_id': myId,
          'sender_name': account.session!.displayName,
          'text': p.text,
          'sent_at': p.createdAt,
        })),
    };
    final all = [...conversation.messages, ...pending.values];
    _noteArrivals(all, [for (final p in pending.keys) p.clientId]);
    Message? previous;
    final actions = MessageActions(
      menu: _openMenu,
      reply: conversation.setReply,
      react: (id, emoji) {
        if (!account.react(id, emoji)) showActionToast(context, 'Нет связи с сервером');
      },
      jump: (id) => unawaited(conversation.jumpToMessage(id)),
      link: (url) => unawaited(_openLink(url)),
      mention: (name) => _composer.currentState?.mention(name),
      device: (device, block) => unawaited(_decideDevice(device, block)),
      open: (message, att) => unawaited(_openViewer(message, att)),
    );
    final mentions = _mentionColors();
    final terms = _searching ? searchTerms(_searchText.text) : const <String>[];
    for (var i = 0; i < all.length; i++) {
      final m = all[i];
      final day = DateTime(m.time.year, m.time.month, m.time.day);
      if (previous == null || !m.sameDay(previous)) {
        // Прилипшую плашку заменяет плавающая
        final stuck = _stuckDay == day;
        entries.add(_Entry(
          KeyedSubtree(
            key: _days.putIfAbsent(day, GlobalKey.new),
            child: Opacity(opacity: stuck ? 0 : 1, child: DividerPill(dayLabel(m.time), first: entries.isEmpty)),
          ),
          day: day,
          divider: true,
        ));
        previous = null;
      }
      if (m.id == conversation.firstUnreadId) {
        entries.add(_Entry(const DividerPill('Непрочитанные сообщения', unread: true), message: m, day: day));
        previous = null;
      }
      if (m.call != null && i < conversation.messages.length) {
        final run = [m];
        while (i + 1 < conversation.messages.length) {
          final next = all[i + 1];
          if (next.call == null || !next.sameDay(m) || next.id == conversation.firstUnreadId) break;
          run.add(next);
          i++;
        }
        entries.add(_callEntry(run, day));
        previous = run.last;
        continue;
      }
      final first = !m.follows(previous);
      final tail = i + 1 >= all.length || !all[i + 1].follows(m);
      final waiting = i >= conversation.messages.length ? pending.keys.elementAt(i - conversation.messages.length) : null;
      if (waiting == null) _series[m.id] = (message: m, first: first, tail: tail);
      final search = terms.isEmpty ? null : (terms: terms, current: _match >= 0 && _matches[_match] == m.id);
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
              actions: waiting == null ? actions : null,
              bubbleKey: waiting == null ? _bubbles.putIfAbsent(m.id, GlobalKey.new) : null,
              highlight: _highlighted == m.id ? _jumpSeen : 0,
              mentions: mentions,
              search: search,
              fresh: _fresh(_key(m, waiting?.clientId)),
            );
      final since = _arrivals[_key(m, waiting?.clientId)];
      // Пока открыто меню, сообщение рисуется копией над затемнением
      final Widget shown = _menuFor == m.id ? Opacity(opacity: 0, child: row) : row;
      entries.add(_Entry(
        KeyedSubtree(
          key: waiting == null ? _rows.putIfAbsent(m.id, GlobalKey.new) : ValueKey(waiting.clientId),
          child: since == null ? shown : Arrive(since: since, child: shown),
        ),
        message: m,
        day: day,
      ));
      previous = m;
    }
    return entries;
  }

  // Звонки подряд — один блок. Пока он свёрнут, лента находит его по последней записи, раскрытый — по строкам
  _Entry _callEntry(List<Message> run, DateTime day) {
    final last = run.last;
    final open = run.length > 1 && run.any((m) => _openCalls.contains(m.id));
    final canCall = account.calls.canCall(widget.chat);
    final since = _arrivals[_key(last, null)];
    final Widget block = CallBlock(
      calls: run,
      myId: account.userId,
      open: open,
      onToggle: () => setState(() {
        final ids = run.map((m) => m.id);
        open ? _openCalls.removeAll(ids) : _openCalls.addAll(ids);
      }),
      onCall: canCall ? (video) => unawaited(account.calls.start(widget.chat.id, video)) : null,
      onMenu: (m) => _openMenu(m, null),
      rowKey: (m) => _rows.putIfAbsent(m.id, GlobalKey.new),
      cardKey: (m) => _bubbles.putIfAbsent(m.id, GlobalKey.new),
      highlighted: _highlighted,
      hidden: _menuFor,
    );
    return _Entry(
      KeyedSubtree(
        key: open ? ValueKey('calls-${run.first.id}') : _rows.putIfAbsent(last.id, GlobalKey.new),
        child: since == null ? block : Arrive(since: since, child: block),
      ),
      message: last,
      day: day,
    );
  }

  // Клик по шапке (openProfile / openGroupInfo): у темы, приглашения и служебного чата окна нет
  VoidCallback? _openInfo() {
    final chat = widget.chat;
    if (chat.invited || chat.parentId != null || chat.system) return null;
    if (chat.type == 'group' || chat.type == 'room') return () => unawaited(groupDialog(context, account, chat.id, null));
    final peer = (chat.peer(account.userId)?['id'] as num?)?.toInt();
    return peer == null ? null : () => unawaited(profileDialog(context, account, peer, null));
  }

  /// Писать нельзя: вместо поля ввода плашка или приглашение.
  bool get _locked {
    final chat = widget.chat;
    return chat.invited || (chat.secret && !account.secrets.unlocked(chat.id)) || (account.composerNote(chat)?.soft == false);
  }

  // Низ переписки: поле ввода, а где писать нельзя — плашка или приглашение
  Widget _bottom(Tokens t) {
    final chat = widget.chat;
    final note = account.composerNote(chat);
    final Widget? locked = chat.invited
        ? InviteBar(chat: chat, onAccept: () => unawaited(_answerInvite(true)), onDecline: () => unawaited(_answerInvite(false)))
        : chat.secret && !account.secrets.unlocked(chat.id)
            ? SecretBanner(key: _banner, account: account, chatId: chat.id)
            : (note != null && !note.soft ? LockedBar(note.text) : null);
    if (locked != null) {
      if (isMobile) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Glass(radius: kCardRadius, opacity: .92, child: Padding(padding: const EdgeInsets.all(12), child: locked)),
        );
      }
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        decoration: BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp),
        child: locked,
      );
    }
    return Composer(
      key: _composer,
      account: account,
      chatId: chat.id,
      conversation: conversation,
      members: chat.type == 'direct' || chat.type == 'group' || chat.type == 'room' ? chat.members : const [],
      mentions: _mentionColors(),
      note: note?.text,
      group: chat.type != 'direct',
      typingElsewhere: _typingElsewhere,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final entries = _list = _entries();
    if (!conversation.loading) _split ??= conversation.restore?.id ?? conversation.firstUnreadId ?? conversation.messages.firstOrNull?.id;
    var split = 0;
    final splitAt = _split;
    if (splitAt != null) {
      final found = entries.indexWhere((e) => e.message != null && e.message!.id >= splitAt);
      if (found > 0) split = entries[found - 1].message == null && found == 1 ? 0 : found;
    }
    final older = entries.sublist(0, split);
    final newer = entries.sublist(split);
    // Справа, когда есть что прокручивать, клиент на Electron держит место под полосу прокрутки
    // На телефоне поля строк сообщений достаточно
    final side = isMobile ? EdgeInsets.zero : EdgeInsets.only(left: 28, right: _scrollable ? 33 : 28);
    Widget item(_Entry e) => Padding(padding: const EdgeInsets.only(bottom: 4), child: e.widget);

    return GestureDetector(
      // Нажатие мимо сообщения и поля убирает клавиатуру
      onTap: isMobile ? hideKeyboard : null,
      child: ColoredBox(
      color: t.chatBg,
      child: Stack(children: [
        // Узор лежит отдельным слоем под сообщениями: в картинке только прозрачность штриха, красит его тема
        if (appearance.pattern.isNotEmpty) const Positioned.fill(child: ChatPattern()),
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
              // Телефон: потянули переписку вниз — клавиатура уезжает за пальцем
              keyboardDismissBehavior: isMobile ? ScrollViewKeyboardDismissBehavior.onDrag : ScrollViewKeyboardDismissBehavior.manual,
              center: _center,
              anchor: (_topPad / constraints.maxHeight).clamp(0, 1),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: _topPad)),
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
        if (_stuckDay != null)
          Positioned(
            left: side.left,
            right: side.right,
            top: _stuckAt - 6,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 250),
                opacity: _stuckShown ? 1 : 0,
                child: DividerPill(dayLabel(_stuckDay!)),
              ),
            ),
          ),
        if (conversation.loading) Positioned(left: 0, right: 0, top: _topPad, child: const FeedSkeleton()),
        if (!conversation.loading && entries.isEmpty)
          Center(
            child: conversation.error != null
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Не удалось загрузить переписку', style: uiText(13.5, 400, t.text2, line: 18), textScaler: TextScaler.noScaling),
                    const SizedBox(height: 12),
                    PillButton('Повторить', primary: true, onTap: () => unawaited(conversation.retry())),
                  ])
                : Text(widget.chat.invited ? 'Вас пригласили. Сообщения появятся после вступления.' : 'Нет сообщений',
                    textAlign: TextAlign.center, style: uiText(13.5, 400, t.text2, line: 18), textScaler: TextScaler.noScaling),
          ),
        // Строка закреплённого лежит поверх ленты и не сдвигает её; поиск и она сменяют друг друга плавно
        Positioned(
            left: 12,
            right: 12,
            top: _headerHeight + 10,
            height: 48,
            child: Pop(
              shown: _searching,
              from: 1,
              shift: const Offset(0, -10),
              enter: const Duration(milliseconds: 180),
              child: ChatSearchBar(
              controller: _searchText,
              focus: _searchFocus,
              count: _searchCount,
              onChanged: _search,
              onOlder: _match > 0 ? () => _goTo(_match - 1) : null,
              onNewer: _match >= 0 && _match < _matches.length - 1 ? () => _goTo(_match + 1) : null,
              onClose: _closeSearch,
            ),
            ),
          ),
        Positioned(
            left: 12,
            right: 12,
            top: _headerHeight + 10,
            height: 48,
            child: Pop(
              shown: !_searching && conversation.pins.isNotEmpty,
              from: 1,
              shift: const Offset(0, -10),
              enter: const Duration(milliseconds: 180),
              child: PinBar(
              pins: conversation.pins,
              onOpen: (id) => unawaited(conversation.jumpToMessage(id)),
              onUnpin: (id) {
                if (!account.unpin(id)) showActionToast(context, 'Нет связи с сервером');
              },
            ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: _headerHeight,
          child: _Header(
              typingElsewhere: _typingElsewhere,
              locked: _locked,
              account: account,
              chat: widget.chat,
              searching: _searching,
              onSearch: widget.chat.secret ? null : _toggleSearch,
              onTitle: _openInfo(),
              onBack: isMobile ? () => unawaited(Navigator.of(context).maybePop()) : null,
              onMenu: widget.chat.type == 'room'
                  ? null
                  : (at) => showChatMenu(context, account, widget.chat, at, onSearch: isMobile && !widget.chat.secret ? _toggleSearch : null),
            ),
        ),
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
              child: KeyedSubtree(
                key: _composerKey,
                child: _bottom(t),
              ),
            ),
          ),
        ),
        // «К упоминанию» — над кнопкой «вниз»
        if (widget.chat.unreadMentions > 0)
          Positioned(
            right: 20,
            bottom: _composerHeight + 14 + 52,
            child: isMobile
                ? GlassButton(
                    onTap: () => unawaited(_nextMention()),
                    child: SizedBox(width: 44, height: 44, child: Center(child: Text('@', style: uiText(19, 600, t.text, line: 22), textScaler: TextScaler.noScaling))),
                  )
                : Hover(
              onTap: () => unawaited(_nextMention()),
              builder: (context, hovered) => Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.panelShadow),
                child: Text('@', style: uiText(17, 700, hovered ? t.accent : t.text2, line: 20), textScaler: TextScaler.noScaling),
              ),
            ),
          ),
        // Кнопка «вниз» со счётчиком непрочитанных (#scroll-bottom-btn)
        Positioned(
            right: 20,
            bottom: _composerHeight + 14,
            child: Pop(
              shown: (_farFromBottom || conversation.hasMoreAfter) && _positioned,
              from: .6,
              enter: const Duration(milliseconds: 180),
              exit: const Duration(milliseconds: 150),
              child: Hover(
              onTap: _toBottom,
              builder: (context, hovered) => Stack(clipBehavior: Clip.none, children: [
                if (isMobile)
                  GlassButton(onTap: _toBottom, child: SizedBox(width: 44, height: 44, child: Center(child: Ic(AppIcon.scrollDown, size: 20, color: t.text))))
                else
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.panelShadow),
                  child: Ic(AppIcon.scrollDown, size: 20, color: hovered ? t.accent : t.text2),
                ),
                if (widget.chat.unread > 0)
                  Positioned(
                    top: -7,
                    right: -4,
                    child: Container(
                      height: 20,
                      constraints: const BoxConstraints(minWidth: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(10)),
                      child: Center(
                        widthFactor: 1,
                        child: Text(widget.chat.unread > 99 ? '99+' : '${widget.chat.unread}',
                            style: uiText(11, 700, Colors.white, line: 20), textScaler: TextScaler.noScaling),
                      ),
                    ),
                  ),
              ]),
            ),
            ),
          ),
      ]),
    ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.account, required this.chat, required this.searching, required this.typingElsewhere, required this.locked, this.onSearch, this.onMenu, this.onTitle, this.onBack});

  /// Телефон: назад к списку.
  final VoidCallback? onBack;

  final ValueListenable<bool> typingElsewhere;

  /// Поля ввода нет.
  final bool locked;

  /// Клик по шапке: профиль человека или окно группы.
  final VoidCallback? onTitle;

  /// «⋯»: меню чата у точки окна. У комнаты и темы кнопки нет.
  final ValueChanged<Offset>? onMenu;

  final AccountSession account;
  final Chat chat;
  final bool searching;
  final VoidCallback? onSearch;

  // Подпись под названием: «печатает», «в сети» — меняется чаще всего остального в шапке
  Widget _subtitle(Tokens t, int me) {
    final sub = uiText(12.5, 400, t.text2, line: 15);
    final typing = locked || typingElsewhere.value ? account.typing[chat.id]?.keys.toList() : null;
    final Widget subtitle;
    if (typing != null) {
      subtitle = Text(typingLabel(typing, withName: chat.type != 'direct', voice: account.typingVoice[chat.id] ?? const {}), style: sub.copyWith(color: t.accentInk), textScaler: TextScaler.noScaling);
    } else if (chat.parentId != null) {
      final online = account.online[chat.id];
      subtitle = Text(online == null ? '# тема' : '# тема · в сети ${online.online} из ${online.total}', style: sub, textScaler: TextScaler.noScaling);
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
    return subtitle;
  }

  /// Шапка iOS 26: стеклянные кнопка назад, капсула с названием (нажатие — сведения) и действия.
  /// Переписка видна под ними и растворяется к верхнему краю.
  Widget _phone(BuildContext context, Tokens t, Widget subtitle) {
    final me = account.userId;
    final peer = chat.type == 'direct' && !chat.system ? (chat.peer(me)?['id'] as num?)?.toInt() : null;
    final actions = <Widget>[
      if (peer != null && account.needsContact(peer))
        NavButton(AppIcon.userPlus, key: const ValueKey('add-contact'), onTap: () async {
          final message = await account.addContactOf(peer);
          if (context.mounted) showActionToast(context, message);
        }),
      ...callHeaderButtons(context, account, chat),
      if (onSearch != null && onMenu == null) NavButton(AppIcon.search, key: const ValueKey('search-button'), size: 21, onTap: onSearch!),
      if (onMenu != null) NavButton(AppIcon.more, key: const ValueKey('chat-menu'), size: 21, onTap: () => onMenu!(Offset.zero)),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [t.chatBg, t.chatBg.withValues(alpha: 0)], stops: const [.3, 1])),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        child: NavigationToolbar(
          centerMiddle: true,
          middleSpacing: 8,
          leading: onBack == null ? null : Center(widthFactor: 1, child: _back(t)),
          middle: GlassButton(
            key: const ValueKey('chat-title'),
            onTap: onTitle,
            child: SizedBox(
              height: 44,
              child: Center(
                widthFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                    Text(chat.title(me), maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(16, 600, t.text, line: 20), textScaler: TextScaler.noScaling),
                    SizedBox(height: 15, child: FittedBox(fit: BoxFit.scaleDown, child: subtitle)),
                  ]),
                ),
              ),
            ),
          ),
          trailing: actions.isEmpty ? null : Center(widthFactor: 1, child: GlassGroup(children: actions)),
        ),
      ),
    );
  }

  /// Назад: круг из стекла, с числом непрочитанного в остальных чатах — капсула.
  Widget _back(Tokens t) => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final others = account.unreadTotal - chat.unread;
          return GlassButton(
            onTap: onBack,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44, maxHeight: 44),
              child: Padding(
                padding: EdgeInsets.only(left: others > 0 ? 8 : 0, right: others > 0 ? 12 : 0),
                child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Ic(AppIcon.back, size: 20, color: t.text),
                  if (others > 0) Text(others > 99 ? '99+' : '$others', style: uiText(17, 500, t.text, line: 22), textScaler: TextScaler.noScaling),
                ]),
              ),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final me = account.userId;
    final subtitle = ListenableBuilder(listenable: Listenable.merge([account.activity, typingElsewhere]), builder: (context, _) => _subtitle(t, me));
    if (isMobile) return _phone(context, t, subtitle);
    return DecoratedBox(
      decoration: BoxDecoration(color: t.sideBg, boxShadow: t.headerShadow),
      child: Padding(
        padding: isMobile ? const EdgeInsets.only(left: 2, right: 6) : const EdgeInsets.only(left: 17, right: 14),
        child: Row(children: [
          if (onBack != null) _back(t),
          Expanded(
            child: MouseRegion(
              cursor: onTitle == null ? MouseCursor.defer : SystemMouseCursors.click,
              child: GestureDetector(
                key: const ValueKey('chat-title'),
                behavior: HitTestBehavior.opaque,
                onTap: onTitle,
                child: Row(children: [
                  Padding(padding: const EdgeInsets.only(top: 0), child: ChatAvatar(account: account, chat: chat, myId: me, size: isMobile ? 38 : 44, fontSize: isMobile ? 14 : 15)),
                  SizedBox(width: isMobile ? 9 : 24),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(chat.title(me), maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(16, 700, t.text, line: 21), textScaler: TextScaler.noScaling),
                      // в браузере подпись стоит на точку ниже
                      Transform.translate(offset: const Offset(0, 1), child: SizedBox(height: 15, child: subtitle)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
          if (chat.type == 'direct' && !chat.system)
            if ((chat.peer(me)?['id'] as num?)?.toInt() case final peer? when account.needsContact(peer))
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 6),
                child: Hover(
                  key: const ValueKey('add-contact'),
                  onTap: () async {
                    final message = await account.addContactOf(peer);
                    if (context.mounted) showActionToast(context, message);
                  },
                  builder: (context, hovered) => Container(
                    height: 32,
                    padding: const EdgeInsets.only(left: 10, right: 12),
                    decoration: BoxDecoration(color: hovered ? t.sel : t.accentSoft, borderRadius: BorderRadius.circular(16)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Ic(AppIcon.userPlus, size: 14, color: t.accentInk),
                      const SizedBox(width: 6),
                      Text('Добавить контакт', style: uiText(12.5, 600, t.accentInk, line: 16), textScaler: TextScaler.noScaling),
                    ]),
                  ),
                ),
              ),
          // В секретном чате нет ни звонков, ни поиска: текст на сервере не индексируется
          ...callHeaderButtons(context, account, chat),
          // Открытый поиск подсвечен
          // На телефоне, где есть меню «⋯», поиск стоит в нём
          if (onSearch != null && !(isMobile && onMenu != null)) Hover(
            key: const ValueKey('search-button'),
            onTap: onSearch,
            builder: (context, hovered) => Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: searching ? t.accentSoft : (hovered ? t.hover : null), borderRadius: BorderRadius.circular(12)),
              child: Ic(AppIcon.search, size: 18, color: searching ? t.accentInk : t.text),
            ),
          ),
          if (onMenu != null) ...[
            const SizedBox(width: 2),
            Builder(
              builder: (context) => IconBtn(
                key: const ValueKey('chat-menu'),
                icon: (color) => Ic(AppIcon.more, size: 18, color: color),
                onTap: () {
                  final box = context.findRenderObject() as RenderBox;
                  onMenu!(box.localToGlobal(Offset(box.size.width - 192, box.size.height + 6)));
                },
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
