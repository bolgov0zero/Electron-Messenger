// Окна про людей и группы: добавить контакт, новый чат, выбор вида чата, профиль человека, окно группы
// и меню контакта (openAddContact, openNewChat, openChatTypePicker, renderProfile, renderGroupProfile).
import 'mobile/swipe_row.dart';
import 'mobile/profile.dart';
import 'chat_menu.dart' show showMuteSheet;
import 'mobile/large_title.dart';
import 'mobile/glass.dart';
import 'mobile/ios.dart';
import '../platform/media_picker.dart';
import '../platform/mobile.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/flag.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/models.dart';
import '../platform/image_tools.dart';
import '../smoke.dart' show smokeTab;
import 'chat_row.dart' show ChatAvatar;
import 'contacts.dart';
import 'design/motion.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'guest_links.dart';
import 'media_tab.dart';
import 'nav.dart';
import 'settings/kit.dart';

/// Окно поверх приложения: появление и затемнение как у остальных окон клиента.
Future<T?> showWindow<T>(BuildContext context, Widget Function(BuildContext context) builder, {bool large = false, bool grouped = false}) => isMobile
    ? showSheet<T>(context, builder, large: large, grouped: grouped)
    : showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Закрыть',
      barrierColor: Tokens.of(context).dark ? const Color(0x80000000) : const Color(0x52281C10),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => Center(child: Material(type: MaterialType.transparency, child: builder(context))),
      transitionBuilder: (context, animation, _, child) {
        final t = CurvedAnimation(parent: animation, curve: const Cubic(.22, 1, .36, 1));
        return FadeTransition(opacity: t, child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(t), child: child));
      },
    );

/// Карточка окна с заголовком и крестиком.
class WindowCard extends StatelessWidget {
  const WindowCard({super.key, required this.title, required this.child, this.width = 440, this.height, this.onBack, this.subtitle, this.step, this.action});

  /// «Шаг 2 из 2» справа в заголовке.
  final String? step;

  final String title;
  final String? subtitle;
  final Widget child;
  final double width;
  final double? height;
  final VoidCallback? onBack;

  /// Телефон: кнопка подтверждения справа в шапке листа.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    // Телефон: лист снизу — своя шапка как у iOS, карточки и крестика нет
    if (isMobile) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max, children: [
        SizedBox(
          height: 52,
          child: Row(children: [
            const SizedBox(width: 16),
            SizedBox(
              width: 56,
              child: Align(
                alignment: Alignment.centerLeft,
                child: onBack != null
                    ? NavButton(AppIcon.back, size: 24, onTap: onBack!)
                    : NavButton(AppIcon.close, size: 20, onTap: () => Navigator.of(context).maybePop()),
              ),
            ),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 600, t.text, line: 21), textScaler: TextScaler.noScaling),
                if (subtitle != null) Text(subtitle!, maxLines: 1, style: uiText(12, 400, t.muted, line: 15), textScaler: TextScaler.noScaling),
              ]),
            ),
            SizedBox(width: 56, child: action == null ? null : Align(alignment: Alignment.centerRight, child: action)),
            const SizedBox(width: 16),
          ]),
        ),
        if (height == null)
          Flexible(child: ScrollFade(color: IosGrouped.of(context) ? t.surf2 : t.sideBg, child: child))
        else
          Expanded(child: ScrollFade(color: IosGrouped.of(context) ? t.surf2 : t.sideBg, child: child)),
      ]);
    }
    return Container(
      width: width > window.width - 24 ? window.width - 24 : width,
      height: height == null ? null : (height! > window.height - 24 ? window.height - 24 : height),
      constraints: BoxConstraints(maxHeight: window.height - 24),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 18, 10),
          child: Row(children: [
            if (onBack != null) ...[_round(t, AppIcon.back, onBack!), const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
                if (subtitle != null) Text(subtitle!, style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
              ]),
            ),
            if (step != null) Padding(padding: const EdgeInsets.only(right: 12), child: Text(step!, style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling)),
            _round(t, AppIcon.close, () => Navigator.of(context).maybePop()),
          ]),
        ),
        height == null ? Flexible(child: child) : Expanded(child: child),
      ]),
    );
  }

  Widget _round(Tokens t, AppIcon icon, VoidCallback onTap) => Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: hovered ? t.sel : t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Center(child: Ic(icon, size: 18, color: hovered ? t.text : t.text2)),
        ),
      );
}

/// Открыть переписку с человеком и перейти на вкладку чатов.
Future<void> _openDirect(AccountSession account, int userId, Nav? nav) async {
  final chat = await account.directChat(userId);
  if (chat == null) return;
  nav?.open(SideTab.chats);
  account.activeRoom = null;
  account.openChat(chat);
}

// ── Добавить контакт ──

// На телефоне — панель по высоте содержимого, внутри сгруппированный список iOS
Future<void> addContactDialog(BuildContext context, AccountSession account) =>
    showWindow<void>(context, (_) => _AddContact(account: account, host: context), grouped: true);

class _AddContact extends StatefulWidget {
  const _AddContact({required this.account, required this.host});

  final AccountSession account;
  final BuildContext host;

  @override
  State<_AddContact> createState() => _AddContactState();
}

class _AddContactState extends State<_AddContact> {
  final _login = TextEditingController();
  String? _error;
  var _busy = false;

  @override
  void dispose() {
    _login.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final login = _login.text.trim().replaceFirst(RegExp(r'^@+'), '');
    if (login.isEmpty || _busy) return;
    setState(() => _busy = true);
    final (error, name) = await widget.account.addContact(login);
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _busy = false;
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop();
    if (widget.host.mounted) showActionToast(widget.host, '$name добавлен в контакты');
  }

  Widget _phone(Tokens t) {
    Widget note(String text, Color color) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(text, style: uiText(13, 400, color, line: 18), textScaler: TextScaler.noScaling),
        );
    return WindowCard(
      title: 'Новый контакт',
      action: DoneButton(onTap: _busy || _login.text.trim().isEmpty ? null : () => unawaited(_add())),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SettingsCard(children: [
            IosFieldRow(
                controller: _login,
                label: 'Логин',
                placeholder: 'логин или сервер:логин',
                autofocus: true,
                onChanged: (value) {
                  if (value.startsWith('@')) _login.text = value.replaceFirst(RegExp(r'^@+'), '');
                  setState(() => _error = null);
                },
                onSubmitted: () => unawaited(_add())),
          ]),
          if (_error != null) note(_error!, t.danger),
          note('Введите логин точно; он есть у самого человека. Для другого сервера — сервер:логин. О том, что вы его добавили, он не узнает.', t.muted),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (isMobile) return _phone(t);
    return WindowCard(
      title: 'Добавить контакт',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Введите логин человека точно. Если он на другом сервере, укажите адрес: @сервер:логин. Он не узнает, что вы его добавили.',
              style: uiText(13, 400, t.text2, line: 19), textScaler: TextScaler.noScaling),
          const SizedBox(height: 14),
          SettingsField(
              controller: _login,
              leading: Text('@', style: uiText(14, 500, t.muted, line: 18), textScaler: TextScaler.noScaling),
              placeholder: 'логин или сервер:логин',
              autofocus: true,
              bad: _error != null,
              onChanged: (value) {
                // «@» нарисована перед полем: вставленную со ссылкой убираем
                if (value.startsWith('@')) _login.text = value.replaceFirst(RegExp(r'^@+'), '');
                setState(() => _error = null);
              },
              onSubmitted: () => unawaited(_add())),
          const SizedBox(height: 8),
          Text(_error ?? 'Логин можно узнать у самого человека.', style: uiText(12, 400, _error == null ? t.muted : t.danger, line: 16), textScaler: TextScaler.noScaling),
          const SizedBox(height: 18),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            SettingsButton('Отмена', onTap: () => Navigator.of(context).pop()),
            const SizedBox(width: 8),
            SettingsButton('Добавить', kind: ButtonKind.solid, onTap: _busy ? null : () => unawaited(_add())),
          ]),
        ]),
      ),
    );
  }
}

// ── Новый чат ──

/// Карточка вида чата (.nc-kind).
class _Kind extends StatelessWidget {
  const _Kind({required this.icon, required this.title, required this.about, required this.onTap});

  final AppIcon icon;
  final String title, about;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (isMobile) {
      return Press(
        onTap: onTap,
        color: cardColor(t),
        radius: BorderRadius.circular(kCardRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Row(children: [
            Ic(icon, size: 24, color: t.accentInk),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: uiText(17, 400, t.text, line: 22), textScaler: TextScaler.noScaling),
                Text(about, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
              ]),
            ),
            const SizedBox(width: 8),
            Ic(AppIcon.next, size: 14, color: t.muted),
          ]),
        ),
      );
    }
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: hovered ? t.sel : Color.lerp(t.sideBg, t.text, .05), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(14)),
            child: Center(child: Ic(icon, size: 19, color: t.accentInk)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: uiText(13.5, 600, t.text, line: 18), textScaler: TextScaler.noScaling),
              const SizedBox(height: 2),
              Text(about, style: uiText(12, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
            ]),
          ),
          const SizedBox(width: 8),
          Ic(AppIcon.next, size: 16, color: t.muted),
        ]),
      ),
    );
  }
}

Future<void> _openSecret(BuildContext host, AccountSession account, int userId, Nav? nav) async {
  final created = await account.secrets.create(userId);
  if (created.chatId == null) {
    if (host.mounted) showActionToast(host, created.error!);
    return;
  }
  await account.loadChats();
  nav?.open(SideTab.chats);
  account.activeRoom = null;
  account.openChat(created.chatId!);
}

/// Клик по контакту: личный или секретный.
Future<void> chatKindDialog(BuildContext context, AccountSession account, int userId, Nav? nav) => isMobile
    ? showActions(context, [
        SheetAction('Личный чат', () => _openDirect(account, userId, nav), icon: AppIcon.csUser),
        SheetAction('Секретный чат', () => _openSecret(context, account, userId, nav), icon: AppIcon.lock),
      ], message: 'Секретный чат шифруется сквозным шифрованием: сообщения остаются только на ваших устройствах.')
    : showWindow<void>(
      context,
      (dialog) => WindowCard(
        title: 'Тип чата',
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            _Kind(
                icon: AppIcon.csUser,
                title: 'Личный чат',
                about: 'Обычная переписка',
                onTap: () {
                  Navigator.of(dialog).pop();
                  unawaited(_openDirect(account, userId, nav));
                }),
            const SizedBox(height: 10),
            _Kind(
                icon: AppIcon.lock,
                title: 'Секретный чат',
                about: 'Сквозное шифрование, сообщения только на ваших устройствах',
                onTap: () {
                  Navigator.of(dialog).pop();
                  unawaited(_openSecret(context, account, userId, nav));
                }),
          ]),
        ),
      ),
    );

/// [step] — сразу второй шаг (для снимков): person или group.
Future<void> newChatDialog(BuildContext context, AccountSession account, Nav? nav, {String? step}) =>
    showWindow<void>(context, (_) => _NewChat(account: account, nav: nav, host: context, step: step));

enum _Step { kind, person, group }

class _NewChat extends StatefulWidget {
  const _NewChat({required this.account, required this.nav, required this.host, this.step});

  final String? step;

  final AccountSession account;
  final Nav? nav;
  final BuildContext host;

  @override
  State<_NewChat> createState() => _NewChatState();
}

class _NewChatState extends State<_NewChat> {
  late var _step = _Step.values.asNameMap()[widget.step] ?? _Step.kind;
  final _search = TextEditingController(), _name = TextEditingController();
  final _picked = <int>{};
  String? _avatar;
  /// Выбранное фото, раскодированное один раз: новые байты при каждой перерисовке — это новая картинка, и она мигала бы.
  Uint8List? _preview;
  var _busy = false;
  var _secret = false;

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    final file = await pickImage();
    if (file == null) return;
    final jpeg = await avatarJpeg(await file.readAsBytes());
    if (mounted && jpeg != null) {
      setState(() {
        _avatar = jpeg;
        _preview = const _Base64().decode(jpeg);
      });
    }
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() => _busy = true);
    final (error, id) = await widget.account.createGroup(name, _picked.toList(), avatar: _avatar);
    if (!mounted) return;
    if (error != null) {
      setState(() => _busy = false);
      if (widget.host.mounted) showActionToast(widget.host, error);
      return;
    }
    Navigator.of(context).pop();
    widget.nav?.open(SideTab.chats);
    if (id != null) widget.account.openChat(id);
  }

  // Список людей обновляется, пока окно открыто
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.account, builder: (context, _) => _window(context));

  Widget _window(BuildContext context) {
    final t = Tokens.of(context);
    if (_step == _Step.kind) {
      return WindowCard(
        title: 'Новый чат',
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            _Kind(icon: AppIcon.csUser, title: 'Личный чат', about: 'Личная переписка с пользователем', onTap: () => setState(() {
                  _secret = false;
                  _step = _Step.person;
                })),
            const SizedBox(height: 10),
            _Kind(
                icon: AppIcon.lock,
                title: 'Секретный чат',
                about: 'Сквозное шифрование, сообщения только на ваших устройствах',
                onTap: () => setState(() {
                      _secret = true;
                      _step = _Step.person;
                    })),
            const SizedBox(height: 10),
            _Kind(icon: AppIcon.people, title: 'Группа', about: 'Общая переписка с названием и участниками', onTap: () => setState(() => _step = _Step.group)),
          ]),
        ),
      );
    }
    final group = _step == _Step.group;
    final query = _search.text.trim().toLowerCase();
    // Людей с других серверов при создании группы не взять: их приглашают в уже созданную
    final people = [
      for (final u in widget.account.pickable)
        if (personMatches(u, query) && !((group || _secret) && flag(u['federated']))) u,
    ]..sort((a, b) => naturalCompare('${a['display_name']}', '${b['display_name']}'));
    return WindowCard(
      action: isMobile && group ? DoneButton(onTap: _name.text.trim().isNotEmpty && !_busy ? () => unawaited(_create()) : null) : null,
      title: group ? 'Новая группа' : (_secret ? 'Секретный чат' : 'Личный чат'),
      step: 'Шаг 2 из 2',
      height: isMobile ? null : (group ? 530 : 456),
      onBack: () => setState(() {
        _step = _Step.kind;
        _picked.clear();
        _search.clear();
      }),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: isMobile ? MainAxisSize.min : MainAxisSize.max, children: [
        if (group)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              Hover(
                onTap: () => unawaited(_photo()),
                builder: (context, hovered) => Container(
                  width: 44,
                  height: 44,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(color: t.surf2, shape: BoxShape.circle),
                  child: _preview == null
                      // Пока фото нет — первая буква названия
                      ? Avatar(size: 44, fontSize: 16, letters: _name.text.trim().isEmpty ? 'Г' : initials(_name.text), color: 'green')
                      : Image.memory(_preview!, fit: BoxFit.cover, gaplessPlayback: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: SettingsField(controller: _name, placeholder: 'Название группы', autofocus: true, maxLength: 60, onChanged: (_) => setState(() {}))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: isMobile
              ? iosSearch(context, _search, placeholder: 'Поиск по имени или логину', onChanged: (_) => setState(() {}), onClear: () => setState(_search.clear))
              : SettingsField(
                  controller: _search,
                  leading: Ic(AppIcon.search, size: 14, color: t.text2),
                  placeholder: 'Поиск по имени или логину',
                  autofocus: !group,
                  onChanged: (_) => setState(() {})),
        ),
        if (isMobile && group)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Text(_picked.isEmpty ? 'Участники' : 'Участники · выбрано ${_picked.length}', style: uiText(13, 600, t.muted, line: 16), textScaler: TextScaler.noScaling),
          ),
        _fill(
          people.isEmpty
              ? Padding(padding: EdgeInsets.all(isMobile ? 32 : 0), child: Center(heightFactor: isMobile ? 1 : null, child: Text('Никого не нашлось', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling)))
              : ListView(shrinkWrap: isMobile, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                  for (final u in people)
                    PersonRow(
                      key: ValueKey('pick-${u['id']}'),
                      account: widget.account,
                      person: u,
                      selected: _picked.contains((u['id'] as num).toInt()),
                      trailing: !group ? null : _check(t, _picked.contains((u['id'] as num).toInt())),
                      onTap: () {
                        final id = (u['id'] as num).toInt();
                        if (group) {
                          setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
                        } else {
                          Navigator.of(context).pop();
                          unawaited(_secret ? _openSecret(widget.host, widget.account, id, widget.nav) : _openDirect(widget.account, id, widget.nav));
                        }
                      },
                    ),
                ]),
        ),
        if (!isMobile) Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Row(children: [
            Expanded(
              child: Text(group ? (_picked.isEmpty ? 'Отметьте участников' : 'Выбрано: ${_picked.length}') : 'Нажмите на человека — откроется переписка',
                  style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
            ),
            if (group) ...[
              SettingsButton('Назад', onTap: () => setState(() {
                    _step = _Step.kind;
                    _picked.clear();
                    _search.clear();
                  })),
              const SizedBox(width: 8),
              SettingsButton(_busy ? 'Создаю…' : 'Создать группу', kind: ButtonKind.solid, onTap: _name.text.trim().isNotEmpty && !_busy ? () => unawaited(_create()) : null),
            ],
          ]),
        ),
      ]),
    );
  }
}

Widget _check(Tokens t, bool on) => isMobile ? CheckCircle(on) : Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(color: on ? t.accent : null, borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? t.accent : t.line, width: 2)),
      child: on ? const Center(child: Ic(AppIcon.check, size: 12, color: Colors.white)) : null,
    );

class _Base64 {
  const _Base64();
  Uint8List decode(String s) => Uri.parse('data:;base64,$s').data!.contentAsBytes();
}

// ── Меню контакта ──

void showContactMenu(BuildContext context, AccountSession account, Map<String, dynamic> person, Offset at, Nav? nav) {
  final id = (person['id'] as num).toInt();
  if (isMobile) {
    unawaited(showActions(context, [
      SheetAction('Профиль', () => profileDialog(context, account, id, nav), icon: AppIcon.csUser),
      if (flag(person['contact']))
        SheetAction('Удалить из контактов', () async {
          final error = await account.removeContact(id);
          if (context.mounted) showActionToast(context, error ?? '${person['display_name'] ?? 'Контакт'} удалён из контактов');
        }, icon: AppIcon.trash, danger: true),
    ], title: '${person['display_name'] ?? ''}'));
    return;
  }
  final t = Tokens.of(context);
  final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject() as RenderBox;
  unawaited(showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(at & Size.zero, Offset.zero & overlay.size),
    color: t.sideBg,
    elevation: 8,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    items: [
      PopupMenuItem(value: 'profile', height: 34, child: Text('Профиль', style: uiText(13, 500, t.text))),
      if (flag(person['contact'])) PopupMenuItem(value: 'remove', height: 34, child: Text('Удалить из контактов', style: uiText(13, 500, t.danger))),
    ],
  ).then((choice) async {
    if (!context.mounted) return;
    if (choice == 'profile') await profileDialog(context, account, id, nav);
    if (choice == 'remove') {
      final error = await account.removeContact(id);
      if (context.mounted) showActionToast(context, error ?? '${person['display_name'] ?? 'Контакт'} удалён из контактов');
    }
  }));
}

/// «Онлайн», «Отошёл», «Был в сети …» (peerStatusText).
String statusText(AccountSession account, int id) {
  final status = account.presence[id];
  if (account.presence.isNotEmpty && status == null) return 'Был давно';
  return status == 'online' ? 'Онлайн' : status == 'away' ? 'Отошёл' : lastSeenText(account.lastSeen[id]);
}

/// Переключатель вкладок окна.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.tabs, required this.value, required this.onChanged});

  final List<(String, String, bool)> tabs;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Телефон: системный переключатель вкладок на всю ширину
    if (isMobile) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Segments<String>(
          items: [for (final (key, label, _) in tabs) (key, label)],
          disabled: {for (final (key, _, enabled) in tabs) if (!enabled) key},
          value: value,
          onChanged: onChanged,
        ),
      );
    }
    // Ширина по подписям (.pa-seg), полоса прижата влево
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 34,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
          child: SlideSelection(
            selected: value,
            decoration: BoxDecoration(color: t.dark ? const Color(0xFF2D353F) : t.sideBg, borderRadius: BorderRadius.circular(11), boxShadow: t.segmentShadow),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, (key, label, enabled)) in tabs.indexed) ...[
              if (i > 0) const SizedBox(width: 2),
              Flexible(
                child: Opacity(
                  opacity: enabled ? 1 : .4,
                  child: Hover(
                    onTap: enabled ? () => onChanged(key) : null,
                    builder: (context, hovered) => SlideTarget(
                      id: key,
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Center(widthFactor: 1, child: Line(label, uiText(12.5, 600, key == value || hovered ? t.text : t.text2, line: 15))),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ]),
          ),
        ),
      ),
    );
  }
}

// ── Профиль человека ──

Future<void> profileDialog(BuildContext context, AccountSession account, int userId, Nav? nav) =>
    showWindow<void>(context, (_) => _Profile(account: account, userId: userId, nav: nav, host: context), large: true);

class _Profile extends StatefulWidget {
  const _Profile({required this.account, required this.userId, required this.nav, required this.host});

  final AccountSession account;
  final int userId;
  final Nav? nav;
  final BuildContext host;

  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  var _tab = 'groups';

  AccountSession get account => widget.account;

  Map<String, dynamic>? _find() =>
      account.person(widget.userId) ?? account.chats.expand((c) => c.members).where((m) => (m['id'] as num?)?.toInt() == widget.userId).firstOrNull;

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (widget.host.mounted) showActionToast(widget.host, 'Скопировано: $text');
  }

  Future<void> _contact(Map<String, dynamic> u) async {
    final error = flag(u['contact']) ? await account.removeContact(widget.userId) : (await account.addContact('${u['username']}')).$1;
    if (error != null && mounted) showActionToast(context, error);
    if (mounted) setState(() {});
  }

  Future<void> _block(Map<String, dynamic> u, bool blocked) async {
    if (!blocked &&
        !await confirmDialog(context,
            'Заблокировать ${u['display_name']}? Он не сможет писать вам в личные сообщения. Общие группы и комнаты останутся. Разблокировать можно в настройках, в разделе «Блокировки».',
            ok: 'Заблокировать')) {
      return;
    }
    final error = await account.setBlocked(widget.userId, !blocked);
    if (error != null && mounted) showActionToast(context, error);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([account, account.activity]), builder: (context, _) => _window(context));

  Widget _window(BuildContext context) {
    final t = Tokens.of(context);
    final u = _find();
    if (u == null) return const WindowCard(title: 'Профиль', child: Padding(padding: EdgeInsets.all(24), child: Text('Человек не найден')));
    final federated = flag(u['federated']);
    final otherSpace = !federated && u['rel'] != 'ws' && u['workspace_name'] != null;
    final canContact = federated || otherSpace;
    final blocked = account.blocked.contains(widget.userId);
    final login = federated ? '@${u['server_id']}:${u['login']}' : '@${u['username']}';
    final groups = [
      for (final c in account.chats)
        if ((c.type == 'group' || c.type == 'room') && c.parentId == null && !c.secret && c.members.any((m) => (m['id'] as num?)?.toInt() == widget.userId)) c,
    ];
    final direct = account.chats.where((c) => c.type == 'direct' && !c.secret && (c.peer(account.userId)?['id'] as num?)?.toInt() == widget.userId).firstOrNull;
    final status = statusText(account, widget.userId);
    final tag = u['tag'] as String?;
    if (isMobile) {
      final calls = account.calls;
      final self = widget.userId == account.userId;
      final callable = direct != null && calls.canCall(direct);
      void write([bool? video]) {
        Navigator.of(context).pop();
        unawaited(() async {
          await _openDirect(account, widget.userId, widget.nav);
          if (video != null) await calls.start(direct!.id, video);
        }());
      }

      void openChat(Chat c) {
        Navigator.of(context).pop();
        widget.nav?.open(SideTab.chats);
        c.hasTopics ? account.openRoom(c.id) : account.openChat(c.id);
      }

      return ProfilePage(children: [
        ProfileHead(
          avatar: PersonAvatar(account: account, person: u, size: 104, fontSize: 36, markSize: 18, markRing: 3, halo: t.surf2),
          name: Text('${u['display_name'] ?? u['username']}', textAlign: TextAlign.center, style: uiText(24, 700, t.text, line: 30), textScaler: TextScaler.noScaling),
          about: status,
          online: account.presence[widget.userId] == 'online',
          extra: tag == null || tag.isEmpty ? null : Text(tag, style: uiText(13, 600, nameColor(avatarColorName(0, tag), t), line: 17), textScaler: TextScaler.noScaling),
        ),
        ProfileActions([
          (symbol: 'message', icon: AppIcon.bubble, label: 'Написать', onTap: () => write()),
          if (callable && calls.prefs['audio'] != false) (symbol: 'phone', icon: AppIcon.phone, label: 'Звонок', onTap: () => write(false)),
          if (callable && calls.prefs['video'] != false) (symbol: 'video', icon: AppIcon.video, label: 'Видео', onTap: () => write(true)),
          if (direct != null)
            direct.muted
                ? (symbol: 'bell', icon: AppIcon.bell, label: 'Включить', onTap: () => unawaited(account.unmute(direct.id)))
                : (symbol: 'bell.slash', icon: AppIcon.bellOff, label: 'Без звука', onTap: () => unawaited(showMuteSheet(context, account, direct))),
        ]),
        const SizedBox(height: 22),
        SettingsCard(children: [
          ProfileValue('Логин', login, onTap: () => unawaited(_copy(login))),
          if (federated) const ProfileValue('Сервер', 'Другой сервер') else if (otherSpace) ProfileValue('Пространство', '${u['workspace_name']}'),
        ]),
        if (!self) ...[
          const SizedBox(height: 22),
          SettingsCard(children: [
            if (canContact)
              IosRow(flag(u['contact']) ? 'Удалить из контактов' : 'Добавить в контакты', color: flag(u['contact']) ? t.danger : t.accentInk, onTap: () => unawaited(_contact(u))),
            IosRow(blocked ? 'Разблокировать' : 'Заблокировать', color: blocked ? t.accentInk : t.danger, onTap: () => unawaited(_block(u, blocked))),
          ]),
          if (blocked)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('Вы заблокировали этого человека: он не может писать вам в личные сообщения. Общие группы и комнаты остаются.',
                  style: uiText(13, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
            ),
        ],
        const SizedBox(height: 22),
        _Tabs(value: _tab, onChanged: (v) => setState(() => _tab = v), tabs: [
          ('groups', 'Группы${groups.isEmpty ? '' : ' ${groups.length}'}', true),
          ('media', 'Медиа', direct != null),
          ('files', 'Файлы', direct != null),
          ('links', 'Ссылки', direct != null),
        ]),
        const SizedBox(height: 12),
        if (_tab != 'groups')
          SizedBox(height: MediaQuery.sizeOf(context).height * .6, child: MediaTab(key: ValueKey('$_tab-${direct!.id}'), account: account, chatId: direct.id, kind: _tab))
        else if (groups.isEmpty)
          _nothingYet(t, 'Общих групп пока нет')
        else
          SettingsCard(children: [
            for (final c in groups) _chatCell(t, account, c, '${c.type == 'room' ? 'Комната' : 'Группа'} · ${membersLabel(c.members.length)}', () => openChat(c)),
          ]),
      ]);
    }
    Widget row(String label, String value, {VoidCallback? onTap}) => Hover(
          onTap: onTap,
          builder: (context, hovered) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: uiText(11, 400, t.muted, line: 14), textScaler: TextScaler.noScaling),
                  Line(value, uiText(13, 500, t.text, line: 17)),
                ]),
              ),
              if (onTap != null) Ic(AppIcon.copy, size: 14, color: hovered ? t.text : t.muted),
            ]),
          ),
        );
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Center(child: PersonAvatar(account: account, person: u, size: 88, fontSize: 30, markSize: 16, markRing: 2.5, halo: t.sideBg)),
      const SizedBox(height: 8),
      Text('${u['display_name'] ?? u['username']}', textAlign: TextAlign.center, style: uiText(18, 700, t.text, line: 23), textScaler: TextScaler.noScaling),
      Text(status, textAlign: TextAlign.center, style: uiText(12.5, 400, account.presence[widget.userId] == 'online' ? t.accentInk : t.text2, line: 17), textScaler: TextScaler.noScaling),
      if (tag != null && tag.isNotEmpty)
        Center(child: Padding(padding: const EdgeInsets.only(top: 6), child: Text(tag, style: uiText(11, 600, nameColor(avatarColorName(0, tag), t), line: 15), textScaler: TextScaler.noScaling))),
      const SizedBox(height: 14),
      ActionRow(icon: AppIcon.bubble, label: 'Написать', onTap: () {
        Navigator.of(context).pop();
        unawaited(_openDirect(account, widget.userId, widget.nav));
      }),
      if (canContact) ...[
        const SizedBox(height: 6),
        ActionRow(icon: AppIcon.userPlus, label: flag(u['contact']) ? 'Из контактов' : 'В контакты', onTap: () => unawaited(_contact(u))),
      ],
      const SizedBox(height: 6),
      ActionRow(icon: AppIcon.ban, label: blocked ? 'Разблокировать' : 'Заблокировать', danger: !blocked, onTap: () => unawaited(_block(u, blocked))),
      if (blocked)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('Вы заблокировали этого человека: он не может писать вам в личные сообщения. Общие группы и комнаты остаются.',
              style: uiText(12, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
        ),
      const SizedBox(height: 14),
      SettingsCard(children: [
        row('Логин', login, onTap: () => unawaited(_copy(login))),
        if (federated) row('Сервер', 'Другой сервер') else if (otherSpace) row('Пространство', '${u['workspace_name']}'),
        if (canContact) row('В ваших контактах', flag(u['contact']) ? 'Да' : 'Нет'),
      ]),
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Tabs(
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
          tabs: [
            ('groups', '${isMobile ? 'Группы' : 'Общие группы'}${groups.isEmpty ? '' : ' ${groups.length}'}', true),
            ('media', 'Медиа', direct != null),
            ('files', 'Файлы', direct != null),
            ('links', 'Ссылки', direct != null),
          ]),
      const SizedBox(height: 12),
      Expanded(
        child: _tab == 'groups'
            ? (groups.isEmpty
                ? Center(child: Text('Общих групп пока нет', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
                : ListView(primary: false, children: [
                    for (final c in groups)
                      _chatLine(t, account, c, '${c.type == 'room' ? 'Комната' : 'Группа'} · ${membersLabel(c.members.length)}', () {
                        Navigator.of(context).pop();
                        widget.nav?.open(SideTab.chats);
                        c.hasTopics ? account.openRoom(c.id) : account.openChat(c.id);
                      }),
                  ]))
            : MediaTab(key: ValueKey('$_tab-${direct!.id}'), account: account, chatId: direct.id, kind: _tab),
      ),
    ]);
    return WindowCard(title: 'Профиль', width: 900, height: 620, child: _Columns(left: left, right: right));
  }
}

/// Телефон: чат строкой сгруппированного списка.
Widget _chatCell(Tokens t, AccountSession account, Chat chat, String about, VoidCallback onTap) => Press(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          ChatAvatar(account: account, chat: chat, myId: account.userId, size: 40, fontSize: 14, dot: false),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Line(chat.title(account.userId), uiText(17, 400, t.text, line: 22)),
              Line(about, uiText(13, 400, t.muted, line: 17)),
            ]),
          ),
          Ic(AppIcon.next, size: 14, color: t.muted),
        ]),
      ),
    );

/// Телефон: пустой раздел под переключателем.
Widget _nothingYet(Tokens t, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Center(child: Text(text, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling)),
    );

Widget _chatLine(Tokens t, AccountSession account, Chat chat, String about, VoidCallback onTap) => Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          ChatAvatar(account: account, chat: chat, myId: account.userId, size: 36, fontSize: 13, dot: false),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Line(chat.title(account.userId), uiText(13.5, 600, t.text, line: 18)),
              Line(about, uiText(12, 400, t.text2, line: 16)),
            ]),
          ),
          Ic(AppIcon.next, size: 16, color: t.muted),
        ]),
      ),
    );

// ── Окно группы и комнаты ──

Future<void> groupDialog(BuildContext context, AccountSession account, int chatId, Nav? nav) =>
    showWindow<void>(context, (_) => _Group(account: account, chatId: chatId, nav: nav, host: context), large: true);

class _Group extends StatefulWidget {
  const _Group({required this.account, required this.chatId, required this.nav, required this.host});

  final AccountSession account;
  final int chatId;
  final Nav? nav;
  final BuildContext host;

  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> {
  var _tab = smokeTab ?? 'members';
  var _renaming = false, _adding = false;
  /// Кого из участников показывать: all, local, fed или pend.
  var _filter = 'all';
  final _name = TextEditingController(), _search = TextEditingController();
  final _picked = <int>{};

  AccountSession get account => widget.account;

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  void _error(String? error) {
    if (error != null && mounted) showActionToast(context, error);
  }

  Future<void> _rename(Chat chat) async {
    if (!_renaming) return;
    final name = _name.text.trim();
    setState(() => _renaming = false);
    if (name.isNotEmpty && name != chat.title(account.userId)) _error(await account.renameGroup(chat.id, name));
  }

  Future<void> _photo() async {
    final file = await pickImage();
    if (file == null) return;
    final jpeg = await avatarJpeg(await file.readAsBytes());
    _error(jpeg == null ? 'Не удалось прочитать картинку' : await account.setGroupAvatar(widget.chatId, jpeg));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([account, account.activity]), builder: (context, _) => _window(context));

  Widget _window(BuildContext context) {
    final t = Tokens.of(context);
    final chat = account.chats.where((c) => c.id == widget.chatId).firstOrNull;
    if (chat == null) return const WindowCard(title: 'Группа', child: Padding(padding: EdgeInsets.all(24), child: Text('Чат больше не доступен')));
    final me = account.userId;
    bool flag(Object? v) => v != null && v != 0 && v != false;
    final user = account.session?.user ?? const {};
    final staff = flag(user['is_admin']) || flag(user['is_manager']);
    final room = chat.type == 'room';
    final boss = chat.createdBy == me || staff;
    final canEdit = !chat.mirror && (room ? staff : boss);
    final canRename = !chat.mirror && !room && boss;
    final members = chat.members;
    final online = members.where((m) => account.presence[(m['id'] as num).toInt()] == 'online' || (m['id'] as num).toInt() == me).length;
    final creator = members.where((m) => (m['id'] as num?)?.toInt() == chat.createdBy).firstOrNull;
    final topics = account.topics[chat.id] ?? const <Chat>[];

    if (_adding) return _addWindow(t, chat);

    int rank(Map<String, dynamic> m) {
      final id = (m['id'] as num).toInt();
      if (id == chat.createdBy) return -1;
      return switch (account.presence[id]) { 'online' => 0, 'away' => 1, _ => 2 };
    }

    final query = _search.text.trim().toLowerCase();
    final shown = [for (final m in members) if (personMatches(m, query)) m]
      ..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : naturalCompare('${a['display_name']}', '${b['display_name']}'));
    // Приглашённые с другого сервера, которые ещё не ответили: сервер отдаёт их пригласившему и администратору
    final pending = (chat.json['pending'] as List? ?? const []).cast<Map<String, dynamic>>();
    final invited = [for (final m in pending) if (personMatches(m, query)) m];

    // Переключатель «кто откуда» нужен, только когда есть люди с других серверов или неотвеченные приглашения
    final foreign = members.where((m) => flag(m['federated'])).length;
    final filters = foreign > 0 || pending.isNotEmpty;
    if (!filters || (_filter == 'fed' && foreign == 0) || (_filter == 'pend' && pending.isEmpty)) _filter = 'all';
    bool show(String key) => _filter == 'all' || _filter == key;

    // На iOS заголовки разделов обычным регистром, а не прописными
    Widget caption(String text, {double top = 12}) => Padding(
          padding: EdgeInsets.fromLTRB(isMobile ? 16 : 12, top, 12, 6),
          child: Text(isMobile ? '${text[0]}${text.substring(1).toLowerCase()}' : text,
              style: isMobile ? uiText(13, 600, t.muted, line: 17) : uiText(11.5, 600, t.muted, line: 15, spacing: .4), textScaler: TextScaler.noScaling),
        );
    Widget card(List<Widget> rows) => Container(
          clipBehavior: Clip.antiAlias,
          // На телефоне страница серая, группы на ней — белые
          decoration: BoxDecoration(color: isMobile ? t.sideBg : cardColor(t), borderRadius: BorderRadius.circular(isMobile ? kCardRadius : 16)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, row) in rows.indexed) ...[
              // Черта от имени, как в списках iOS
              if (isMobile && i > 0) Container(height: .5, margin: const EdgeInsets.only(left: 68, right: 16), color: t.line),
              row,
            ],
          ]),
        );

    // Списки участников и приглашённых под выбранный переключатель и поиск
    List<Widget> people() {
      final local = [for (final m in shown) if (!flag(m['federated'])) m];
      final fed = [for (final m in shown) if (flag(m['federated'])) m];
      final sections = [
        if (show('local')) (foreign > 0 ? 'НА ЭТОМ СЕРВЕРЕ' : 'УЧАСТНИКИ', local, false),
        if (foreign > 0 && show('fed')) ('С ДРУГИХ СЕРВЕРОВ', fed, false),
        if (pending.isNotEmpty && show('pend')) ('ЖДУТ ОТВЕТА', invited, true),
      ];
      return [
        for (final (i, (title, list, waiting)) in sections.indexed)
          if (list.isNotEmpty) ...[
            caption('$title · ${list.length}', top: i == 0 ? 12 : 14),
            card([for (final m in list) waiting ? _invited(t, chat, m, canEdit) : _member(t, chat, m, canEdit && !room)]),
          ],
      ];
    }

    final body = switch (_tab) {
      'members' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (isMobile)
            iosSearch(context, _search, placeholder: 'Найти участника', onChanged: (_) => setState(() {}), onClear: () => setState(_search.clear))
          else
            SettingsField(controller: _search, leading: Ic(AppIcon.search, size: 14, color: t.text2), placeholder: 'Найти участника', onChanged: (_) => setState(() {})),
          if (filters)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _Tabs(value: _filter, onChanged: (v) => setState(() => _filter = v), tabs: [
                ('all', 'Все ${members.length}', true),
                ('local', 'Этот сервер ${members.length - foreign}', true),
                if (foreign > 0) ('fed', 'Другие $foreign', true),
                if (pending.isNotEmpty) ('pend', 'Ждут ответа ${pending.length}', true),
              ]),
            ),
          Expanded(child: ListView(primary: false, children: people())),
        ]),
      'topics' => ListView(primary: false, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
          for (final topic in topics)
            _chatLine(t, account, topic, topic.lastMessage == null ? 'Нет сообщений' : '${topic.lastMessage!['text'] ?? ''}', () {
              Navigator.of(context).pop();
              widget.nav?.open(SideTab.chats);
              account.openRoom(chat.id);
              account.openChat(topic.id);
            }),
        ]),
      _ => MediaTab(key: ValueKey(_tab), account: account, chatId: chat.id, kind: _tab),
    };

    Widget info(String label, String value) => Padding(
          padding: isMobile ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11) : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(children: [
            Text(label, style: isMobile ? uiText(17, 400, t.text, line: 22) : uiText(13, 500, t.text, line: 17), textScaler: TextScaler.noScaling),
            const SizedBox(width: 10),
            Expanded(child: Text(value, textAlign: TextAlign.right, style: isMobile ? uiText(17, 400, t.muted, line: 22) : uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling)),
          ]),
        );
    final facts = [
      info('Тип', room ? 'Комната' : 'Группа'),
      if (creator != null) info('Создал', '${creator['display_name']}'),
      if (chat.json['created_at'] != null) info('Создана', _date((chat.json['created_at'] as num).toInt())),
    ];
    if (isMobile) {
      final calls = account.calls;
      final callable = calls.canCall(chat);
      void startRename() => setState(() {
            _name.text = chat.title(me);
            _renaming = true;
          });
      void open([String? topic, bool? video]) {
        Navigator.of(context).pop();
        widget.nav?.open(SideTab.chats);
        if (chat.hasTopics) {
          account.openRoom(chat.id);
        } else {
          account.openChat(chat.id);
        }
        if (video != null) unawaited(calls.start(chat.id, video));
      }

      final face = ChatAvatar(account: account, chat: chat, myId: me, size: 104, fontSize: 36, dot: false);
      return ProfilePage(
        trailing: canRename && !_renaming ? NavButton(AppIcon.pencil, size: 20, onTap: startRename) : null,
        children: [
          ProfileHead(
            avatar: canEdit ? Press(dim: true, onTap: () => unawaited(_photo()), child: face) : face,
            name: _renaming
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    // Уход из поля сохраняет, как и «Ввод»
                    child: Focus(
                      onFocusChange: (focused) {
                        if (!focused) unawaited(_rename(chat));
                      },
                      child: SettingsCard(children: [IosFieldRow(controller: _name, autofocus: true, maxLength: 60, onSubmitted: () => unawaited(_rename(chat)))]),
                    ),
                  )
                : Text(chat.title(me), textAlign: TextAlign.center, style: uiText(24, 700, t.text, line: 30), textScaler: TextScaler.noScaling),
            about: '${membersLabel(members.length)} · $online в сети',
            extra: canEdit
                ? Press(dim: true, onTap: () => unawaited(_photo()), child: Text('Изменить фото', style: uiText(15, 400, t.accentInk, line: 20), textScaler: TextScaler.noScaling))
                : null,
          ),
          ProfileActions([
            (symbol: 'message', icon: AppIcon.bubble, label: 'Открыть', onTap: () => open()),
            if (callable && calls.prefs['audio'] != false) (symbol: 'phone', icon: AppIcon.phone, label: 'Звонок', onTap: () => open(null, false)),
            if (callable && calls.prefs['video'] != false) (symbol: 'video', icon: AppIcon.video, label: 'Видео', onTap: () => open(null, true)),
            chat.muted
                ? (symbol: 'bell', icon: AppIcon.bell, label: 'Включить', onTap: () => unawaited(account.unmute(chat.id)))
                : (symbol: 'bell.slash', icon: AppIcon.bellOff, label: 'Без звука', onTap: () => unawaited(showMuteSheet(context, account, chat))),
            if (canEdit && !room)
              (symbol: 'person.badge.plus', icon: AppIcon.userPlus, label: 'Добавить', onTap: () => setState(() {
                    _adding = true;
                    _picked.clear();
                    _search.clear();
                  })),
          ]),
          const SizedBox(height: 22),
          SettingsCard(children: facts),
          const SizedBox(height: 22),
          _Tabs(value: _tab, onChanged: (v) => setState(() => _tab = v), tabs: [
            ('members', 'Участники', true),
            if (chat.hasTopics) ('topics', 'Темы', true),
            ('media', 'Медиа', true),
            ('files', 'Файлы', true),
            ('links', 'Ссылки', true),
          ]),
          const SizedBox(height: 12),
          if (_tab == 'members') ...[
            iosSearch(context, _search, placeholder: 'Найти участника', onChanged: (_) => setState(() {}), onClear: () => setState(_search.clear)),
            if (filters)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _Tabs(value: _filter, onChanged: (v) => setState(() => _filter = v), tabs: [
                  ('all', 'Все ${members.length}', true),
                  ('local', 'Этот сервер ${members.length - foreign}', true),
                  if (foreign > 0) ('fed', 'Другие $foreign', true),
                  if (pending.isNotEmpty) ('pend', 'Ждут ответа ${pending.length}', true),
                ]),
              ),
            ...people(),
          ] else if (_tab == 'topics')
            SettingsCard(children: [
              for (final topic in topics)
                _chatCell(t, account, topic, topic.lastMessage == null ? 'Нет сообщений' : '${topic.lastMessage!['text'] ?? ''}', () {
                  Navigator.of(context).pop();
                  widget.nav?.open(SideTab.chats);
                  account.openRoom(chat.id);
                  account.openChat(topic.id);
                }),
            ])
          else
            SizedBox(height: MediaQuery.sizeOf(context).height * .6, child: MediaTab(key: ValueKey(_tab), account: account, chatId: chat.id, kind: _tab)),
          if (!room) ...[
            const SizedBox(height: 22),
            SettingsCard(children: [
              IosRow('Выйти из группы', color: t.danger, onTap: () => unawaited(_quit(chat, leave: true))),
              if (boss && !chat.mirror) IosRow('Удалить группу', color: t.danger, onTap: () => unawaited(_quit(chat, leave: false))),
            ]),
          ],
        ],
      );
    }
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Center(
        child: Hover(
          onTap: canEdit ? () => unawaited(_photo()) : null,
          builder: (context, hovered) => SizedBox(
            width: 88,
            height: 88,
            child: Stack(clipBehavior: Clip.none, children: [
              ChatAvatar(account: account, chat: chat, myId: me, size: 88, fontSize: 30, dot: false),
              if (canEdit)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle, border: Border.all(color: t.sideBg, width: 3)),
                    child: const Center(child: Ic(AppIcon.camera, size: 13, color: Colors.white)),
                  ),
                ),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 16),
      if (_renaming)
        // Enter или уход из поля — сохранить, Escape — отменить
        SettingsField(
          controller: _name,
          autofocus: true,
          maxLength: 60,
          onSubmitted: () => unawaited(_rename(chat)),
          onBlur: () => unawaited(_rename(chat)),
          onCancel: () => setState(() => _renaming = false),
        )
      else
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Line(chat.title(me), uiText(20, 700, t.text, line: 26))),
          if (canRename) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Переименовать',
              child: Hover(
                onTap: () => setState(() {
                  _name.text = chat.title(me);
                  _renaming = true;
                }),
                builder: (context, hovered) => Container(
                  width: isMobile ? 32 : 28,
                  height: isMobile ? 32 : 28,
                  decoration: BoxDecoration(color: hovered ? t.sel : t.surf2, borderRadius: BorderRadius.circular(isMobile ? 16 : 10)),
                  child: Center(child: Ic(AppIcon.pencil, size: 14, color: hovered ? t.text : t.text2)),
                ),
              ),
            ),
          ],
        ]),
      Text('${membersLabel(members.length)} · $online в сети', textAlign: TextAlign.center, style: uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
      const SizedBox(height: 16),
      if (canEdit && !room) ...[
        ActionRow(icon: AppIcon.userPlus, label: 'Добавить участника', onTap: () => setState(() {
              _adding = true;
              _picked.clear();
              _search.clear();
            })),
        const SizedBox(height: 6),
      ],
      // Ссылку для человека без учётной записи создаёт хозяин группы или администратор (в комнате — администратор)
      // На телефоне гостевые ссылки не создают
      if (!isMobile && !chat.mirror && (room ? flag(account.announcements.rights['is_admin']) || flag(account.session?.user['is_admin']) : boss)) ...[
        ActionRow(icon: AppIcon.link, label: 'Гостевая ссылка', onTap: () => unawaited(guestLinksDialog(context, account, chat.id, chat.title(me)))),
        const SizedBox(height: 6),
      ],
      if (!room) ...[
        ActionRow(icon: AppIcon.leave, label: 'Выйти', danger: true, onTap: () => unawaited(_quit(chat, leave: true))),
        if (boss && !chat.mirror) ...[
          const SizedBox(height: 6),
          ActionRow(icon: isMobile ? AppIcon.trash : AppIcon.close, label: 'Удалить группу', danger: true, onTap: () => unawaited(_quit(chat, leave: false))),
        ],
        const SizedBox(height: 6),
      ],
      SettingsCard(children: isMobile ? facts : [Column(children: facts)]),
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Tabs(value: _tab, onChanged: (v) => setState(() => _tab = v), tabs: [
        ('members', 'Участники ${members.length}', true),
        if (chat.hasTopics) ('topics', 'Темы', true),
        ('media', 'Медиа', true),
        ('files', 'Файлы', true),
        ('links', 'Ссылки', true),
      ]),
      const SizedBox(height: 12),
      Expanded(child: body),
    ]);
    return WindowCard(title: room ? 'Комната' : 'Группа', width: 900, height: 620, child: _Columns(left: left, right: right));
  }

  Future<void> _quit(Chat chat, {required bool leave}) async {
    if (!await confirmDialog(context, leave ? 'Выйти из группы?' : 'Удалить чат? Для вас он исчезнет из списка.', ok: leave ? 'Выйти' : 'Удалить')) return;
    final ok = await account.removeChat(chat.id, leave: leave);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      showActionToast(context, leave ? 'Не удалось выйти из группы' : 'Не удалось удалить чат');
    }
  }

  Widget _member(Tokens t, Chat chat, Map<String, dynamic> m, bool canRemove) {
    final id = (m['id'] as num).toInt(), me = account.userId;
    final person = account.person(id) ?? m;
    final online = id == me || account.presence[id] == 'online';
    final status = id == me ? 'в сети' : statusText(account, id).toLowerCase();
    Future<void> remove() async {
      if (!await confirmDialog(context, 'Убрать ${person['display_name']} из группы?', ok: 'Убрать')) return;
      _error(await account.removeMember(chat.id, id));
    }

    if (isMobile) {
      final row = _personLine(t, person, '${person['display_name']}${id == me ? ' (вы)' : ''}', status,
          highlight: online, note: id == chat.createdBy ? 'создатель' : null, onTap: () => unawaited(profileDialog(context, account, id, widget.nav)));
      final contact = id != me && account.needsContact(id), removable = canRemove && id != me && id != chat.createdBy;
      if (!contact && !removable) return row;
      return SwipeRow(
        key: ValueKey('member-$id'),
        background: t.sideBg,
        actions: () => (
          const <SwipeAction>[],
          [
            if (contact)
              SwipeAction(AppIcon.userPlus, 'В контакты', t.accentFill, () => unawaited(account.addContactOf(id).then((message) {
                    if (mounted) showActionToast(context, message);
                  }))),
            if (removable) SwipeAction(AppIcon.trash, 'Убрать', t.danger, () => unawaited(remove())),
          ],
        ),
        child: row,
      );
    }
    return Hover(
      onTap: () => unawaited(profileDialog(context, account, id, widget.nav)),
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        color: hovered ? t.hover : null,
        child: Row(children: [
          PersonAvatar(account: account, person: person, size: 40, fontSize: 14, dot: false),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Line('${person['display_name']}${id == me ? ' (вы)' : ''}', uiText(13.5, 600, t.text, line: 18)),
              Line(status, uiText(12, 400, online ? t.accentInk : t.text2, line: 16)),
            ]),
          ),
          if (hovered && id != me && account.needsContact(id))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SettingsButton('В контакты', small: true, onTap: () async {
                final message = await account.addContactOf(id);
                if (context.mounted) showActionToast(context, message);
              }),
            ),
          if (id == chat.createdBy)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(8)),
              child: Text('создатель', style: uiText(11, 600, t.accentInk, line: 14), textScaler: TextScaler.noScaling),
            ),
          if (canRemove && id != me && id != chat.createdBy)
            IconBtn(
                quiet: true,
                tooltip: 'Убрать из группы',
                icon: (color) => Ic(AppIcon.close, size: 16, color: color),
                onTap: () async {
                  if (!await confirmDialog(context, 'Убрать ${person['display_name']} из группы?', ok: 'Убрать')) return;
                  _error(await account.removeMember(chat.id, id));
                }),
        ]),
      ),
    );
  }

  /// Строка человека в списке iOS: аватарка, имя и подпись, справа — пометка.
  Widget _personLine(Tokens t, Map<String, dynamic> person, String name, String about, {bool highlight = false, String? note, VoidCallback? onTap}) => Press(
        onTap: onTap,
        color: t.sideBg,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            PersonAvatar(account: account, person: person, size: 40, fontSize: 14, dot: false),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Line(name, uiText(17, 400, t.text, line: 22)),
                Line(about, uiText(13, 400, highlight ? t.accentInk : t.muted, line: 17)),
              ]),
            ),
            if (note != null) Text(note, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling),
          ]),
        ),
      );

  // Приглашённый, ещё не ответивший: переписки с ним нет, приглашение можно отменить
  Widget _invited(Tokens t, Chat chat, Map<String, dynamic> m, bool canCancel) {
    final id = (m['id'] as num).toInt();
    if (isMobile) {
      final row = _personLine(t, m, '${m['display_name']}', '@${m['server_id']}:${m['login']}', note: 'ждёт ответа');
      if (!canCancel) return row;
      return SwipeRow(
        key: ValueKey('invited-$id'),
        background: t.sideBg,
        actions: () => (
          const <SwipeAction>[],
          [
            SwipeAction(AppIcon.close, 'Отменить', t.danger, () => unawaited(() async {
                  if (!await confirmDialog(context, 'Отменить приглашение для ${m['display_name']}?', ok: 'Отменить приглашение')) return;
                  _error(await account.removeMember(chat.id, id));
                }())),
          ],
        ),
        child: row,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(children: [
        PersonAvatar(account: account, person: m, size: 40, fontSize: 14, dot: false),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Line('${m['display_name']}', uiText(13.5, 600, t.text, line: 18)),
            Line('@${m['server_id']}:${m['login']}', uiText(12, 400, t.text2, line: 16)),
          ]),
        ),
        Text('ждёт ответа', style: uiText(11, 600, t.accentInk, line: 14), textScaler: TextScaler.noScaling),
        if (canCancel) ...[
          const SizedBox(width: 8),
          IconBtn(
              quiet: true,
              tooltip: 'Отменить приглашение',
              icon: (color) => Ic(AppIcon.close, size: 16, color: color),
              onTap: () async {
                if (!await confirmDialog(context, 'Отменить приглашение для ${m['display_name']}?', ok: 'Отменить приглашение')) return;
                _error(await account.removeMember(chat.id, id));
              }),
        ],
      ]),
    );
  }

  // Добавление участников
  Widget _addWindow(Tokens t, Chat chat) {
    final present = {for (final m in chat.members) (m['id'] as num).toInt()};
    final query = _search.text.trim().toLowerCase();
    final people = [
      for (final u in account.pickable)
        if (!present.contains((u['id'] as num).toInt()) && personMatches(u, query)) u,
    ]..sort((a, b) => naturalCompare('${a['display_name']}', '${b['display_name']}'));
    return WindowCard(
      title: 'Добавить участников',
      action: isMobile ? DoneButton(onTap: _picked.isEmpty
              ? null
              : () async {
                  String? error;
                  for (final id in _picked.toList()) {
                    error = await account.addMember(chat.id, id) ?? error;
                  }
                  _error(error);
                  if (mounted) {
                    setState(() {
                      _adding = false;
                      _search.clear();
                    });
                  }
                }) : null,
      subtitle: 'Выбрано: ${_picked.length}',
      width: 460,
      height: isMobile ? null : 640,
      onBack: () => setState(() {
        _adding = false;
        _search.clear();
      }),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: isMobile ? MainAxisSize.min : MainAxisSize.max, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: isMobile
              ? iosSearch(context, _search, onChanged: (_) => setState(() {}), onClear: () => setState(_search.clear))
              : SettingsField(controller: _search, placeholder: 'Поиск...', autofocus: true, onChanged: (_) => setState(() {})),
        ),
        _fill(
          ListView(shrinkWrap: isMobile, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            for (final u in people)
              PersonRow(
                account: account,
                person: u,
                selected: _picked.contains((u['id'] as num).toInt()),
                trailing: _check(t, _picked.contains((u['id'] as num).toInt())),
                onTap: () => setState(() {
                  final id = (u['id'] as num).toInt();
                  _picked.contains(id) ? _picked.remove(id) : _picked.add(id);
                }),
              ),
          ]),
        ),
        if (!isMobile) Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: SettingsButton('Добавить', wide: true, kind: ButtonKind.solid, onTap: _picked.isEmpty
              ? null
              : () async {
                  String? error;
                  for (final id in _picked.toList()) {
                    error = await account.addMember(chat.id, id) ?? error;
                  }
                  _error(error);
                  if (mounted) {
                    setState(() {
                      _adding = false;
                      _search.clear();
                    });
                  }
                }),
        ),
      ]),
    );
  }
}

String _date(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  const months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
  return '${d.day} ${months[d.month - 1]} ${d.year} г.';
}

/// Окно в две колонки: слева личность, действия и сведения, справа вкладки и списки.
class _Columns extends StatelessWidget {
  const _Columns({required this.left, required this.right});

  final Widget left, right;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    // Телефон: сверху сведения, под ними вкладки — одной прокручиваемой колонкой
    if (isMobile) {
      return LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 14), child: left),
            SizedBox(height: box.maxHeight * .85, child: Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: right)),
          ]),
        ),
      );
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        width: 310,
        decoration: BoxDecoration(border: Border(right: BorderSide(color: dividerColor(t)))),
        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 18), child: left),
      ),
      Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(14, 4, 14, 14), child: right)),
    ]);
  }
}

/// Действие строкой: значок в квадрате, подпись и стрелка.
class ActionRow extends StatelessWidget {
  const ActionRow({super.key, required this.icon, required this.label, required this.onTap, this.danger = false});

  final AppIcon icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final color = danger ? t.danger : t.text;
    // Телефон: строка действия iOS — значок и подпись цветом, без квадрата и стрелки
    if (isMobile) {
      final tint = danger ? t.danger : t.accentInk;
      return Press(
        onTap: onTap,
        color: cardColor(t),
        radius: BorderRadius.circular(25),
        child: SizedBox(
          height: 50,
          child: Row(children: [
            const SizedBox(width: 16),
            Ic(icon, size: 21, color: tint),
            const SizedBox(width: 14),
            Expanded(child: Line(label, uiText(17, 400, tint, line: 22))),
          ]),
        ),
      );
    }
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        height: 47,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: danger ? Color.lerp(t.sideBg, t.danger, hovered ? .18 : .11) : (hovered ? t.sel : cardColor(t)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: danger ? t.danger.withValues(alpha: .1) : t.accentSoft, borderRadius: BorderRadius.circular(12)),
            child: Center(child: Ic(icon, size: 16, color: danger ? t.danger : t.accentInk)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Line(label, uiText(13, 600, color, line: 17))),
          Ic(AppIcon.next, size: 14, color: t.muted),
        ]),
      ),
    );
  }
}

/// Список в окне: на телефоне — по содержимому (панель растёт вместе с ним), на компьютере — всё место.
Widget _fill(Widget child) => isMobile ? Flexible(child: child) : Expanded(child: child);
