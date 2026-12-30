// Главный экран на телефоне: три вкладки с нижней панелью, переходы как в iOS (со смахиванием назад),
// пространства и папки — шторкой слева.
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/accounts.dart';
import '../../core/appearance.dart';
import '../../core/secret_chats.dart';
import '../../core/socket.dart';
import '../../smoke.dart';
import '../announce.dart';
import '../call_ui.dart';
import '../chat_view.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import '../folders.dart';
import '../home_page.dart' show ConnectionToast;
import '../nav.dart';
import '../people_dialogs.dart';
import '../secret_ui.dart';
import 'chat_list.dart';
import 'glass.dart';
import 'ios.dart';
import 'native.dart';
import 'swipe_row.dart';
import 'tab_bar.dart';
import 'tabs.dart';

class MobileHome extends StatefulWidget {
  const MobileHome({super.key, required this.account, this.accounts});

  final AccountSession account;
  final Accounts? accounts;

  @override
  State<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends State<MobileHome> with SingleTickerProviderStateMixin {
  final _nav = Nav();
  final _navigator = GlobalKey<NavigatorState>();
  final _chats = GlobalKey<ChatListScreenState>();
  StreamSubscription<String>? _notices;
  StreamSubscription<SecretRedeemed>? _secretRequests;
  StreamSubscription<int>? _opened;
  /// Шторка: 0 — спрятана, 1 — открыта; тянется за пальцем.
  late final _drawer = AnimationController(vsync: this);
  var _drawerWidth = 310.0;

  void _openDrawer() {
    hideKeyboard();
    SwipeRow.closeAll();
    _settle(1);
  }

  // Открытие — быстрый вылет с мягкой посадкой; уход по выбору или нажатию мимо — ровный, чтобы его было видно
  void _settle(double to) => _drawer.animateTo(to,
      duration: Duration(milliseconds: to > _drawer.value ? 420 : 400), curve: to > _drawer.value ? const Cubic(.32, .72, 0, 1) : Curves.easeInOutCubic);

  void _dragDrawer(DragUpdateDetails details) => _drawer.value += details.delta.dx / _drawerWidth;

  // Отпустили: решает и то, куда тянули, и с какой скоростью
  void _releaseDrawer(DragEndDetails details) {
    final speed = (details.primaryVelocity ?? 0) / _drawerWidth;
    final to = speed.abs() > 1 ? (speed > 0 ? 1.0 : 0.0) : (_drawer.value > .5 ? 1.0 : 0.0);
    if (to != _drawer.value) tick();
    // Отпустили пальцем — доезжает пружиной с той же скоростью
    _drawer.animateWith(SpringSimulation(const SpringDescription(mass: 1, stiffness: 320, damping: 36), _drawer.value, to, speed));
  }

  AccountSession get account => widget.account;

  @override
  void initState() {
    super.initState();
    if (smokeEnabled) smokeCommand.addListener(_smoke);
    _notices = account.notices.listen((text) {
      if (mounted) showActionToast(context, text);
    });
    // Открыли чат по ссылке или уведомлению — показываем его из любого места
    _opened = account.opened.listen((_) {
      _nav.open(SideTab.chats);
      if (!mounted) return;
      _drawer.value = 0;
      // Открытые листы и панели закрываются: иначе они закрыли бы собой тот чат, за которым пришли. Звонок — не маршрут
      Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    });
    _secretRequests = account.secretRequests.listen((request) {
      if (mounted) unawaited(showSecretRequest(context, account, request));
    });
  }

  // Действие, заказанное проверкой без человека (CHAT_SMOKE_DO)
  void _smoke() {
    if (widget.accounts != null && !identical(widget.accounts!.current.session, account)) return;
    final parts = (smokeCommand.value ?? '').split(':');
    if (parts.first == 'settings') {
      _nav.settings(SettingsSection.values.asNameMap()[parts.last] ?? SettingsSection.profile);
    } else if (parts.first == 'tab') {
      _nav.open(SideTab.values.asNameMap()[parts.last] ?? SideTab.chats);
    } else if (parts.first == 'drawer') {
      _settle(parts.last != 'off' ? 1 : 0);
    } else if (parts.first == 'back') {
      unawaited(_navigator.currentState?.maybePop());
    } else if (parts.first == 'profile') {
      unawaited(profileDialog(context, account, int.tryParse(parts.last) ?? account.userId, _nav));
    } else if (parts.first == 'group') {
      unawaited(groupDialog(context, account, int.tryParse(parts.last) ?? 0, _nav));
    } else if (parts.first == 'call') {
      final chat = account.conversation?.chatId;
      if (chat != null) unawaited(account.calls.start(chat, parts.last == 'video'));
    }
  }

  @override
  void dispose() {
    if (smokeEnabled) smokeCommand.removeListener(_smoke);
    _notices?.cancel();
    _secretRequests?.cancel();
    _opened?.cancel();
    _nav.dispose();
    _drawer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([account, widget.accounts, _nav, appearance]),
        builder: (context, _) {
          final conversation = account.conversation;
          final chat = conversation == null ? null : account.findChat(conversation.chatId);
          final room = account.activeRoom;
          final settings = _nav.tab == SideTab.settings && _nav.detail;
          return Stack(children: [
            Positioned.fill(
              child: Navigator(
                key: _navigator,
                pages: [
                  CupertinoPage<void>(key: const ValueKey('root'), title: 'Чаты', child: _root()),
                  if (room != null)
                    CupertinoPage<void>(key: ValueKey('room-$room'), arguments: _Room(room), child: NativeBase(child: TopicsScreen(account: account, room: room))),
                  if (conversation != null && chat != null)
                    CupertinoPage<void>(
                      key: ValueKey('chat-${chat.id}'),
                      arguments: chat.id,
                      // Ключ — сама переписка: открытая по уведомлению заново должна встать на плашку «Непрочитанные»
                      child: _chat(ChatView(key: ObjectKey(conversation), account: account, chat: chat, conversation: conversation)),
                    ),
                  if (settings)
                    CupertinoPage<void>(
                      key: ValueKey('settings-${_nav.section.name}'),
                      arguments: _nav.section,
                      child: NativeBase(child: SettingsDetail(account: account, accounts: widget.accounts, section: _nav.section)),
                    ),
                ],
                onDidRemovePage: _removed,
              ),
            ),
            ConnectionToast(visible: account.link != LinkState.online),
            Positioned.fill(child: AnnouncementLayer(account: account)),
          ]);
        },
      );

  /// Экран убрали жестом или кнопкой «назад». Если его убрали мы сами (сменился чат или раздел), делать нечего.
  void _removed(Page<Object?> page) {
    final arguments = page.arguments;
    scheduleMicrotask(() {
      if (!mounted) return;
      if (arguments is int && account.conversation?.chatId == arguments) {
        hideKeyboard();
        account.closeChat();
      } else if (arguments is _Room && account.activeRoom == arguments.id) {
        account.leaveRoom();
      } else if (arguments is SettingsSection && _nav.section == arguments) {
        _nav.closeDetail();
      }
    });
  }

  // Часы сверху и полоска снизу — на фоне переписки: стеклянные шапка и поле ввода лежат поверх него
  Widget _chat(Widget child) => Builder(builder: (context) {
        final t = Tokens.of(context);
        return NativeBase(child: Material(color: t.chatBg, child: SafeArea(child: child)));
      });

  void _tab(int index) {
    final tab = SideTab.values[index];
    tick();
    SwipeRow.closeAll();
    // Повторное нажатие на открытую вкладку — в начало списка
    if (tab == _nav.tab && tab == SideTab.chats) _chats.currentState?.scrollToTop();
    _nav.open(tab);
  }

  Widget _root() => ListenableBuilder(
        listenable: Listenable.merge([account, widget.accounts, _nav]),
        builder: (context, _) {
          final t = Tokens.of(context);
          final media = MediaQuery.of(context);
          final drawerWidth = _drawerWidth = media.size.width < 370 ? media.size.width - 56 : 310.0;
          final unread = account.unreadTotal;
          // Высота панели вкладок с отступом: списки прокручиваются под неё
          final bar = GlassTabBar.margin(context) + GlassTabBar.height + 8;
          // У окна, а не у MediaQuery: Scaffold выше уже забрал высоту клавиатуры себе, и здесь она была бы нулём
          final keyboard = View.of(context).viewInsets.bottom > 0;

          return Material(
            color: t.sideBg,
            child: Stack(children: [
              Positioned.fill(
                child: MediaQuery(
                  data: media.copyWith(padding: media.padding.copyWith(bottom: keyboard ? 0 : bar)),
                  child: IndexedStack(index: _nav.tab.index, sizing: StackFit.expand, children: [
                    ChatListScreen(key: _chats, account: account, nav: _nav, onDrawer: _openDrawer),
                    ContactsScreen(account: account, nav: _nav, onDrawer: _openDrawer),
                    SettingsScreen(account: account, nav: _nav),
                  ]),
                ),
              ),
              if (account.calls.call != null) Positioned(left: 10, right: 10, bottom: bar + 8, child: CallDock(account: account)),
              if (!keyboard)
                Positioned(
                  left: 0,
                  right: 0,
                  // Системная панель сама отступает от краёв: ей отдаётся вся полоса у нижнего края
                  bottom: nativeUi ? 0 : GlassTabBar.margin(context),
                  height: nativeUi ? GlassTabBar.nativeHeight(context) : null,
                  child: Center(
                    child: GlassTabBar(
                      index: _nav.tab.index,
                      onTap: _tab,
                      items: [TabItem(AppIcon.bubble, 'Чаты', badge: unread), const TabItem(AppIcon.people, 'Контакты'), const TabItem(AppIcon.settings, 'Настройки')],
                    ),
                  ),
                ),
              // Потянуть от левого края — шторка идёт за пальцем
              if (_nav.tab != SideTab.settings)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: bar,
                  width: 18,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: (_) {
                      hideKeyboard();
                      SwipeRow.closeAll();
                    },
                    onHorizontalDragUpdate: _dragDrawer,
                    onHorizontalDragEnd: _releaseDrawer,
                  ),
                ),
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _drawer,
                  builder: (context, _) => IgnorePointer(
                    ignoring: _drawer.value == 0,
                    child: GestureDetector(
                      onTap: () => _settle(0),
                      onHorizontalDragUpdate: _dragDrawer,
                      onHorizontalDragEnd: _releaseDrawer,
                      child: ColoredBox(color: Colors.black.withValues(alpha: .25 * _drawer.value)),
                    ),
                  ),
                ),
              ),
              AnimatedBuilder(
                animation: _drawer,
                builder: (context, child) => Positioned(left: 8 + (_drawer.value - 1) * (drawerWidth + 40), top: 8, bottom: 8, width: drawerWidth, child: child!),
                child: GestureDetector(
                  onHorizontalDragUpdate: _dragDrawer,
                  onHorizontalDragEnd: _releaseDrawer,
                  // Углы повторяют скругление экрана, от которого панель отступает на 8 точек
                  child: Glass(
                    radius: media.padding.top > 40 ? 48 : kCardRadius,
                    opacity: .94,
                    child: Padding(
                      padding: EdgeInsets.only(top: (media.padding.top - 8).clamp(12, 200), bottom: (media.padding.bottom - 8).clamp(8, 100)),
                      child: Material(
                        type: MaterialType.transparency,
                        child: MobileDrawer(
                          account: account,
                          accounts: widget.accounts,
                          onClose: () => _settle(0),
                          onProfile: () => unawaited(profileDialog(context, account, account.userId, _nav)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          );
        },
      );
}

/// Метка страницы тем комнаты (номер чата занят страницей переписки).
class _Room {
  const _Room(this.id);

  final int id;
}
