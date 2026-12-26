import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/account_session.dart';
import '../core/appearance.dart';
import 'design/controls.dart';
import 'design/tokens.dart';
import 'home_page.dart';
import 'login_page.dart';
import 'password_page.dart';

class ChatApp extends StatefulWidget {
  const ChatApp({super.key, required this.account, this.themeMode = ThemeMode.system});

  final AccountSession account;
  final ThemeMode themeMode;

  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> {
  // Фокус окна: собеседники видят «в сети» или «отошёл»
  late final _lifecycle = AppLifecycleListener(
    onStateChange: (state) => widget.account.viewing = state == AppLifecycleState.resumed,
  );

  // macOS: мышь у верхнего края — выезжает полоса шапки со светофором (tb-strip в нынешнем клиенте)
  static const _window = MethodChannel('app/window');
  var _titlebar = false;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _window.setMethodCallHandler((call) async {
      if (call.method == 'titlebar' && mounted) setState(() => _titlebar = call.arguments == true);
    });
  }

  @override
  void dispose() {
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
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => _app(),
      );

  Widget _app() => MaterialApp(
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
          final media = MediaQuery.of(context);
          final scaled = scale == 1
              ? child!
              : FittedBox(
                  fit: BoxFit.fill,
                  child: SizedBox.fromSize(size: media.size / scale, child: MediaQuery(data: media.copyWith(size: media.size / scale), child: child!)),
                );
          return Stack(children: [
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
          ]);
        },
        home: Scaffold(
          body: ListenableBuilder(
            listenable: widget.account,
            builder: (context, _) => switch (widget.account.phase) {
              Phase.loading => const SizedBox.shrink(),
              Phase.signedOut => LoginPage(account: widget.account),
              Phase.passwordChange => PasswordPage(account: widget.account),
              Phase.signedIn => HomePage(account: widget.account),
            },
          ),
        ),
      );
}
