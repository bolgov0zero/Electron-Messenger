// Разделы настроек в основной области (.cs-pane): заголовок и прокручиваемое тело.
import '../mobile/notify_link.dart';
import '../mobile/ios.dart';
import '../../platform/media_picker.dart';
import '../../platform/mobile.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/flag.dart';
import '../../core/update.dart';
import '../../core/appearance.dart';
import '../../core/format.dart';
import '../../platform/app_shell.dart';
import '../../platform/image_tools.dart';
import '../../platform/sound.dart';
import '../design/avatar.dart';
import '../design/controls.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../diag_dialog.dart';
import '../folders.dart';
import '../dialogs.dart';
import '../nav.dart';
import 'appearance_pane.dart';
import 'calls_pane.dart';
import 'data_pane.dart';
import 'kit.dart';

class SettingsPane extends StatelessWidget {
  const SettingsPane({super.key, required this.account, required this.section, this.addAccount, this.bare = false});

  /// Телефон: без своего заголовка — он в шапке страницы.
  final bool bare;

  final AccountSession account;
  final SettingsSection section;
  /// «Добавить учётную запись»; null — недоступно.
  final VoidCallback? addAccount;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final body = switch (section) {
      SettingsSection.profile => ProfilePane(account: account, addAccount: addAccount),
      SettingsSection.general => GeneralPane(account: account),
      SettingsSection.appearance => const AppearancePane(),
      SettingsSection.blocks => BlocksPane(account: account),
      SettingsSection.modules => ModulesPane(account: account),
      SettingsSection.calls => CallsPane(account: account),
      SettingsSection.folders => FoldersPane(account: account),
      SettingsSection.data => const DataPane(),
      SettingsSection.update => const UpdatePane(),
    };
    if (bare) {
      final bottom = MediaQuery.paddingOf(context).bottom + 28;
      return Material(
        key: ValueKey(section),
        type: MaterialType.transparency,
        child: section == SettingsSection.appearance
            ? body
            : SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                // Сверху — место под стеклянную шапку
                padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 12, 16, bottom),
                child: body),
      );
    }
    return Column(key: ValueKey(section), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(section.label, style: uiText(22, 700, t.text, line: 28), textScaler: TextScaler.noScaling),
              const SizedBox(height: 2),
              Text(section.about, style: uiText(13, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
            ]),
          ),
          if (section == SettingsSection.appearance) SettingsButton(isMobile ? 'Сбросить' : 'Вернуть по умолчанию', key: const ValueKey('appearance-reset'), onTap: resetAppearance),
        ]),
      ),
      Expanded(
        child: Material(
          type: MaterialType.transparency,
          // «Внешний вид» прокручивает настройки и образец по отдельности
          child: section == SettingsSection.appearance ? body : SingleChildScrollView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 28), child: body),
        ),
      ),
    ]);
  }
}

/// Карточки раздела друг под другом с промежутком 18.
class Blocks extends StatelessWidget {
  const Blocks(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (final (i, child) in children.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 18), child: child),
      ]);
}

Widget _group(String title, List<Widget> rows) =>
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [GroupTitle(title), SettingsCard(children: rows)]);

// ── Профиль ──

class ProfilePane extends StatefulWidget {
  const ProfilePane({super.key, required this.account, this.addAccount});

  final AccountSession account;
  final VoidCallback? addAccount;

  @override
  State<ProfilePane> createState() => _ProfilePaneState();
}

class _ProfilePaneState extends State<ProfilePane> {
  late final _name = TextEditingController(text: account.session?.displayName ?? '');
  final _old = TextEditingController(), _new = TextEditingController(), _again = TextEditingController();
  var _nameMessage = '';
  var _nameOk = false;
  var _busy = false;
  var _passwordOpen = false, _passwordShown = false, _passwordDone = false;
  var _passwordError = '';

  AccountSession get account => widget.account;

  /// Имя, что стоит в поле без правок человека.
  late var _known = account.session?.displayName ?? '';

  // Имя сменили на другом устройстве или в админке: нетронутое поле следует за ним, иначе «Сохранить» вернуло бы старое
  @override
  void didUpdateWidget(ProfilePane old) {
    super.didUpdateWidget(old);
    final current = account.session?.displayName ?? '';
    if (current == _known) return;
    if (_name.text == _known) _name.text = current;
    _known = current;
  }

  @override
  void dispose() {
    _name.dispose();
    _old.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    final file = await pickImage();
    if (file == null) return;
    final jpeg = await avatarJpeg(await file.readAsBytes());
    final error = jpeg == null ? 'Не удалось прочитать картинку' : await account.uploadAvatar(jpeg);
    if (error != null && mounted) showActionToast(context, error);
  }

  Future<void> _saveName() async {
    final name = _name.text.trim();
    if (name.isEmpty || name == account.session!.displayName || _busy) return;
    setState(() => _busy = true);
    final error = await account.saveName(name);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _nameOk = error == null;
      _nameMessage = error ?? 'Имя сохранено — его увидят все собеседники';
    });
  }

  bool get _ready => _old.text.isNotEmpty && _new.text.length >= 6 && _new.text == _again.text && _new.text != _old.text;

  Future<void> _savePassword() async {
    if (!_ready || _busy) return;
    setState(() => _busy = true);
    final error = await account.changeOwnPassword(_old.text, _new.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (error != null) {
        _passwordError = error;
      } else {
        _passwordOpen = false;
        _passwordDone = true;
        _old.clear();
        _new.clear();
        _again.clear();
      }
    });
  }

  void _togglePassword() => setState(() {
        _passwordOpen = !_passwordOpen;
        _passwordDone = _passwordShown = false;
        _passwordError = '';
        _old.clear();
        _new.clear();
        _again.clear();
      });

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) showActionToast(context, 'Скопировано: $value');
  }

  // Что не так с паролем (csPwMsg)
  (String, bool)? _passwordMessage() {
    if (_passwordError.isNotEmpty) return (_passwordError, false);
    final a = _new.text, b = _again.text;
    if (a.isNotEmpty && a.length < 6) {
      final n = 6 - a.length;
      return ('Ещё $n ${n == 1 ? 'символ' : n < 5 ? 'символа' : 'символов'} до минимума', false);
    }
    if (a.isNotEmpty && _old.text.isNotEmpty && a == _old.text) return ('Новый пароль совпадает с текущим', false);
    if (b.isNotEmpty && a != b) return ('Пароли не совпадают', false);
    if (b.isNotEmpty) return ('Пароли совпадают', true);
    return null;
  }

  Widget _strength(Tokens t) {
    final p = _new.text;
    var level = 0;
    var label = '';
    if (p.isNotEmpty) {
      if (p.length < 6) {
        level = 1;
        label = 'коротковат';
      } else {
        level = 1;
        if (p.length >= 10) level++;
        if (RegExp(r'[A-ZА-ЯЁ]').hasMatch(p) && RegExp(r'[a-zа-яё]').hasMatch(p)) level++;
        if (RegExp(r'\d').hasMatch(p) && RegExp(r'[^\wА-Яа-яЁё]').hasMatch(p)) level++;
        label = const ['', 'слабый', 'средний', 'хороший', 'надёжный'][level];
      }
    }
    final color = level <= 1 ? t.danger : level == 2 ? const Color(0xFFE0A100) : const Color(0xFF2BB673);
    return Row(children: [
      for (var i = 1; i <= 4; i++)
        Expanded(
          child: Container(height: 4, margin: const EdgeInsets.only(right: 4), decoration: BoxDecoration(color: i <= level ? color : t.surf2, borderRadius: BorderRadius.circular(2))),
        ),
      SizedBox(
          width: 110,
          child: Text(label.isEmpty ? 'Надёжность' : 'Пароль $label', textAlign: TextAlign.right, style: uiText(11, 400, t.text2, line: 14), textScaler: TextScaler.noScaling)),
    ]);
  }

  /// Телефон: как «Учётная запись» в настройках iOS.
  Widget _phone(BuildContext context) {
    final t = Tokens.of(context);
    final s = account.session!;
    final name = _name.text.trim();
    final serverId = s.user['server_id'] as String?;
    final links = [('Внутренняя', '@${s.username}'), if (serverId != null && serverId.isNotEmpty) ('Внешняя', '@$serverId:${s.username}')];
    final tag = s.user['tag'] as String?;
    final message = _passwordMessage();
    Widget eye() => Press(
          dim: true,
          onTap: () => setState(() => _passwordShown = !_passwordShown),
          child: SizedBox(width: 36, height: 44, child: Center(child: Ic(_passwordShown ? AppIcon.eyeOff : AppIcon.eye, size: 19, color: t.muted))),
        );
    return Blocks([
      Column(children: [
        Press(
          dim: true,
          onTap: () => unawaited(_photo()),
          child: Column(children: [
            Avatar(size: 100, fontSize: 34, letters: initials(s.displayName), color: avatarColorName(s.userId, tag), url: account.avatarUrl('users', s.userId)),
            const SizedBox(height: 10),
            Text('Изменить фото', style: uiText(15, 400, t.accentInk, line: 20), textScaler: TextScaler.noScaling),
          ]),
        ),
      ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const GroupTitle('Имя'),
        SettingsCard(children: [
          IosFieldRow(controller: _name, maxLength: 40, placeholder: 'Как вас видят в чатах', onChanged: (_) => setState(() => _nameMessage = ''), onSubmitted: () => unawaited(_saveName())),
          if (name.isNotEmpty && name != s.displayName) IosRow(_busy && !_passwordOpen ? 'Сохраняю…' : 'Сохранить имя', color: t.accentInk, onTap: _busy ? null : () => unawaited(_saveName())),
        ]),
        const SizedBox(height: 8),
        SettingsHint(name.isEmpty
            ? 'Имя не может быть пустым'
            : (_nameMessage.isNotEmpty ? _nameMessage : 'Логин @${s.username} не меняется — его задаёт администратор.')),
      ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const GroupTitle('Ссылка на профиль'),
        SettingsCard(children: [
          for (final (label, value) in links) IosRow(label, value: value, trailing: Ic(AppIcon.copy, size: 18, color: t.accentInk), onTap: () => unawaited(_copy(value))),
        ]),
        const SizedBox(height: 8),
        SettingsHint(links.length > 1
            ? 'Внутреннюю называйте коллегам на вашем сервере, внешнюю людям с других серверов.'
            : 'Внешняя ссылка появится, когда администратор настроит федерацию сервера.'),
      ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const GroupTitle('Безопасность'),
        SettingsCard(children: [
          if (!_passwordOpen)
            IosRow('Сменить пароль', chevron: true, onTap: _togglePassword)
          else ...[
            IosFieldRow(controller: _old, placeholder: 'Текущий пароль', secret: !_passwordShown, autofocus: true, trailing: eye(), onChanged: (_) => setState(() => _passwordError = '')),
            IosFieldRow(controller: _new, placeholder: 'Новый пароль', secret: !_passwordShown, onChanged: (_) => setState(() => _passwordError = '')),
            IosFieldRow(
                controller: _again, placeholder: 'Повторите новый пароль', secret: !_passwordShown, onChanged: (_) => setState(() => _passwordError = ''), onSubmitted: () => unawaited(_savePassword())),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: _strength(t)),
            Opacity(opacity: _ready && !_busy ? 1 : .4, child: IosRow(_busy ? 'Сохраняю…' : 'Сохранить пароль', color: t.accentInk, onTap: _ready && !_busy ? () => unawaited(_savePassword()) : null)),
            IosRow('Отмена', color: t.accentInk, onTap: _togglePassword),
          ],
        ]),
        const SizedBox(height: 8),
        SettingsHint(message?.$1 ?? (_passwordDone ? 'Пароль изменён' : (_passwordOpen ? 'Введите текущий пароль и придумайте новый — от 6 символов' : 'Меняется здесь же, без администратора'))),
      ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const GroupTitle('Сервер'),
        SettingsCard(children: [IosRow('Адрес', value: s.server, trailing: Ic(AppIcon.copy, size: 18, color: t.accentInk), onTap: () => unawaited(_copy(s.server)))]),
      ]),
      if (widget.addAccount != null)
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SettingsCard(children: [IosRow('Добавить учётную запись', color: t.accentInk, onTap: widget.addAccount)]),
          const SizedBox(height: 8),
          const SettingsHint('Вторая запись на этом или другом сервере — обе работают одновременно'),
        ]),
      SettingsCard(children: [
        IosRow('Выйти', color: t.danger, center: true, onTap: () async {
          if (await confirmDialog(context, 'Выйти из учётной записи? На этом iPhone понадобится снова ввести логин и пароль.', ok: 'Выйти')) {
            unawaited(account.logout(intentional: true));
          }
        }),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (isMobile) return _phone(context);
    final t = Tokens.of(context);
    final s = account.session!;
    final name = _name.text.trim();
    final serverId = s.user['server_id'] as String?;
    final links = [('Внутренняя', '@${s.username}'), if (serverId != null && serverId.isNotEmpty) ('Внешняя', '@$serverId:${s.username}')];
    final tag = s.user['tag'] as String?;
    final message = _passwordMessage();
    Widget eye() => Hover(
          onTap: () => setState(() => _passwordShown = !_passwordShown),
          builder: (context, hovered) => SizedBox(width: 30, height: 30, child: Center(child: Ic(_passwordShown ? AppIcon.eyeOff : AppIcon.eye, size: 16, color: hovered ? t.text : t.text2))),
        );
    return Blocks([
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Hover(
            onTap: () => unawaited(_photo()),
            builder: (context, hovered) => SizedBox(
              width: 72,
              height: 72,
              child: Stack(clipBehavior: Clip.none, children: [
                Avatar(size: 72, fontSize: 24, letters: initials(s.displayName), color: avatarColorName(s.userId, tag), url: account.avatarUrl('users', s.userId)),
                Positioned(
                  right: -2,
                  bottom: -3,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: t.accentFill, shape: BoxShape.circle, border: Border.all(color: t.sideBg.withValues(alpha: .85), width: 3)),
                    child: const Center(child: Ic(AppIcon.pencil, size: 12, color: Colors.white)),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.displayName, style: uiText(20, 700, t.text, line: 26), textScaler: TextScaler.noScaling),
              Text('@${s.username}', style: uiText(13, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
            ]),
          ),
        ]),
      ),
      _group('Ссылка на профиль', [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (label, value) in links)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Hover(
                  onTap: () => unawaited(_copy(value)),
                  builder: (context, hovered) => Container(
                    height: 40,
                    padding: const EdgeInsets.only(left: 14, right: 8),
                    decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Text(label.toUpperCase(), style: uiText(11, 700, t.muted, line: 14, spacing: .4), textScaler: TextScaler.noScaling),
                      const SizedBox(width: 10),
                      Expanded(child: Text(value, style: uiText(13, 600, t.text, line: 17), textScaler: TextScaler.noScaling)),
                      SizedBox(width: 32, height: 32, child: Center(child: Ic(AppIcon.copy, size: 16, color: hovered ? t.text : t.text2))),
                    ]),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 4),
              child: Text(
                  links.length > 1
                      ? 'Внутреннюю называйте коллегам на вашем сервере, внешнюю людям с других серверов.'
                      : 'Внешняя ссылка появится, когда администратор настроит федерацию сервера.',
                  style: uiText(12, 400, t.text2, line: 16),
                  textScaler: TextScaler.noScaling),
            ),
          ]),
        ),
      ]),
      _group('Имя', [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RowText('Как вас видят в чатах', 'Логин @${s.username} не меняется — его задаёт администратор.'),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: SettingsField(
                  controller: _name,
                  maxLength: 40,
                  bad: name.isEmpty,
                  onChanged: (_) => setState(() => _nameMessage = ''),
                  onSubmitted: () => unawaited(_saveName()),
                  trailing: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text('${_name.text.characters.length}/40', style: uiText(11, 400, t.muted, line: 14), textScaler: TextScaler.noScaling),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SettingsButton(_busy && !_passwordOpen ? 'Сохраняю…' : 'Сохранить',
                  kind: ButtonKind.solid, onTap: name.isNotEmpty && name != s.displayName && !_busy ? () => unawaited(_saveName()) : null),
            ]),
            if (name.isEmpty || _nameMessage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(name.isEmpty ? 'Имя не может быть пустым' : _nameMessage,
                    style: uiText(12, 400, name.isNotEmpty && _nameOk ? t.accentInk : t.danger, line: 16), textScaler: TextScaler.noScaling),
              ),
          ]),
        ),
      ]),
      _group('Безопасность', [
        SettingsRow(
          title: 'Пароль',
          about: _passwordDone ? 'Пароль изменён' : (_passwordOpen ? 'Введите текущий пароль и придумайте новый — от 6 символов' : 'Меняется здесь же, без администратора'),
          aboutColor: _passwordDone ? t.accentInk : null,
          trailing: _passwordOpen ? null : SettingsButton('Сменить пароль', icon: AppIcon.lock, onTap: _togglePassword),
        ),
        if (_passwordOpen)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SettingsField(controller: _old, placeholder: 'Текущий пароль', secret: !_passwordShown, autofocus: true, trailing: eye(), onChanged: (_) => setState(() => _passwordError = '')),
              const SizedBox(height: 12),
              SettingsField(controller: _new, placeholder: 'Новый пароль', secret: !_passwordShown, onChanged: (_) => setState(() => _passwordError = '')),
              const SizedBox(height: 12),
              _strength(t),
              const SizedBox(height: 12),
              SettingsField(
                  controller: _again,
                  placeholder: 'Повторите новый пароль',
                  secret: !_passwordShown,
                  bad: _again.text.isNotEmpty && _again.text != _new.text,
                  onChanged: (_) => setState(() => _passwordError = ''),
                  onSubmitted: () => unawaited(_savePassword())),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(message.$1, style: uiText(12, 400, message.$2 ? t.accentInk : t.danger, line: 16), textScaler: TextScaler.noScaling),
                ),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                SettingsButton('Отмена', onTap: _togglePassword),
                const SizedBox(width: 8),
                SettingsButton(_busy ? 'Сохраняю…' : 'Сохранить пароль', kind: ButtonKind.solid, onTap: _ready && !_busy ? () => unawaited(_savePassword()) : null),
              ]),
            ]),
          ),
      ]),
      _group('Сервер', [
        SettingsRow(title: 'Адрес сервера', about: s.server, trailing: SettingsButton('Скопировать', icon: AppIcon.copy, onTap: () => unawaited(_copy(s.server)))),
      ]),
      if (widget.addAccount != null)
        _group('Учётные записи', [
          SettingsRow(
              title: 'Добавить учётную запись',
              about: 'Вторая запись на этом или другом сервере — обе работают одновременно',
              trailing: SettingsButton('Добавить', onTap: widget.addAccount)),
        ]),
      SettingsCard(children: [
        SettingsRow(
          title: 'Выйти из аккаунта',
          titleColor: t.danger,
          about: isMobile ? 'На этом iPhone понадобится снова ввести логин и пароль' : 'На этом компьютере понадобится снова ввести логин и пароль',
          trailing: SettingsButton('Выйти', kind: ButtonKind.danger, icon: AppIcon.leave, onTap: () => unawaited(account.logout(intentional: true))),
        ),
      ]),
    ]);
  }
}

// ── Основные ──

/// Выбор времени тихих часов; возвращает минуты от полуночи.
class _TimeDialog extends StatefulWidget {
  const _TimeDialog({required this.title, required this.minutes});

  final String title;
  final int minutes;

  @override
  State<_TimeDialog> createState() => _TimeDialogState();
}

class _TimeDialogState extends State<_TimeDialog> {
  static String _two(int n) => n.toString().padLeft(2, '0');

  late final _hours = TextEditingController(text: _two(widget.minutes ~/ 60));
  late final _minutes = TextEditingController(text: _two(widget.minutes % 60));

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  /// null — введено не время.
  int? get _value {
    final h = int.tryParse(_hours.text), m = int.tryParse(_minutes.text);
    return h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59 ? null : h * 60 + m;
  }

  void _done() {
    if (_value case final value?) Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Зашли в поле — набранное заменяет прежние цифры целиком
    Widget field(TextEditingController c, {bool first = false}) => SizedBox(
        width: 72,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (on) {
            if (!on) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
            });
          },
          child: SettingsField(controller: c, maxLength: 2, autofocus: first, bad: _value == null, onChanged: (_) => setState(() {}), onSubmitted: _done),
        ));
    return Container(
      width: 300,
      padding: const EdgeInsets.all(20),
      decoration: modalCard(t),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.title, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
        const SizedBox(height: 16),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          field(_hours, first: true),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(':', style: uiText(18, 700, t.text, line: 22), textScaler: TextScaler.noScaling)),
          field(_minutes),
        ]),
        const SizedBox(height: 18),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          SettingsButton('Отмена', onTap: () => Navigator.of(context).pop()),
          const SizedBox(width: 8),
          SettingsButton('Готово', kind: ButtonKind.solid, onTap: _value == null ? null : _done),
        ]),
      ]),
    );
  }
}

class GeneralPane extends StatelessWidget {
  const GeneralPane({super.key, required this.account});

  final AccountSession account;

  Future<void> _save(BuildContext context, Map<String, dynamic> part) async {
    final error = await account.savePushPrefs(part);
    if (error != null && context.mounted) showActionToast(context, error);
  }

  Widget _phoneNotices(BuildContext context, Map<String, dynamic> prefs, bool sound, bool quiet) {
    final t = Tokens.of(context);
    Widget time(String key, String title) {
      final minutes = (prefs[key] as num?)?.toInt() ?? 0;
      return IosRow(title, value: '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}', valueColor: t.accentInk, onTap: () async {
        final picked = await pickTime(context, minutes, title: title);
        if (picked != null && context.mounted) await _save(context, {key: picked});
      });
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _group('Уведомления', [
        SettingsRow(
          title: 'Звук сообщений',
          trailing: SettingsSwitch(
              key: const ValueKey('sound'),
              value: sound,
              onChanged: (v) {
                account.setPreference('sound', v);
                account.refresh();
              }),
        ),
        if (sound) IosRow('Прослушать сигнал', color: t.accentInk, onTap: () => unawaited(playNotificationSound())),
        IosRow('Уведомления на этом iPhone', chevron: true, onTap: () => unawaited(notifyLinkDialog(context, account))),
        SettingsRow(
          title: 'Показывать текст',
          trailing: SettingsSwitch(key: const ValueKey('show-text'), value: prefs['show_text'] != false, onChanged: (v) => unawaited(_save(context, {'show_text': v}))),
        ),
      ]),
      const SizedBox(height: 8),
      const SettingsHint('Если экран виден посторонним, выключите показ текста: в уведомлении будет только «Новое сообщение».'),
      const SizedBox(height: 18),
      SettingsCard(children: [
        SettingsRow(
          title: 'Тихие часы',
          trailing: SettingsSwitch(
              key: const ValueKey('quiet'),
              value: quiet,
              onChanged: (v) => unawaited(_save(context, v ? {'quiet_from': 22 * 60, 'quiet_to': 8 * 60} : {'quiet_from': null, 'quiet_to': null}))),
        ),
        if (quiet) time('quiet_from', 'Начало'),
        if (quiet) time('quiet_to', 'Конец'),
      ]),
      const SizedBox(height: 8),
      const SettingsHint('В выбранные часы уведомлений и звука нет, сообщения никуда не пропадают.'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = account.pushPrefs;
    final sound = account.soundEnabled;
    final quiet = prefs['quiet_from'] != null;
    Widget time(String key) {
      final t = Tokens.of(context);
      final minutes = (prefs[key] as num?)?.toInt() ?? 0;
      final label = '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
      return Hover(
        onTap: () async {
          final picked = await showModal<int>(context, (_) => _TimeDialog(title: key == 'quiet_from' ? 'Начало тихих часов' : 'Конец тихих часов', minutes: minutes));
          if (picked != null && context.mounted) await _save(context, {key: picked});
        },
        builder: (context, hovered) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(8), border: Border.all(color: dividerColor(t))),
          child: Text(label, style: tabular(uiText(13.5, 400, t.text, line: 18)), textScaler: TextScaler.noScaling),
        ),
      );
    }

    return Blocks([
      if (isMobile)
        _phoneNotices(context, prefs, sound, quiet)
      else
      _group('Уведомления', [
        SettingsRow(
          title: 'Звук сообщений',
          about: 'Короткий сигнал, когда приходит новое сообщение',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            // На телефоне «Прослушать» — отдельной строкой ниже
            if (!isMobile) SettingsButton('Прослушать', icon: AppIcon.play, small: true, onTap: sound ? () => unawaited(playNotificationSound()) : null),
            if (!isMobile) const SizedBox(width: 8),
            SettingsSwitch(
                key: const ValueKey('sound'),
                value: sound,
                onChanged: (v) {
                  account.setPreference('sound', v);
                  account.refresh();
                }),
          ]),
        ),
        if (isMobile && sound)
          Press(
            onTap: () => unawaited(playNotificationSound()),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Builder(builder: (context) => Text('Прослушать сигнал', style: uiText(17, 400, Tokens.of(context).accentInk, line: 22), textScaler: TextScaler.noScaling)),
            ),
          ),
        SettingsRow(
          title: 'Показывать текст сообщения',
          about: 'Выключите, если экран виден посторонним: в уведомлении будет только «Новое сообщение»',
          trailing: SettingsSwitch(key: const ValueKey('show-text'), value: prefs['show_text'] != false, onChanged: (v) => unawaited(_save(context, {'show_text': v}))),
        ),
        SettingsRow(
          title: 'Тихие часы',
          about: quiet ? 'В это время уведомлений и звука нет, сообщения никуда не пропадают' : 'В выбранные часы уведомлений и звука нет',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (quiet) ...[time('quiet_from'), const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–')), time('quiet_to'), const SizedBox(width: 8)],
            SettingsSwitch(
                key: const ValueKey('quiet'),
                value: quiet,
                onChanged: (v) => unawaited(_save(context, v ? {'quiet_from': 22 * 60, 'quiet_to': 8 * 60} : {'quiet_from': null, 'quiet_to': null}))),
          ]),
        ),
      ]),
      _AppGroup(account: account),
      _group('Журнал работы', [
        SettingsRow(
          title: 'Журнал событий',
          about: 'Учётные записи, соединения с сервером и обновления — пригодится, если что-то работает не так',
          trailing: SettingsButton('Открыть журнал', onTap: () => unawaited(diagDialog(context))),
        ),
      ]),
    ]);
  }
}

class _AppGroup extends StatefulWidget {
  const _AppGroup({required this.account});

  final AccountSession account;

  @override
  State<_AppGroup> createState() => _AppGroupState();
}

class _AppGroupState extends State<_AppGroup> {
  var _autostart = false;

  @override
  void initState() {
    super.initState();
    // Уведомления могли настроить на телефоне
    unawaited(widget.account.loadPushPrefs());
    unawaited(AppShell.current?.autostart().then((on) {
      if (mounted) setState(() => _autostart = on);
    }));
  }

  Future<void> _set(bool on) async {
    setState(() => _autostart = on);
    final error = await AppShell.current?.setAutostart(on);
    if (error != null && mounted) {
      setState(() => _autostart = !on);
      showActionToast(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => isMobile
      // Автозапуск и боковая панель — только на компьютере
      ? const SizedBox.shrink()
      : ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => _group('Приложение', [
          SettingsRow(
            title: 'Автозапуск при старте',
            about: 'Приложение откроется само после входа в систему',
            trailing: SettingsSwitch(key: const ValueKey('autostart'), value: _autostart, onChanged: (v) => unawaited(_set(v))),
          ),
          SettingsRow(
            title: 'Скрыть сайдбар',
            about: 'Список чатов прячется и выезжает при наведении на левый край окна',
            trailing: SettingsSwitch(key: const ValueKey('hide-sidebar'), value: appearance.hideSidebar, onChanged: (_) => toggleSidebar(widget.account)),
          ),
        ]),
      );
}

// ── Блокировки ──

class BlocksPane extends StatelessWidget {
  const BlocksPane({super.key, required this.account});

  final AccountSession account;

  @override
  Widget build(BuildContext context) {
    final list = account.blockedPeople;
    if (list.isEmpty) {
      return const SettingsStub(icon: AppIcon.ban, title: 'Заблокированных нет', about: 'Если кто-то пишет вам лишнее, заблокируйте его в меню «⋯» в чате с ним.');
    }
    return Blocks([
      _group('Заблокированные', [
        for (final b in list)
          SettingsRow(
            title: '${b['display_name'] ?? ''}',
            about: flag(b['federated']) ? '@${b['server_id']}:${b['login']} · другой сервер' : '@${b['username'] ?? ''}',
            trailing: SettingsButton('Разблокировать', small: true, onTap: () async {
              final error = await account.setBlocked((b['id'] as num).toInt(), false);
              if (error != null && context.mounted) showActionToast(context, error);
            }),
          ),
      ]),
      const SettingsHint('Заблокированный не может писать вам в личные сообщения. Общие группы и комнаты остаются.'),
    ]);
  }
}

// ── Модули ──

class ModulesPane extends StatelessWidget {
  const ModulesPane({super.key, required this.account});

  final AccountSession account;

  @override
  Widget build(BuildContext context) {
    final list = account.modules;
    if (list.isEmpty) {
      return const SettingsStub(
          icon: AppIcon.puzzle,
          title: 'Нет доступных модулей',
          about: 'Администратор пока не включил дополнительные возможности. Когда они появятся, их можно будет включить здесь.');
    }
    return Blocks([
      _group('Доступные модули', [
        for (final m in list)
          SettingsRow(
            title: '${m['title'] ?? m['key']}',
            about: '${m['description'] ?? ''}',
            trailing: SettingsSwitch(
                value: account.preference('module-${m['key']}') == true,
                onChanged: (v) {
                  account.setPreference('module-${m['key']}', v);
                  unawaited(account.reportModule('${m['key']}'));
                  account.refresh();
                }),
          ),
      ]),
    ]);
  }
}

// ── Обновление ──

class UpdatePane extends StatelessWidget {
  const UpdatePane({super.key});

  static const _months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];

  @override
  Widget build(BuildContext context) {
    final updater = Updater.current;
    return ListenableBuilder(listenable: updater ?? const AlwaysStoppedAnimation(0), builder: (context, _) => _pane(context, updater));
  }

  Widget _pane(BuildContext context, Updater? updater) {
    final t = Tokens.of(context);
    final release = updater?.available;
    final date = release?.published?.toLocal();
    Text text(String value, TextStyle style) => Text(value, style: style, textScaler: TextScaler.noScaling);
    final head = Padding(
      padding: const EdgeInsets.all(18),
      child: Row(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(16)),
          child: const Center(child: Ic(AppIcon.bolt, size: 24, color: Colors.white)),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            text(release == null ? 'Установлена версия' : 'Доступна новая версия${date == null ? '' : ' · ${date.day} ${_months[date.month - 1]}'}', uiText(12, 400, t.text2, line: 16)),
            text(release?.version ?? clientVersion, uiText(22, 700, t.text, line: 28)),
            text(isMobile ? 'Приложение для iPhone' : (release == null ? 'Приложение для компьютера' : 'Сейчас стоит $clientVersion'), uiText(12, 400, t.text2, line: 16)),
          ]),
        ),
        const SizedBox(width: 16),
        if (release != null)
          SettingsButton('Установить', icon: AppIcon.download, kind: ButtonKind.solid, onTap: updater!.offer)
        else if (!isMobile) ...[
          text(updater?.status ?? '', uiText(12, 400, t.muted, line: 16)),
          const SizedBox(width: 12),
          SettingsButton(updater?.checking == true ? 'Проверяю…' : 'Проверить', onTap: updater == null || updater.checking ? null : updater.check),
        ],
      ]),
    );
    if (isMobile) {
      return Blocks([
        SettingsCard(children: [IosRow('Версия', value: clientVersion)]),
        const SettingsHint('Приложение на iPhone само не обновляется: новую версию устанавливают заново тем же способом, что и эту. Переписка и вход сохраняются.'),
      ]);
    }
    return Blocks([
      SettingsCard(children: [
        head,
        if (release != null && release.notes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Text.rich(
              TextSpan(style: uiText(12.5, 400, t.text2, line: 21), children: [
                TextSpan(text: 'Что нового. ', style: uiText(12.5, 700, t.text, line: 21)),
                TextSpan(text: release.notes),
              ]),
              textScaler: TextScaler.noScaling,
            ),
          ),
      ]),
      SettingsHint(isMobile
          ? 'Само приложение на телефоне не обновляется: новую версию устанавливают заново тем же способом, что и эту. Переписка и вход сохраняются.'
          : release != null ? 'Загрузка и установка идут в отдельном окне с прогрессом.' : 'Приложение само проверяет обновления после запуска и дальше каждые два часа.'),
      if (updater != null) ...[
        SettingsCard(children: [
          SettingsRow(
            title: 'Источник обновлений',
            about: updater.source == UpdateSource.github ? 'Только с GitHub' : 'Ваш сервер, а если он недоступен — GitHub',
            trailing: Segmented<UpdateSource>(
              items: [(UpdateSource.server, segmentLabel('Сервер'), null), (UpdateSource.github, segmentLabel('GitHub'), null)],
              value: updater.source,
              onChanged: (value) => unawaited(updater.setSource(value)),
            ),
          ),
          SettingsRow(
            title: 'Канал обновлений',
            about: updater.channel == UpdateChannel.beta ? 'Новые версии раньше, в них возможны ошибки' : 'Только проверенные версии',
            trailing: Segmented<UpdateChannel>(
              items: [(UpdateChannel.stable, segmentLabel('Стабильный'), null), (UpdateChannel.beta, segmentLabel('Бета'), null)],
              value: updater.channel,
              onChanged: (value) => unawaited(updater.setChannel(value)),
            ),
          ),
        ]),
        const SettingsHint('Источник действует при обновлении из настроек; обновление по команде администратора идёт с сервера.'),
        const SettingsHint('Версия не откатывается: после перехода на стабильный канал обновление придёт, когда там выйдет версия новее установленной.'),
      ],
    ]);
  }
}
