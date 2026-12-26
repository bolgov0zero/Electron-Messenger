// Окна про людей и группы: добавить контакт, новый чат, выбор вида чата, профиль человека, окно группы
// и меню контакта (openAddContact, openNewChat, openChatTypePicker, renderProfile, renderGroupProfile).
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import '../core/markup.dart';
import '../core/models.dart';
import '../platform/image_tools.dart';
import '../platform/open_url.dart';
import 'chat_row.dart' show ChatAvatar;
import 'contacts.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'nav.dart';
import 'settings/kit.dart';

/// Окно поверх приложения: появление и затемнение как у остальных окон клиента.
Future<T?> showWindow<T>(BuildContext context, Widget Function(BuildContext context) builder) => showGeneralDialog<T>(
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
  const WindowCard({super.key, required this.title, required this.child, this.width = 400, this.height, this.onBack, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;
  final double width;
  final double? height;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    return Container(
      width: width > window.width - 24 ? window.width - 24 : width,
      height: height == null ? null : (height! > window.height - 24 ? window.height - 24 : height),
      constraints: BoxConstraints(maxHeight: window.height - 24),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(24), boxShadow: t.popShadow),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 18, 8),
          child: Row(children: [
            if (onBack != null) ...[_round(t, AppIcon.back, onBack!), const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
                if (subtitle != null) Text(subtitle!, style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
              ]),
            ),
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
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: hovered ? t.sel : t.hover, shape: BoxShape.circle),
          child: Center(child: Ic(icon, size: 14, color: hovered ? t.text : t.muted)),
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

Future<void> addContactDialog(BuildContext context, AccountSession account) => showWindow<void>(context, (_) => _AddContact(account: account, host: context));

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

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return WindowCard(
      title: 'Добавить контакт',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Введите логин человека точно. Если он на другом сервере, укажите адрес: @сервер:логин. Он не узнает, что вы его добавили.',
              style: uiText(13, 400, t.text2, line: 19), textScaler: TextScaler.noScaling),
          const SizedBox(height: 14),
          Row(children: [
            Text('@', style: uiText(15, 600, t.muted, line: 20), textScaler: TextScaler.noScaling),
            const SizedBox(width: 8),
            Expanded(
              child: SettingsField(
                  controller: _login,
                  placeholder: 'логин или сервер:логин',
                  autofocus: true,
                  bad: _error != null,
                  onChanged: (value) {
                    // «@» нарисована перед полем: вставленную со ссылкой убираем
                    if (value.startsWith('@')) _login.text = value.replaceFirst(RegExp(r'^@+'), '');
                    setState(() => _error = null);
                  },
                  onSubmitted: () => unawaited(_add())),
            ),
          ]),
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

/// Клик по контакту: личный или секретный.
Future<void> chatKindDialog(BuildContext context, AccountSession account, int userId, Nav? nav) => showWindow<void>(
      context,
      (dialog) => WindowCard(
        title: 'Новый чат',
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
                  showActionToast(context, 'Секретные чаты в новом клиенте пока не открываются');
                }),
          ]),
        ),
      ),
    );

Future<void> newChatDialog(BuildContext context, AccountSession account, Nav? nav) => showWindow<void>(context, (_) => _NewChat(account: account, nav: nav, host: context));

enum _Step { kind, person, group }

class _NewChat extends StatefulWidget {
  const _NewChat({required this.account, required this.nav, required this.host});

  final AccountSession account;
  final Nav? nav;
  final BuildContext host;

  @override
  State<_NewChat> createState() => _NewChatState();
}

class _NewChatState extends State<_NewChat> {
  var _step = _Step.kind;
  final _search = TextEditingController(), _name = TextEditingController();
  final _picked = <int>{};
  String? _avatar;
  var _busy = false;

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Изображения', extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'], uniformTypeIdentifiers: ['public.image']),
    ]);
    if (file == null) return;
    final jpeg = await avatarJpeg(await file.readAsBytes());
    if (mounted && jpeg != null) setState(() => _avatar = jpeg);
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

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    if (_step == _Step.kind) {
      return WindowCard(
        title: 'Новый чат',
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            _Kind(icon: AppIcon.csUser, title: 'Личный чат', about: 'Личная переписка с пользователем', onTap: () => setState(() => _step = _Step.person)),
            const SizedBox(height: 10),
            _Kind(
                icon: AppIcon.lock,
                title: 'Секретный чат',
                about: 'Сквозное шифрование, сообщения только на ваших устройствах',
                onTap: () => showActionToast(widget.host, 'Секретные чаты в новом клиенте пока не открываются')),
            const SizedBox(height: 10),
            _Kind(icon: AppIcon.people, title: 'Группа', about: 'Общий чат с несколькими участниками', onTap: () => setState(() => _step = _Step.group)),
          ]),
        ),
      );
    }
    final group = _step == _Step.group;
    final query = _search.text.trim().toLowerCase();
    // Людей с других серверов при создании группы не взять: их приглашают в уже созданную
    final people = [
      for (final u in widget.account.pickable)
        if (personMatches(u, query) && !(group && u['federated'] == true)) u,
    ]..sort((a, b) => naturalCompare('${a['display_name']}', '${b['display_name']}'));
    return WindowCard(
      title: group ? 'Новая группа' : 'Личный чат',
      subtitle: group ? 'Выбрано: ${_picked.length}' : null,
      height: 560,
      onBack: () => setState(() {
        _step = _Step.kind;
        _picked.clear();
        _search.clear();
      }),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                  child: _avatar == null
                      ? Center(child: Ic(AppIcon.pencil, size: 16, color: hovered ? t.text : t.muted))
                      : Image.memory(const _Base64().decode(_avatar!), fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: SettingsField(controller: _name, placeholder: 'Название группы', autofocus: true, maxLength: 60, onChanged: (_) => setState(() {}))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SettingsField(controller: _search, placeholder: 'Поиск...', autofocus: !group, onChanged: (_) => setState(() {})),
        ),
        Expanded(
          child: people.isEmpty
              ? Center(child: Text('Никого не нашлось', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
              : ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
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
                          unawaited(_openDirect(widget.account, id, widget.nav));
                        }
                      },
                    ),
                ]),
        ),
        if (group)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SettingsButton(_busy ? 'Создаю…' : 'Создать группу', wide: true, kind: ButtonKind.solid, onTap: _name.text.trim().isNotEmpty && !_busy ? () => unawaited(_create()) : null),
          ),
      ]),
    );
  }
}

Widget _check(Tokens t, bool on) => Container(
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
      if (person['contact'] == true) PopupMenuItem(value: 'remove', height: 34, child: Text('Удалить из контактов', style: uiText(13, 500, t.danger))),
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

// ── Вложения чата (медиа, файлы, ссылки) ──

/// Вкладки окна профиля и группы: подгружаются страницами по мере прокрутки.
class MediaTab extends StatefulWidget {
  const MediaTab({super.key, required this.account, required this.chatId, required this.kind});

  final AccountSession account;
  final int chatId;
  /// media, files или links.
  final String kind;

  @override
  State<MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends State<MediaTab> {
  final _items = <Map<String, dynamic>>[];
  var _loading = true, _more = false, _failed = false;
  int? _before;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final page = await widget.account.chatMedia(widget.chatId, widget.kind, before: _before);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (page == null) {
        _failed = true;
        return;
      }
      final items = (page['items'] as List? ?? const []).cast<Map<String, dynamic>>();
      _items.addAll(items);
      _more = page['hasMore'] == true && items.isNotEmpty;
      _before = (page['next'] as num?)?.toInt() ?? (items.lastOrNull?['message_id'] as num?)?.toInt() ?? (items.lastOrNull?['id'] as num?)?.toInt();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget note(String text) => Padding(
        padding: const EdgeInsets.all(24), child: Text(text, textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling));
    if (_loading) return note('Загрузка…');
    if (_failed) return note('Нет соединения с сервером');
    if (_items.isEmpty) return note(widget.kind == 'media' ? 'Фото и видео пока нет' : widget.kind == 'files' ? 'Файлов пока нет' : 'Ссылок пока нет');
    String url(Map<String, dynamic> item) => '${item['url'] ?? item['link'] ?? ''}';
    final content = widget.kind == 'media'
        ? Wrap(spacing: 4, runSpacing: 4, children: [
            for (final item in _items)
              Container(
                width: 96,
                height: 96,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(10)),
                child: '${item['mime'] ?? ''}'.startsWith('video/') && item['thumb'] == null
                    ? Center(child: Ic(AppIcon.video, size: 24, color: t.muted))
                    : Image.network('${widget.account.fileUrl('${item['thumb'] ?? item['url']}')}', fit: BoxFit.cover, errorBuilder: (_, _, _) => Center(child: Ic(AppIcon.warning, size: 18, color: t.muted))),
              ),
          ])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            for (final item in _items)
              Hover(
                onTap: widget.kind == 'links'
                    ? () async {
                        if (webUrl(url(item)) == null) return;
                        if (await linkDialog(context, url(item))) await openInBrowser(url(item));
                      }
                    : null,
                builder: (context, hovered) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: hovered && widget.kind == 'links' ? t.hover : null, borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    Ic(widget.kind == 'files' ? AppIcon.paperclip : AppIcon.external, size: 16, color: t.accentInk),
                    const SizedBox(width: 10),
                    Expanded(child: Line(widget.kind == 'files' ? '${item['name'] ?? 'Файл'}' : url(item), uiText(13, 500, t.text, line: 17))),
                  ]),
                ),
              ),
          ]);
    return NotificationListener<ScrollEndNotification>(
      onNotification: (n) {
        if (_more && n.metrics.extentAfter < 200) {
          _more = false;
          _load();
        }
        return false;
      },
      child: SingleChildScrollView(padding: const EdgeInsets.all(8), child: content),
    );
  }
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
    return Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        for (final (key, label, enabled) in tabs)
          Expanded(
            child: Opacity(
              opacity: enabled ? 1 : .4,
              child: Hover(
                onTap: enabled ? () => onChanged(key) : null,
                builder: (context, hovered) => Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: key == value ? (t.dark ? const Color(0xFF2D353F) : t.sideBg) : null,
                      borderRadius: BorderRadius.circular(11),
                      boxShadow: key == value ? t.segmentShadow : null),
                  child: Line(label, uiText(12.5, 600, key == value || hovered ? t.text : t.text2, line: 15)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// ── Профиль человека ──

Future<void> profileDialog(BuildContext context, AccountSession account, int userId, Nav? nav) =>
    showWindow<void>(context, (_) => _Profile(account: account, userId: userId, nav: nav, host: context));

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
    final error = u['contact'] == true ? await account.removeContact(widget.userId) : (await account.addContact('${u['username']}')).$1;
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
  Widget build(BuildContext context) => ListenableBuilder(listenable: account, builder: (context, _) => _window(context));

  Widget _window(BuildContext context) {
    final t = Tokens.of(context);
    final u = _find();
    if (u == null) return const WindowCard(title: 'Профиль', child: Padding(padding: EdgeInsets.all(24), child: Text('Человек не найден')));
    final federated = u['federated'] == true;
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
      Center(child: PersonAvatar(account: account, person: u, size: 96, fontSize: 30, dot: false)),
      const SizedBox(height: 12),
      Text('${u['display_name'] ?? u['username']}', textAlign: TextAlign.center, style: uiText(18, 700, t.text, line: 23), textScaler: TextScaler.noScaling),
      Text(status, textAlign: TextAlign.center, style: uiText(12.5, 400, account.presence[widget.userId] == 'online' ? t.accentInk : t.text2, line: 17), textScaler: TextScaler.noScaling),
      if (tag != null && tag.isNotEmpty)
        Center(child: Padding(padding: const EdgeInsets.only(top: 6), child: Text(tag, style: uiText(11, 600, nameColor(avatarColorName(0, tag), t), line: 15), textScaler: TextScaler.noScaling))),
      const SizedBox(height: 14),
      SettingsButton('Написать', wide: true, kind: ButtonKind.solid, icon: AppIcon.bubble, onTap: () {
        Navigator.of(context).pop();
        unawaited(_openDirect(account, widget.userId, widget.nav));
      }),
      if (canContact) ...[
        const SizedBox(height: 8),
        SettingsButton(u['contact'] == true ? 'Из контактов' : 'В контакты', wide: true, icon: AppIcon.userPlus, onTap: () => unawaited(_contact(u))),
      ],
      const SizedBox(height: 8),
      SettingsButton(blocked ? 'Разблокировать' : 'Заблокировать', wide: true, kind: blocked ? ButtonKind.secondary : ButtonKind.danger, icon: AppIcon.ban, onTap: () => unawaited(_block(u, blocked))),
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
        if (canContact) row('В ваших контактах', u['contact'] == true ? 'Да' : 'Нет'),
      ]),
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Tabs(
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
          tabs: [
            ('groups', 'Общие группы${groups.isEmpty ? '' : ' ${groups.length}'}', true),
            ('media', 'Медиа', direct != null),
            ('files', 'Файлы', direct != null),
            ('links', 'Ссылки', direct != null),
          ]),
      const SizedBox(height: 8),
      Expanded(
        child: _tab == 'groups'
            ? (groups.isEmpty
                ? Center(child: Text('Общих групп пока нет', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
                : ListView(children: [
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
    return WindowCard(
      title: 'Профиль',
      width: 720,
      height: 620,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 260, child: SingleChildScrollView(child: left)),
          const SizedBox(width: 16),
          Expanded(child: right),
        ]),
      ),
    );
  }
}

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
    showWindow<void>(context, (_) => _Group(account: account, chatId: chatId, nav: nav, host: context));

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
  var _tab = 'members';
  var _renaming = false, _adding = false;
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

  Future<void> _photo() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Изображения', extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'], uniformTypeIdentifiers: ['public.image']),
    ]);
    if (file == null) return;
    final jpeg = await avatarJpeg(await file.readAsBytes());
    _error(jpeg == null ? 'Не удалось прочитать картинку' : await account.setGroupAvatar(widget.chatId, jpeg));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: account, builder: (context, _) => _window(context));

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

    final body = switch (_tab) {
      'members' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(children: [
              Expanded(child: SettingsField(controller: _search, placeholder: 'Поиск участников', onChanged: (_) => setState(() {}))),
              if (canEdit && !room) ...[
                const SizedBox(width: 8),
                SettingsButton('Добавить', icon: AppIcon.userPlus, onTap: () => setState(() {
                      _adding = true;
                      _picked.clear();
                      _search.clear();
                    })),
              ],
            ]),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
              for (final m in shown)
                () {
                  final id = (m['id'] as num).toInt();
                  final person = account.person(id) ?? m;
                  return PersonRow(
                    account: account,
                    person: person,
                    onTap: () => unawaited(profileDialog(context, account, id, widget.nav)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(id == chat.createdBy ? 'создатель' : (id == me ? 'вы' : ''), style: uiText(11.5, 400, t.muted, line: 15), textScaler: TextScaler.noScaling),
                      if (canEdit && !room && id != me && id != chat.createdBy) ...[
                        const SizedBox(width: 6),
                        IconBtn(
                            tooltip: 'Убрать из группы',
                            icon: (color) => Ic(AppIcon.close, size: 16, color: color),
                            onTap: () async {
                              if (!await confirmDialog(context, 'Убрать ${person['display_name']} из группы?', ok: 'Убрать')) return;
                              _error(await account.removeMember(chat.id, id));
                            }),
                      ],
                    ]),
                  );
                }(),
            ]),
          ),
        ]),
      'topics' => ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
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

    return WindowCard(
      title: room ? 'Комната' : 'Группа',
      width: 460,
      height: 640,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(
          child: Hover(
            onTap: canEdit ? () => unawaited(_photo()) : null,
            builder: (context, hovered) => ChatAvatar(account: account, chat: chat, myId: me, size: 84, fontSize: 28, dot: false),
          ),
        ),
        const SizedBox(height: 10),
        if (_renaming)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Expanded(child: SettingsField(controller: _name, autofocus: true, maxLength: 60)),
              const SizedBox(width: 8),
              SettingsButton('Сохранить', kind: ButtonKind.solid, onTap: () async {
                final name = _name.text.trim();
                if (name.isNotEmpty && name != chat.title(me)) _error(await account.renameGroup(chat.id, name));
                if (mounted) setState(() => _renaming = false);
              }),
            ]),
          )
        else
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Line(chat.title(me), uiText(18, 700, t.text, line: 23))),
            if (canRename) ...[
              const SizedBox(width: 6),
              IconBtn(
                  icon: (color) => Ic(AppIcon.pencil, size: 14, color: color),
                  onTap: () => setState(() {
                        _name.text = chat.title(me);
                        _renaming = true;
                      })),
            ],
          ]),
        Text(
          '${membersLabel(members.length)} · $online в сети',
          textAlign: TextAlign.center,
          style: uiText(12.5, 400, t.text2, line: 17),
          textScaler: TextScaler.noScaling,
        ),
        if (creator != null)
          Text('${room ? 'Комнату' : 'Группу'} создал: ${creator['display_name']}',
              textAlign: TextAlign.center, style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _Tabs(value: _tab, onChanged: (v) => setState(() => _tab = v), tabs: [
            ('members', 'Участники', true),
            if (chat.hasTopics) ('topics', 'Темы', true),
            ('media', 'Медиа', true),
            ('files', 'Файлы', true),
            ('links', 'Ссылки', true),
          ]),
        ),
        const SizedBox(height: 8),
        Expanded(child: body),
        if (!room)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: SettingsButton(boss && !chat.mirror ? 'Удалить группу' : 'Выйти из группы', wide: true, kind: ButtonKind.danger, onTap: () async {
              final leave = !(boss && !chat.mirror);
              if (!await confirmDialog(context, leave ? 'Выйти из группы?' : 'Удалить чат? Для вас он исчезнет из списка.', ok: leave ? 'Выйти' : 'Удалить')) return;
              final ok = await account.removeChat(chat.id, leave: leave);
              if (!context.mounted) return;
              if (ok) {
                Navigator.of(context).pop();
              } else {
                showActionToast(context, leave ? 'Не удалось выйти из группы' : 'Не удалось удалить чат');
              }
            }),
          )
        else
          const SizedBox(height: 14),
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
      subtitle: 'Выбрано: ${_picked.length}',
      width: 460,
      height: 640,
      onBack: () => setState(() {
        _adding = false;
        _search.clear();
      }),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SettingsField(controller: _search, placeholder: 'Поиск...', autofocus: true, onChanged: (_) => setState(() {})),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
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
        Padding(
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
