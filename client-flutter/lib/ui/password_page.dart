// Смена временного пароля. В нынешнем клиенте такого окна нет (сервер просто не пускает дальше),
// поэтому оно сделано в точности как окно входа.
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import 'design/controls.dart';
import 'design/tokens.dart';
import 'login_page.dart';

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

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return AuthCard(children: [
      const AuthHeader(subtitle: 'Смените временный пароль'),
      LabeledField(label: 'Текущий пароль', controller: _old, secret: true, autofocus: true, onSubmitted: _submit),
      const SizedBox(height: 12),
      LabeledField(label: 'Новый пароль', controller: _new, secret: true, onSubmitted: _submit),
      const SizedBox(height: 12),
      LabeledField(label: 'Новый пароль ещё раз', controller: _again, secret: true, onSubmitted: _submit),
      const SizedBox(height: 18),
      PrimaryButton(label: 'Сменить пароль', onTap: _busy ? null : _submit),
      AuthError(_error),
      const SizedBox(height: 6),
      Center(
        child: Hover(
          onTap: () => widget.account.logout(intentional: true),
          builder: (context, hovered) => Text('Выйти', style: uiText(12.5, 600, hovered ? t.text : t.muted)),
        ),
      ),
    ]);
  }
}
