// Окно входа: копия .login-wrap нынешнего клиента (карточка 400, поля 46, отступы как там).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/ha.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'ha_dialog.dart';

class AuthCard extends StatelessWidget {
  const AuthCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Container(
          width: 400,
          padding: const EdgeInsets.fromLTRB(34, 34, 34, 22),
          decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    );
  }
}

/// Значок, название и подпись — верх карточки.
class AuthHeader extends StatelessWidget {
  const AuthHeader({super.key, required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Column(children: [
      Container(
        width: 60,
        height: 60,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(16)),
        child: const Ic(AppIcon.bubble, size: 28, color: Colors.white),
      ),
      const SizedBox(height: 14),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('ELECTRON', style: uiText(15, 700, t.text, line: 19, spacing: .9), textScaler: TextScaler.noScaling),
        const SizedBox(width: 6),
        Text('MESSENGER', style: uiText(15, 700, t.accentInk, line: 19, spacing: .9), textScaler: TextScaler.noScaling),
      ]),
      const SizedBox(height: 4),
      Text(subtitle, style: uiText(13, 400, t.text2, line: 17), textScaler: TextScaler.noScaling, textAlign: TextAlign.center),
      const SizedBox(height: 22),
    ]);
  }
}

class AuthError extends StatelessWidget {
  const AuthError(this.text, {super.key});

  final String? text;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 20),
        margin: const EdgeInsets.only(top: 12),
        alignment: Alignment.center,
        child: Text(text ?? '',
            style: uiText(12.5, 400, Tokens.of(context).danger, line: 16), textAlign: TextAlign.center, textScaler: TextScaler.noScaling),
      );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.account});

  final AccountSession account;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _server = TextEditingController(text: widget.account.lastServer);
  late final _username = TextEditingController(text: widget.account.lastUsername);
  final _password = TextEditingController();
  final _usernameFocus = FocusNode(), _passwordFocus = FocusNode();
  String? _error;
  var _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.account.login(_server.text, _username.text, _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  void dispose() {
    _server.dispose();
    _username.dispose();
    _password.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final copy = uiText(11.5, 400, t.muted, line: 15);
    final card = AuthCard(children: [
      const AuthHeader(subtitle: 'Корпоративный мессенджер'),
      LabeledField(label: 'Адрес сервера', controller: _server, placeholder: '192.168.1.10:3000', onSubmitted: _usernameFocus.requestFocus),
      const SizedBox(height: 12),
      LabeledField(label: 'Логин', controller: _username, placeholder: 'username', focusNode: _usernameFocus, onSubmitted: _passwordFocus.requestFocus),
      const SizedBox(height: 12),
      LabeledField(
          label: 'Пароль', controller: _password, placeholder: '••••••••', secret: true, onSubmitted: _submit, focusNode: _passwordFocus),
      const SizedBox(height: 18),
      PrimaryButton(label: _busy ? 'Подключение...' : 'Войти', onTap: _busy ? null : _submit),
      AuthError(_error),
      const SizedBox(height: 6),
      Text.rich(
        // Отступы вокруг сердца — как у .cp-h в нынешнем клиенте
        TextSpan(style: copy, children: [
          const TextSpan(text: 'w/'),
          const WidgetSpan(child: SizedBox(width: 5)),
          ...emojiSpans('❤️', copy),
          const WidgetSpan(child: SizedBox(width: 5)),
          const TextSpan(text: 'by bolgov0zero · v$clientVersion'),
        ]),
        textAlign: TextAlign.center,
        textScaler: TextScaler.noScaling,
      ),
    ]);
    final setup = haSetup;
    if (setup == null) return card;
    final on = setup.current != null;
    const green = Color(0xFF22C55E);
    return Stack(children: [
      Positioned.fill(child: card),
      // Кнопка «Высокая доступность» в правом верхнем углу (#ha-toggle-btn)
      Positioned(
        top: 16,
        right: 16,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => unawaited(haDialog(context, setup)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                color: on ? green.withValues(alpha: .07) : t.sideBg,
                border: Border.all(color: on ? green.withValues(alpha: .35) : t.text.withValues(alpha: .08)),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Ic(haShield, size: 15, color: on ? green : t.muted),
                const SizedBox(width: 7),
                Text(on ? 'Высокая доступность: ${setup.current}:\\' : 'Высокая доступность',
                    style: uiText(12, 600, on ? green : t.muted, line: 15), textScaler: TextScaler.noScaling),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
