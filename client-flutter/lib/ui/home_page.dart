// Главное окно: боковая панель 376 и панель переписки, как в нынешнем клиенте. Размеры и отступы сняты с него.
import 'design/controls.dart';
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ha.dart';
import '../core/update.dart';
import 'ha_dialog.dart';
import '../core/account_session.dart';
import '../core/accounts.dart';
import '../core/appearance.dart';
import '../core/secret_chats.dart';
import '../core/socket.dart';
import '../core/uploads.dart';
import '../platform/app_shell.dart';
import '../smoke.dart';
import 'attach_strip.dart';
import 'chat_view.dart';
import 'diag_dialog.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'nav.dart';
import 'popup.dart';
import 'people_dialogs.dart';
import 'secret_ui.dart';
import 'folders.dart';
import 'guest_links.dart';
import 'announce.dart';
import 'call_links.dart';
import 'settings/panes.dart';
import 'sidebar.dart';
import 'update_dialog.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.account, this.accounts});

  final AccountSession account;
  /// Все учётные записи этого компьютера; null — одна (проверки).
  final Accounts? accounts;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _nav = Nav();
  StreamSubscription<UpdateWindow>? _updates;
  final _shownWindows = <UpdateWindow>{};

  // Окно обновления — одно каждого вида, сколько бы раз ни попросили
  Future<void> _updateWindow(UpdateWindow window) async {
    final updater = Updater.current;
    if (updater == null || !mounted || !_shownWindows.add(window)) return;
    await (window == UpdateWindow.forced ? forcedUpdateDialog(context, updater) : updateDialog(context, updater));
    _shownWindows.remove(window);
  }
  /// Над окном тащат файлы.
  var _dragging = false;

  // Файлы принимаются, когда открыт обычный чат (в секретном — по одному, на этапе секретных чатов)
  bool get _takesFiles => account.conversation != null && (!account.conversation!.secret || account.secrets.unlocked(account.conversation!.chatId));

  AccountSession get account => widget.account;

  StreamSubscription<String>? _notices;
  StreamSubscription<SecretRedeemed>? _secretRequests;
  StreamSubscription<int>? _opened;

  @override
  void initState() {
    super.initState();
    if (smokeEnabled) smokeCommand.addListener(_smoke);
    _notices = account.notices.listen((text) {
      if (mounted) showActionToast(context, text);
    });
    _opened = account.opened.listen((_) => _nav.open(SideTab.chats));
    _updates = Updater.current?.windows.listen(_updateWindow);
    _secretRequests = account.secretRequests.listen((request) {
      if (mounted) unawaited(showSecretRequest(context, account, request));
    });
  }

  // Действие, заказанное проверкой без человека (CHAT_SMOKE_DO)
  void _smoke() {
    // Команда относится к записи на экране
    if (widget.accounts != null && !identical(widget.accounts!.current.session, account)) return;
    final parts = (smokeCommand.value ?? '').split(':');
    if (parts.first == 'settings') {
      _nav.settings(SettingsSection.values.asNameMap()[parts.last] ?? SettingsSection.profile);
    } else if (parts.first == 'tab') {
      _nav.open(SideTab.values.asNameMap()[parts.last] ?? SideTab.chats);
    } else if (parts.first == 'call') {
      final chat = account.conversation?.chatId;
      if (chat != null) unawaited(account.calls.start(chat, parts.last == 'video'));
    } else if (parts.first == 'answer') {
      parts.last == 'no' ? account.calls.decline() : unawaited(account.calls.accept(parts.last == 'video'));
    } else if (parts.first == 'callend') {
      account.calls.hangup();
    } else if (parts.first == 'calltoggle') {
      account.calls.toggle(parts.last);
    } else if (parts.first == 'calllinks') {
      unawaited(callLinksDialog(context, account));
    } else if (parts.first == 'hidepanel') {
      toggleSidebar(account);
    } else if (parts.first == 'peek') {
      _peek(true);
    } else if (parts.first == 'quit') {
      unawaited(AppShell.current?.quit());
    } else if (parts.first == 'ha') {
      if (haSetup case final setup?) unawaited(haDialog(context, setup));
    } else if (parts.first == 'update') {
      unawaited(Updater.current?.check());
    } else if (parts.first == 'updateinstall') {
      unawaited(Updater.current?.install());
    } else if (parts.first == 'force') {
      account.onForceUpdate?.call(smokeCommand.value!.substring(6), null);
    } else if (parts.first == 'restart') {
      account.onForceRestart?.call();
    } else if (parts.first == 'diag') {
      unawaited(diagDialog(context));
    } else if (parts.first == 'autostart') {
      unawaited(AppShell.current?.setAutostart(parts.last == 'on').then((error) async => stdout.writeln('SMOKE автозапуск: ${await AppShell.current?.autostart()} $error')));
    } else if (parts.first == 'drag') {
      setState(() => _dragging = true);
    } else if (parts.first == 'popup') {
      account.announcements.onEvent({'type': 'announcement', 'text': 'Сегодня в 18:00 перезагрузка сервера. Сохраните черновики.'});
    } else if (parts.first == 'banner') {
      account.announcements.show({'id': 999999, 'text': 'Сегодня в 18:00 перезагрузка сервера. Сохраните черновики.', 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 900});
    } else if (parts.first == 'win') {
      final id = int.tryParse(parts.last) ?? 0;
      if (parts[1] == 'addcontact' || parts[1] == 'chatkind') _nav.open(SideTab.contacts);
      unawaited(switch (parts[1]) {
        'addcontact' => addContactDialog(context, account),
        'newchat' => newChatDialog(context, account, _nav),
        'newperson' => newChatDialog(context, account, _nav, step: 'person'),
        'newgroup' => newChatDialog(context, account, _nav, step: 'group'),
        'chatkind' => chatKindDialog(context, account, id, _nav),
        'profile' => profileDialog(context, account, id, _nav),
        'group' => groupDialog(context, account, id, _nav),
        'foldernew' => folderDialog(context, account),
        'guest' => guestLinksDialog(context, account, id, account.findChat(id)?.title(account.userId) ?? ''),
        'announce' => announceDialog(context, account),
        'anpick' => announceDialog(context, account, preset: 'pick'),
        'anpopupkind' => announceDialog(context, account, preset: 'popup'),
        _ => Future<void>.value(),
      });
    }
  }

  @override
  void dispose() {
    if (smokeEnabled) smokeCommand.removeListener(_smoke);
    _notices?.cancel();
    _secretRequests?.cancel();
    _opened?.cancel();
    _updates?.cancel();
    _peekTimer?.cancel();
    _nav.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return DropTarget(
      // Окна остальных учётных записей тоже построены, но не видны — им файлы не достаются
      enable: Visibility.of(context),
      onDragEntered: (_) {
        if (_takesFiles) setState(() => _dragging = true);
      },
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() => _dragging = false);
        if (!_takesFiles) return;
        unawaited(account.attachFiles(account.conversation!.chatId, [for (final f in details.files) UploadSource.file(f.path)], (text) {
          if (mounted) showActionToast(context, text);
        }));
      },
      child: Stack(children: [
      Positioned.fill(child: _columns(t)),
      ConnectionToast(visible: account.link != LinkState.online),
      Positioned.fill(child: AnnouncementLayer(account: account)),
      if (_dragging) const Positioned.fill(child: DropHint()),
    ]),
    );
  }

  /// Курсор у левого края: спрятанная панель выдвинута поверх переписки.
  var _peeking = false;
  Timer? _peekTimer;

  void _peek(bool show) {
    _peekTimer?.cancel();
    if (show) {
      if (!_peeking) setState(() => _peeking = true);
    } else {
      _peekTimer = Timer(const Duration(milliseconds: 120), () {
        // Меню шапки лежит вне панели: пока оно открыто, панель не прячем
        if (mounted && !headMenuVisible.value) setState(() => _peeking = false);
      });
    }
  }

  // Панель 376 и переписка; «Скрыть панель» убирает список за левый край, откуда он выезжает при наведении
  Widget _columns(Tokens t) => ListenableBuilder(
        listenable: appearance,
        builder: (context, _) {
          final hidden = appearance.hideSidebar;
          const slide = Duration(milliseconds: 220), curve = Cubic(.4, 0, .2, 1);
          return Stack(children: [
            AnimatedPositioned(
              duration: slide,
              curve: curve,
              left: hidden ? 10 : 396,
              top: 10,
              right: 10,
              bottom: 10,
              child: ListenableBuilder(
                listenable: _nav,
                builder: (context, _) => _nav.tab == SideTab.settings
                    ? _Panel(child: SettingsPane(account: account, section: _nav.section, addAccount: widget.accounts?.single == true ? null : widget.accounts?.add))
                    : _Panel(child: _main()),
              ),
            ),
            if (hidden)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 16,
                child: MouseRegion(
                  onEnter: (_) => _peek(true),
                  onExit: (_) => _peek(false),
                  child: Center(child: Text('›', style: uiText(16, 400, const Color(0x809CA3AF), line: 16), textScaler: TextScaler.noScaling)),
                ),
              ),
            AnimatedPositioned(
              duration: slide,
              curve: curve,
              left: !hidden || _peeking ? 10 : -392,
              top: 10,
              bottom: 10,
              width: 376,
              child: MouseRegion(
                onEnter: (_) => hidden ? _peek(true) : null,
                onExit: (_) => hidden ? _peek(false) : null,
                child: DecoratedBox(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: hidden && _peeking ? t.popShadow : null),
                  child: _side(t),
                ),
              ),
            ),
          ]);
        },
      );

  // Список чатов; с папками или пространствами слева встаёт полоса в той же ширине
  Widget _side(Tokens t) => ListenableBuilder(
        listenable: Listenable.merge([account, widget.accounts]),
        builder: (context, _) {
          final list = ListenableBuilder(listenable: _nav, builder: (context, _) => Sidebar(account: account, nav: _nav));
          if (!railShown(account, widget.accounts)) return _Panel(child: list);
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              width: 73,
              decoration: BoxDecoration(color: t.surf2, borderRadius: const BorderRadius.horizontal(left: Radius.circular(22)), boxShadow: t.panelShadow),
              child: Material(
                type: MaterialType.transparency,
                child: SideRail(account: account, accounts: widget.accounts, onProfile: () => unawaited(profileDialog(context, account, account.userId, _nav))),
              ),
            ),
            Expanded(child: _Panel(squareLeft: true, child: list)),
          ]);
        },
      );

  Widget _main() {
    final conversation = account.conversation;
    final chat = conversation == null ? null : account.findChat(conversation.chatId);
    // Комната открыта, тема не выбрана
    if (conversation == null || chat == null) return account.activeRoom != null ? const _EmptyState.topics() : const _EmptyState();
    return ChatView(key: ValueKey(chat.id), account: account, chat: chat, conversation: conversation);
  }
}

/// Плоская карточка панели: радиус 22 и мягкая тень.
class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.squareLeft = false});

  final bool squareLeft;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final radius = squareLeft ? const BorderRadius.horizontal(right: Radius.circular(22)) : BorderRadius.circular(22);
    return DecoratedBox(
      decoration: BoxDecoration(color: t.sideBg, borderRadius: radius, boxShadow: t.panelShadow),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState() : topics = false;
  const _EmptyState.topics() : topics = true;

  final bool topics;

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
          child: Ic(topics ? AppIcon.hash : AppIcon.bubble, size: 30, color: t.accent),
        ),
        const SizedBox(height: 12),
        if (topics)
          Text('Выберите тему', style: uiText(14, 400, t.text, line: 18), textScaler: TextScaler.noScaling)
        else ...[
          Text('Electron', style: uiText(18, 700, t.text, line: 23), textScaler: TextScaler.noScaling),
          const SizedBox(height: 12),
          Text('Выберите чат или создайте новый', style: uiText(13.5, 400, t.text2, line: 18), textScaler: TextScaler.noScaling),
        ],
      ]),
    );
  }
}

class ConnectionToast extends StatefulWidget {
  const ConnectionToast({super.key, required this.visible});

  final bool visible;

  @override
  State<ConnectionToast> createState() => _ConnectionToastState();
}

class _ConnectionToastState extends State<ConnectionToast> {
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
      // Ниже часов и выреза на телефоне
      top: shown ? 16 + MediaQuery.paddingOf(context).top : -60,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(isMobile ? 99 : 12), boxShadow: shown ? t.popShadow : null),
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
                    Spinner(color: t.accentFill, track: t.line)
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
