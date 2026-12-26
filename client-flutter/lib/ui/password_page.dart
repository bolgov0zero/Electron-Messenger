import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import 'app.dart';

/// Администратор выдал временный пароль: пока не сменён, дальше не пускаем.
class PasswordPage extends StatefulWidget {
  const PasswordPage({super.key, required this.account});

  final AccountSession account;

  @override
  State<PasswordPage> createState() => _PasswordPageState();
}

class _PasswordPageState extends State<PasswordPage> {
  final _old = TextEditingController(), _new = TextEditingController(), _again = TextEditingController();
  String? _error;
  var _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    if (_new.text != _again.text) {
      setState(() => _error = 'Новые пароли не совпадают');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.account.changePassword(_old.text, _new.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Widget _field(String label, TextEditingController controller, {bool focus = false}) => TextField(
        controller: controller,
        obscureText: true,
        autofocus: focus,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        onSubmitted: (_) => _submit(),
      );

  @override
  Widget build(BuildContext context) => FormCard(title: 'Смените пароль', children: [
        _field('Текущий пароль', _old, focus: true),
        _field('Новый пароль', _new),
        _field('Новый пароль ещё раз', _again),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        FilledButton(onPressed: _busy ? null : _submit, child: const Text('Сменить пароль')),
        TextButton(onPressed: () => widget.account.logout(intentional: true), child: const Text('Выйти')),
      ]);
}
