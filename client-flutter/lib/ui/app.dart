import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import 'home_page.dart';
import 'login_page.dart';
import 'password_page.dart';

class ChatApp extends StatefulWidget {
  const ChatApp({super.key, required this.account});

  final AccountSession account;

  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> {
  // Фокус окна: собеседники видят «в сети» или «отошёл»
  late final _lifecycle = AppLifecycleListener(
    onStateChange: (state) => widget.account.viewing = state == AppLifecycleState.resumed,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  // Цвета — пока только акцент и фон; перенос всех токенов из CSS — этап 3
  ThemeData _theme(Brightness brightness) => ThemeData(
        colorSchemeSeed: brightness == Brightness.dark ? const Color(0xFF29D6B8) : const Color(0xFF1DA88C),
        brightness: brightness,
        scaffoldBackgroundColor: brightness == Brightness.dark ? const Color(0xFF10161D) : const Color(0xFFECE9E4),
      );

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Electron',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: ListenableBuilder(
          listenable: widget.account,
          builder: (context, _) => switch (widget.account.phase) {
            Phase.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
            Phase.signedOut => LoginPage(account: widget.account),
            Phase.passwordChange => PasswordPage(account: widget.account),
            Phase.signedIn => HomePage(account: widget.account),
          },
        ),
      );
}

/// Карточка по центру для входа и смены пароля.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
                    Text(title, style: Theme.of(context).textTheme.headlineSmall),
                    ...children,
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
