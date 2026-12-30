import 'dart:async';

import 'mobile/mobile_home.dart';
import '../platform/mobile.dart';
import '../smoke.dart' show smokeInsets;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/account_session.dart';
import '../core/accounts.dart';
import '../core/appearance.dart';
import '../core/calls.dart' show Calls;
import '../calls/mobile_surface.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'home_page.dart';
import 'login_page.dart';
import 'password_page.dart';

/// Для окон, которые открывает не интерфейс, а система (ссылка на звонок).
final appNavigator = GlobalKey<NavigatorState>();

class ChatApp extends StatefulWidget {
  const ChatApp({super.key, required this.accounts, this.themeMode = ThemeMode.system});

  final Accounts accounts;
  final ThemeMode themeMode;

  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> {
  // Фокус окна: собеседники видят «в сети» или «отошёл»
  late final _lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      widget.accounts.focused = state == AppLifecycleState.resumed;
      // Телефон замораживает приложение в фоне: соединение после этого переоткрывается сразу
      if (!isMobile) return;
      if (state == AppLifecycleState.paused) _paused = DateTime.now();
      if (state == AppLifecycleState.resumed && _paused != null) {
        if (DateTime.now().difference(_paused!) > const Duration(seconds: 5)) {
          for (final e in widget.accounts.entries) {
            e.session.wake();
          }
        }
        _paused = null;
      }
    },
  );
  DateTime? _paused;

  // Сервер придерживает уведомления на телефон, пока человек за компьютером: говорим ему, когда тот отошёл
  static const _away = Duration(minutes: 3);
  var _touched = DateTime.now();
  Timer? _idleCheck;

  void _touch() {
    _touched = DateTime.now();
    if (widget.accounts.idle) widget.accounts.idle = false;
  }

  void _pointer(PointerEvent event) => _touch();

  bool _key(KeyEvent event) {
    _touch();
    return false;
  }

  // macOS: мышь у верхнего края — выезжает полоса шапки со светофором (tb-strip в нынешнем клиенте)
  static const _window = MethodChannel('app/window');
  var _titlebar = false;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    // «Отошёл от компьютера» на телефоне не бывает: свернули приложение — уже не смотрим
    _idleCheck = isMobile ? null : Timer.periodic(const Duration(seconds: 30), (_) {
      if (!widget.accounts.idle && DateTime.now().difference(_touched) >= _away) widget.accounts.idle = true;
    });
    _window.setMethodCallHandler((call) async {
      if (call.method == 'titlebar' && mounted) setState(() => _titlebar = call.arguments == true);
    });
  }

  @override
  void dispose() {
    _idleCheck?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    HardwareKeyboard.instance.removeHandler(_key);
    _lifecycle.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness brightness, Tokens t) => ThemeData(
        brightness: brightness,
        colorScheme: ColorScheme.fromSeed(seedColor: t.accent, brightness: brightness, surface: t.sideBg, primary: t.accent),
        scaffoldBackgroundColor: t.appBg,
        fontFamily: uiFontFamily,
        fontFamilyFallback: [...uiFontFallback, ...emojiFamilies],
        splashFactory: NoSplash.splashFactory,
        textSelectionTheme: TextSelectionThemeData(selectionColor: t.accent.withAlpha(0x55)),
        // Переходы и смахивание назад — как в iOS
        platform: isMobile ? TargetPlatform.iOS : null,
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => _app(),
      );

  Widget _app() => MaterialApp(
        navigatorKey: appNavigator,
        title: 'Electron',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light, Tokens.withAccent(false, appearance.accent)),
        darkTheme: _theme(Brightness.dark, Tokens.withAccent(true, appearance.accent)),
        // Проверка без человека задаёт тему сама
        themeMode: widget.themeMode != ThemeMode.system
            ? widget.themeMode
            : switch (appearance.theme) { ThemeChoice.light => ThemeMode.light, ThemeChoice.navy => ThemeMode.dark, _ => ThemeMode.system },
        scrollBehavior: const AppScrollBehavior(),
        builder: (context, child) {
          final t = Tokens.of(context);
          // Масштаб 80 и 90 %: всё окно рисуется крупнее и ужимается, как zoom в браузере
          final scale = appearance.scale / 100;
          var media = MediaQuery.of(context);
          // Проверка на компьютере: вырез сверху и полоска снизу, как у iPhone (CHAT_SMOKE_INSETS=59,34)
          if (smokeInsets case final insets?) media = media.copyWith(padding: insets, viewPadding: insets);
          // Телефон: свёрнутый звонок — полоса под часами, всё приложение сдвигается под неё. Обёртка стоит внутри MediaQuery
          // ниже: снаружи он заново задал бы отступы и отменил сдвиг
          final surface = Calls.surface;
          final content = surface is MobileCallSurface ? CallBarHost(surface: surface, child: child!) : child!;
          // Отступы под часы, полоску и клавиатуру — в тех же ужатых точках, а картинки — в настоящих пикселях
          final inner = scale == 1
              ? media
              : media.copyWith(
                  size: media.size / scale,
                  devicePixelRatio: media.devicePixelRatio * scale,
                  padding: media.padding / scale,
                  viewPadding: media.viewPadding / scale,
                  viewInsets: media.viewInsets / scale);
          final scaled = scale == 1
              ? MediaQuery(data: media, child: content)
              : FittedBox(
                  fit: BoxFit.fill,
                  child: SizedBox.fromSize(size: inner.size, child: MediaQuery(data: inner, child: content)),
                );
          // Значки в строке состояния читаются на фоне своей темы
          if (isMobile) {
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: t.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
              // Всплывающих подсказок на iPhone нет
              child: AppearanceScope(child: TooltipVisibility(visible: false, child: scaled)),
            );
          }
          return AppearanceScope(child: Stack(children: [
            scaled,
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              curve: const Cubic(.22, 1, .36, 1),
              top: _titlebar ? 0 : -30,
              left: 0,
              right: 0,
              height: 28,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: t.sideBg, border: Border(bottom: BorderSide(color: t.line)), boxShadow: _titlebar ? t.panelShadow : null),
                ),
              ),
            ),
          ]));
        },
        home: Scaffold(
          body: ListenableBuilder(
            listenable: widget.accounts,
            // Все записи остаются собранными: при переключении на месте и открытый чат, и прокрутка, и набранное
            builder: (context, _) => Stack(children: [
              for (final e in widget.accounts.entries)
                Positioned.fill(
                  key: ValueKey(e.id),
                  child: Visibility(
                    visible: identical(e, widget.accounts.current),
                    maintainState: true,
                    child: ExcludeFocus(excluding: !identical(e, widget.accounts.current), child: _account(e)),
                  ),
                ),
            ]),
          ),
        ),
      );

  Widget _account(AccountEntry e) => ListenableBuilder(
        listenable: e.session,
        builder: (context, _) {
          final page = switch (e.session.phase) {
            Phase.loading => const SizedBox.shrink(),
            Phase.signedOut => _padded(LoginPage(account: e.session)),
            Phase.passwordChange => _padded(PasswordPage(account: e.session)),
            Phase.signedIn => isMobile ? MobileHome(account: e.session, accounts: widget.accounts) : HomePage(account: e.session, accounts: widget.accounts),
          };
          if (!e.pending) return page;
          return Stack(children: [
            Positioned.fill(child: page),
            Positioned(top: 14 + (isMobile ? MediaQuery.paddingOf(context).top : 0), right: 14, child: _CloseLogin(onTap: widget.accounts.cancelAdd)),
          ]);
        },
      );
}

// Окна входа на телефоне не заходят под часы
Widget _padded(Widget page) => isMobile ? Builder(builder: (context) => ColoredBox(color: Tokens.of(context).surf2, child: SafeArea(child: page))) : page;

/// Крестик на окне входа новой записи: вернуться к прежней.
class _CloseLogin extends StatelessWidget {
  const _CloseLogin({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Tooltip(
      message: 'Закрыть',
      child: Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: hovered ? t.sel : t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Center(child: Ic(AppIcon.close, size: 16, color: hovered ? t.text : t.text2)),
        ),
      ),
    );
  }
}
