import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import 'app.dart';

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
    super.dispose();
  }

  Widget _field(String label, TextEditingController controller, {bool secret = false, bool focus = false, String? hint}) => TextField(
        controller: controller,
        obscureText: secret,
        autofocus: focus,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
        onSubmitted: (_) => _submit(),
      );

  @override
  Widget build(BuildContext context) {
    final known = widget.account.lastUsername.isNotEmpty;
    return FormCard(title: 'Вход', children: [
      _field('Сервер', _server, hint: 'chat.example.com или 192.168.1.2:3000', focus: widget.account.lastServer.isEmpty),
      _field('Логин', _username),
      _field('Пароль', _password, secret: true, focus: known),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Подключение…' : 'Войти')),
    ]);
  }
}
