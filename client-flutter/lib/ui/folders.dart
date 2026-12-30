// Папки чатов и пространства: боковая полоса, значок на аватарке, окно папки и раздел настроек.
import 'mobile/native.dart';
import 'mobile/symbols.dart';
import '../platform/mobile.dart';
import 'mobile/swipe_row.dart';
import 'mobile/ios.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/accounts.dart';
import '../core/appearance.dart';
import '../core/flag.dart';
import '../platform/app_shell.dart';
import 'design/motion.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/folder_icons.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import '../core/format.dart';
import 'popup.dart';
import 'people_dialogs.dart';
import 'settings/kit.dart';

const spaceColors = [0xFF30B46C, 0xFF8E6CF0, 0xFFF0A030, 0xFFEC5B8F, 0xFF2FB8C4, 0xFFE8604C];
const _allSpacesIcon = AppIcon('<rect width="7" height="7" x="3" y="3" rx="1"/><rect width="7" height="7" x="14" y="3" rx="1"/><rect width="7" height="7" x="14" y="14" rx="1"/><rect width="7" height="7" x="3" y="14" rx="1"/>', stroke: 1.9);

int folderColor(Map<String, dynamic> f) => 0xFF000000 | (int.tryParse('${f['color']}'.replaceFirst('#', ''), radix: 16) ?? 0x3390EC);
AppIcon folderIcon(Map<String, dynamic> f) => folderIcons[f['icon']] ?? folderIcons['folder']!;

String chatsLabel(int n) => '$n ${n % 10 == 1 && n % 100 != 11 ? 'чат' : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? 'чата' : 'чатов'}';

String _spaceAbout(Map<String, dynamic> s) {
  String form(int n, String one, String few, String many) => n % 10 == 1 && n % 100 != 11 ? one : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? few : many;
  final servers = (s['servers'] as num?)?.toInt() ?? 0, people = (s['people'] as num?)?.toInt() ?? 0;
  return flag(s['shared']) ? 'Общее пространство · $servers ${form(servers, 'сервер', 'сервера', 'серверов')}' : '$people ${form(people, 'человек', 'человека', 'человек')}';
}

String _spaceInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  final first = words.first.isEmpty ? '?' : words.first;
  return (first[0] + (words.length > 1 ? words[1][0] : (first.length > 1 ? first[1] : ''))).toUpperCase();
}

/// Нужна ли полоса слева: есть папки или включённые пространства.
/// «Скрыть панель»: список прячется и выезжает от левого края, окно сужается на его ширину.
void toggleSidebar(AccountSession account) {
  final shell = AppShell.current;
  if (shell == null) return appearance.change(hideSidebar: !appearance.hideSidebar);
  unawaited(shell.toggleSidebar(rail: railShown(account, shell.accounts)));
}

bool railShown(AccountSession account, [Accounts? accounts]) => (accounts?.listed.length ?? 0) > 1 || account.folders.isNotEmpty || account.spacesShown;

/// Полоса слева: папки, пространства и своя аватарка внизу.
class SideRail extends StatelessWidget {
  const SideRail({super.key, required this.account, required this.onProfile, this.accounts});

  final AccountSession account;
  final Accounts? accounts;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([account, accounts]),
      builder: (context, _) {
        final folder = account.folder, space = account.space;
        final me = account.userId;
        final user = account.session?.user ?? const {};
        final spaces = <Widget>[
          if (account.spacesShown) ...[
            _RailButton(
              id: 'all',
              tip: 'Общий вид',
              sub: 'Все пространства',
              active: space == null,
              color: t.accent,
              badge: account.unreadIn((_) => true),
              onTap: () => account.selectSpace(null),
              child: Ic(_allSpacesIcon, size: 24, color: t.accent),
            ),
            for (final (i, s) in account.spaces.indexed)
              _RailButton(
                id: (s['id'] as num).toInt(),
                tip: '${s['name']}',
                sub: _spaceAbout(s),
                active: space == (s['id'] as num).toInt(),
                color: Color(spaceColors[i % spaceColors.length]),
                badge: account.unreadIn((c) => account.chatInSpace(c, (s['id'] as num).toInt())),
                onTap: () => account.selectSpace((s['id'] as num).toInt()),
                child: Text(_spaceInitials('${s['name']}'), style: uiText(14, 700, Color(spaceColors[i % spaceColors.length]), line: 18), textScaler: TextScaler.noScaling),
              ),
          ],
        ];
        final folders = <Widget>[
          if (account.folders.isNotEmpty) ...[
            _RailButton(
              id: 'all',
              tip: 'Все чаты',
              sub: chatsLabel(account.chats.length),
              active: folder == null,
              color: t.accent,
              badge: account.unreadIn((c) => account.folders.any((f) => account.folderChats(f).contains(c.id))),
              onTap: () => account.selectFolder(null),
              child: Ic(folderIcons['chat']!, size: 24, color: t.accent),
            ),
            for (final f in account.folders)
              _RailButton(
                id: (f['id'] as num).toInt(),
                tip: '${f['name']}',
                sub: chatsLabel(account.folderChats(f).length),
                active: folder == (f['id'] as num).toInt(),
                color: Color(folderColor(f)),
                badge: account.unreadIn((c) => account.folderChats(f).contains(c.id)),
                onTap: () => account.selectFolder((f['id'] as num).toInt()),
                onMenu: (at) => showFolderMenu(context, account, f, at),
                child: Ic(folderIcon(f), size: 24, color: Color(folderColor(f))),
              ),
          ],
        ];
        // Три блока — три своих выделения: в каждом выбран свой пункт
        Widget group(Object selected, List<Widget> buttons) => SlideSelection(
              selected: selected,
              decoration: _RailPill(t),
              child: Column(children: [
                for (final (i, b) in buttons.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 10), child: Center(child: b)),
              ]),
            );
        return Padding(
          padding: const EdgeInsets.only(top: 56, bottom: 14),
          child: Column(children: [
            Expanded(
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  child: Column(children: [
                    if (spaces.isNotEmpty) group(space ?? 'all', spaces),
                    if (spaces.isNotEmpty && folders.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Container(width: 28, height: 1, color: t.line.withValues(alpha: .1))),
                    if (folders.isNotEmpty) group(folder ?? 'all', folders),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if ((accounts?.listed.length ?? 0) > 1)
              SlideSelection(
                selected: accounts!.current.id,
                decoration: _RailPill(t, plate: false),
                child: Column(children: [
                  for (final (i, e) in accounts!.listed.indexed)
                    Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 10), child: _AccountButton(accounts: accounts!, entry: e, onProfile: onProfile)),
                ]),
              )
            else
            Hover(
              onTap: onProfile,
              builder: (context, hovered) => SizedBox(
                width: 46,
                height: 46,
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned(
                    left: 5,
                    top: 5,
                    child: Avatar(size: 36, fontSize: 14, letters: initials('${user['display_name'] ?? ''}'), color: avatarColorName(me, user['tag'] as String?), url: account.avatarUrl('users', me)),
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(width: 12, height: 12, decoration: BoxDecoration(color: const Color(0xFF34C759), shape: BoxShape.circle, boxShadow: [BoxShadow(color: t.surf2, spreadRadius: 2)])),
                  ),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Учётная запись внизу полосы: аватарка со своим статусом; открытая показывает профиль, другая переключает.
class _AccountButton extends StatelessWidget {
  const _AccountButton({required this.accounts, required this.entry, required this.onProfile});

  final Accounts accounts;
  final AccountEntry entry;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final meta = entry.meta, s = entry.session;
    final active = identical(entry, accounts.current);
    final userId = (meta?['userId'] as num?)?.toInt() ?? 0;
    final name = '${meta?['name'] ?? 'Вход не выполнен'}', server = '${meta?['server'] ?? ''}', system = '${meta?['serverName'] ?? ''}';
    final unread = active ? 0 : s.unreadTotal;
    final status = s.ownStatus;
    return Tooltip(
      richMessage: TextSpan(children: [
        if (system.isNotEmpty) TextSpan(text: '${system.toUpperCase()}\n', style: uiText(10.5, 700, t.accentInk, line: 16, spacing: .5)),
        TextSpan(text: name, style: uiText(12.5, 600, t.text, line: 17)),
        if (server.isNotEmpty) TextSpan(text: '\n$server', style: uiText(11.5, 400, t.muted, line: 15)),
      ]),
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(10), boxShadow: t.popShadow),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      positionDelegate: (c) => Offset(c.target.dx + 38, c.target.dy - c.tooltipSize.height / 2),
      child: Hover(
        onTap: () => active ? onProfile() : accounts.select(entry.id),
        builder: (context, hovered) => SizedBox(
          width: 46,
          height: 46,
          child: Stack(clipBehavior: Clip.none, children: [
            // Отметка открытой записи у левого края полосы — та же, что у папки
            Positioned.fill(child: SlideTarget(id: entry.id, child: const SizedBox())),
            Positioned(
              left: 5,
              top: 5,
              child: AnimatedScale(
                scale: hovered ? 1.06 : 1,
                duration: const Duration(milliseconds: 160),
                child: Avatar(
                  size: 36,
                  fontSize: 13,
                  letters: meta == null ? '?' : initials(name),
                  color: meta == null ? 'av-default' : avatarColorName(userId, meta['tag'] as String?),
                  url: s.session == null ? null : s.avatarUrl('users', userId),
                ),
              ),
            ),
            if (status != 'offline')
              Positioned(
                right: 2,
                bottom: 2,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(color: status == 'away' ? const Color(0xFFFF9F0A) : const Color(0xFF34C759), shape: BoxShape.circle, boxShadow: [BoxShadow(color: t.sideBg, spreadRadius: 2)]),
                ),
              ),
            // В правом верхнем углу аватарки, как у папок
            Positioned(
              top: -2,
              right: -2,
              child: PopBadge(
                label: unread > 0 ? (unread > 99 ? '99+' : '$unread') : null,
                builder: (label) => Container(
                  constraints: const BoxConstraints(minWidth: 20),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.sideBg, width: 2)),
                  child: Center(widthFactor: 1, child: Text(label, style: uiText(11, 600, Colors.white, line: 11), textScaler: TextScaler.noScaling)),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({required this.id, required this.tip, required this.sub, required this.active, required this.color, required this.badge, required this.onTap, required this.child, this.onMenu});

  final Object id;
  final String tip, sub;
  final bool active;
  final Color color;
  final int badge;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Tooltip(
      richMessage: TextSpan(children: [
        TextSpan(text: '$tip\n', style: uiText(12.5, 600, t.text, line: 17)),
        TextSpan(text: sub, style: uiText(11.5, 400, t.muted, line: 15)),
      ]),
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(10), boxShadow: t.popShadow),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      positionDelegate: (c) => Offset(c.target.dx + 38, c.target.dy - c.tooltipSize.height / 2),
      child: Listener(
        onPointerDown: (e) {
          if (e.buttons == 2) onMenu?.call(e.position);
        },
        child: Hover(
          onTap: onTap,
          builder: (context, hovered) => SizedBox(
            width: 49,
            height: 49,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned.fill(
                child: SlideTarget(
                  id: id,
                  child: Center(child: child),
                ),
              ),
              Positioned(
                right: -4,
                top: -4,
                child: PopBadge(
                  label: badge > 0 ? (badge > 99 ? '99+' : '$badge') : null,
                  builder: (label) => Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Color.lerp(Colors.black, t.accent, .62), borderRadius: BorderRadius.circular(10)),
                    child: Text(label, style: uiText(11, 600, Colors.white, line: 14), textScaler: TextScaler.noScaling),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Значок папки в левом верхнем углу аватарки чата.
class FolderBadge extends StatelessWidget {
  const FolderBadge({super.key, required this.folder});

  final Map<String, dynamic> folder;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(6), boxShadow: [BoxShadow(color: t.sideBg, spreadRadius: 2)]),
      child: Center(child: Ic(AppIcon(folderIcon(folder).body, stroke: 2.4, filled: true), size: 11, color: Color(folderColor(folder)))),
    );
  }
}

/// Меню папки по правой кнопке на полосе.
void showFolderMenu(BuildContext context, AccountSession account, Map<String, dynamic> folder, Offset at) {
  showPopupCard(context, at, [
    PopupItem(AppIcon.pencil, 'Переименовать', () => folderDialog(context, account, folder: folder, nameOnly: true)),
    PopupItem(folderIcon(folder), 'Значок и цвет', () => folderDialog(context, account, folder: folder), tint: Color(folderColor(folder))),
    null,
    PopupItem(AppIcon.trash, 'Удалить папку', () => deleteFolderDialog(context, account, folder), danger: true),
  ]);
}

Future<void> deleteFolderDialog(BuildContext context, AccountSession account, Map<String, dynamic> folder) async {
  if (!await confirmDialog(context, 'Удалить папку «${folder['name']}»? Чаты из неё не удаляются, они останутся в списке.')) return;
  final error = await account.deleteFolder((folder['id'] as num).toInt());
  if (error != null && context.mounted) showActionToast(context, error);
}

/// Окно новой или существующей папки. [withChat] — сразу положить в неё этот чат.
Future<void> folderDialog(BuildContext context, AccountSession account, {Map<String, dynamic>? folder, int? withChat, bool nameOnly = false}) async {
  if (folder == null && account.folders.length >= AccountSession.maxFolders) {
    showActionToast(context, 'Не больше ${AccountSession.maxFolders} папок');
    return;
  }
  await showWindow<void>(context, (_) => _FolderEditor(account: account, folder: folder, withChat: withChat, nameOnly: nameOnly, host: context));
}

class _FolderEditor extends StatefulWidget {
  const _FolderEditor({required this.account, required this.host, this.folder, this.withChat, this.nameOnly = false});

  final bool nameOnly;

  final AccountSession account;
  final Map<String, dynamic>? folder;
  final int? withChat;
  final BuildContext host;

  @override
  State<_FolderEditor> createState() => _FolderEditorState();
}

class _FolderEditorState extends State<_FolderEditor> {
  late final _name = TextEditingController(text: widget.folder?['name'] as String? ?? '');
  late var _color = widget.folder == null ? folderColors.first : folderColor(widget.folder!);
  late var _icon = folderIcons.containsKey(widget.folder?['icon']) ? widget.folder!['icon'] as String : 'folder';
  var _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() => _busy = true);
    final id = (widget.folder?['id'] as num?)?.toInt();
    final error = id == null
        ? await widget.account.createFolder(name, _color, _icon, withChat: widget.withChat)
        : await widget.account.updateFolder(id, {'name': name, 'color': '#${(_color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', 'icon': _icon});
    if (!mounted) return;
    Navigator.of(context).pop();
    if (error != null && widget.host.mounted) showActionToast(widget.host, error);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final color = Color(_color);
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8),
          child: Text(text.toUpperCase(), style: uiText(11, 700, t.muted, line: 14, spacing: .6), textScaler: TextScaler.noScaling),
        );
    final title = widget.folder == null ? 'Новая папка' : (widget.nameOnly ? 'Переименовать' : 'Папка');
    // Телефон: лист iOS — имя, цвет и значок группами, подтверждение галочкой в шапке
    if (isMobile) {
      Widget card(Widget child) => ClipRSuperellipse(borderRadius: BorderRadius.circular(26), child: ColoredBox(color: cardColor(t), child: child));
      return WindowCard(
        title: title,
        action: DoneButton(onTap: _name.text.trim().isNotEmpty && !_busy ? () => unawaited(_save()) : null),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          Center(
            child: Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(color: color.withValues(alpha: .18), shape: BoxShape.circle),
              child: Center(child: Ic(folderIcons[_icon]!, size: 44, color: color)),
            ),
          ),
          const SizedBox(height: 18),
          card(IosFieldRow(controller: _name, placeholder: 'Название папки', autofocus: widget.folder == null, maxLength: 30, onChanged: (_) => setState(() {}), onSubmitted: () => unawaited(_save()))),
          if (!widget.nameOnly) ...[
            const SizedBox(height: 18),
            card(Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(alignment: WrapAlignment.spaceBetween, runSpacing: 12, children: [
                for (final c in folderColors)
                  Press(
                    dim: true,
                    onTap: () {
                      tick();
                      setState(() => _color = c);
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c == _color ? t.text.withValues(alpha: .35) : Colors.transparent, width: 2.5)),
                      child: DecoratedBox(decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle)),
                    ),
                  ),
              ]),
            )),
            const SizedBox(height: 18),
            card(Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 8, children: [
                for (final MapEntry(:key, :value) in folderIcons.entries)
                  Press(
                    dim: true,
                    onTap: () {
                      tick();
                      setState(() => _icon = key);
                    },
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(color: key == _icon ? color.withValues(alpha: .2) : t.text.withValues(alpha: .05), shape: BoxShape.circle),
                      child: Center(child: Ic(value, size: 22, color: key == _icon ? color : t.text)),
                    ),
                  ),
              ]),
            )),
          ],
        ]),
      );
    }
    return WindowCard(
      title: widget.folder == null ? 'Новая папка' : (widget.nameOnly ? 'Переименовать папку' : 'Изменить папку'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 2, 22, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(16)),
              child: Center(child: Ic(folderIcons[_icon]!, size: 26, color: color)),
            ),
            const SizedBox(width: 12),
            Expanded(child: SettingsField(controller: _name, placeholder: 'Название папки', autofocus: true, maxLength: 30, onChanged: (_) => setState(() {}), onSubmitted: () => unawaited(_save()))),
          ]),
          if (!widget.nameOnly) ...[
          label('Цвет'),
          Row(children: [
            for (final c in folderColors)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Hover(
                  onTap: () => setState(() => _color = c),
                  builder: (context, hovered) => SizedBox(
                    width: 28,
                    height: 28,
                    child: Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(color: Color(c), borderRadius: BorderRadius.circular(12)))),
                      // Кольцо выбранного — с зазором в 2 точки
                      if (c == _color)
                        Positioned(
                          left: -4,
                          top: -4,
                          right: -4,
                          bottom: -4,
                          child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: t.text.withValues(alpha: .8), width: 2), borderRadius: BorderRadius.circular(16))),
                        ),
                    ]),
                  ),
                ),
              ),
          ]),
          label('Значок'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final MapEntry(:key, :value) in folderIcons.entries)
              Hover(
                onTap: () => setState(() => _icon = key),
                builder: (context, hovered) => Container(
                  width: 61,
                  height: 40,
                  decoration: BoxDecoration(
                    color: key == _icon ? color.withValues(alpha: .22) : (hovered ? t.sel : t.surf2),
                    borderRadius: BorderRadius.circular(12),
                    border: key == _icon ? Border.all(color: color, width: 1.5) : null,
                  ),
                  child: Center(child: Ic(value, size: 18, color: key == _icon ? color : t.text2)),
                ),
              ),
          ]),
          ],
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            SettingsButton('Отмена', onTap: () => Navigator.of(context).pop()),
            const SizedBox(width: 8),
            SettingsButton(widget.folder == null ? 'Создать' : 'Сохранить', kind: ButtonKind.solid, onTap: _name.text.trim().isNotEmpty && !_busy ? () => unawaited(_save()) : null),
          ]),
        ]),
      ),
    );
  }
}

/// Раздел «Папки и пространства».
class FoldersPane extends StatelessWidget {
  const FoldersPane({super.key, required this.account});

  final AccountSession account;

  static const _grip = AppIcon('<circle cx="9" cy="12" r="1"/><circle cx="9" cy="5" r="1"/><circle cx="9" cy="19" r="1"/><circle cx="15" cy="12" r="1"/><circle cx="15" cy="5" r="1"/><circle cx="15" cy="19" r="1"/>');
  static const _up = AppIcon('<path d="m18 15-6-6-6 6"/>'), _down = AppIcon('<path d="m6 9 6 6 6-6"/>'), _plus = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>');

  Future<void> _done(BuildContext context, Future<String?> action) async {
    final error = await action;
    if (error != null && context.mounted) showActionToast(context, error);
  }

  /// Телефон: список iOS — нажатие изменяет, смахивание удаляет, порядок тянется за значок справа.
  Widget _phone(BuildContext context, bool full) {
    final t = Tokens.of(context);
    final folders = account.folders;
    Widget line() => Container(height: .5, margin: const EdgeInsets.only(left: 58, right: 16), color: t.line);
    Widget row(int i, Map<String, dynamic> f) {
      final color = Color(folderColor(f));
      return Column(key: ValueKey('folder-${f['id']}'), mainAxisSize: MainAxisSize.min, children: [
        SwipeRow(
          background: t.sideBg,
          actions: () => (const <SwipeAction>[], [SwipeAction(AppIcon.trash, 'Удалить', t.danger, () => unawaited(deleteFolderDialog(context, account, f)))]),
          child: Press(
            onTap: () => unawaited(folderDialog(context, account, folder: f)),
            color: t.sideBg,
            child: SizedBox(
              height: 60,
              child: Row(children: [
                const SizedBox(width: 16),
                SizedBox(width: 28, child: Center(child: Ic(folderIcon(f), size: 24, color: color))),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Line('${f['name']}', uiText(17, 400, t.text, line: 22)),
                    Line(chatsLabel(account.folderChats(f).length), uiText(13, 400, t.muted, line: 17)),
                  ]),
                ),
                ReorderableDragStartListener(index: i, child: SizedBox(width: 48, height: 60, child: Center(child: Ic(_grip, size: 18, color: t.muted)))),
              ]),
            ),
          ),
        ),
        if (i < folders.length - 1) line(),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      SettingsCard(children: [
        SettingsRow(
          title: 'Показывать пространства',
          trailing: SettingsSwitch(
              label: 'Показывать пространства',
              value: account.preference('spacesRail') == true,
              onChanged: (v) {
                account.setPreference('spacesRail', v);
                account.selectSpace(null);
              }),
        ),
      ]),
      const SizedBox(height: 8),
      SettingsHint(account.spaces.isNotEmpty
          ? 'В шторке слева появятся «Общий вид» и ваши пространства: выбор оставит в списках людей из него и чаты с ними.'
          : 'Пространства объединяют людей. Сейчас вы ни в одном не состоите.'),
      const SizedBox(height: 18),
      const GroupTitle('Папки'),
      SettingsCard(children: [
        Column(mainAxisSize: MainAxisSize.min, children: [
          if (folders.isNotEmpty)
            ReorderableListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: folders.length,
              itemBuilder: (context, i) => row(i, folders[i]),
              proxyDecorator: (child, _, _) => Material(type: MaterialType.transparency, child: child),
              onReorderItem: (from, to) => unawaited(_done(context, account.moveFolder(from, to))),
            ),
          if (folders.isNotEmpty) line(),
          Opacity(opacity: full ? .4 : 1, child: IosRow('Новая папка', color: t.accentInk, onTap: full ? null : () => unawaited(folderDialog(context, account)))),
        ]),
      ]),
      const SizedBox(height: 8),
      const SettingsHint('Папки помогают разбирать чаты по темам. Чат добавляется в папку из его меню: долгое нажатие на чат → «В папку».'),
    ]);
  }

  Widget _act(BuildContext context, AppIcon icon, String tip, VoidCallback? onTap) {
    final t = Tokens.of(context);
    return Tooltip(
      message: tip,
      child: Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: hovered && onTap != null ? t.sel : null, borderRadius: BorderRadius.circular(12)),
          child: Opacity(opacity: onTap == null ? .35 : 1, child: Center(child: Ic(icon, size: 16, color: t.text2))),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int i, Map<String, dynamic> f) {
    final t = Tokens.of(context);
    final color = Color(folderColor(f));
    return Container(
      key: ValueKey('folder-${f['id']}'),
      height: 56,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.only(left: 8, right: 10),
      decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        ReorderableDragStartListener(
          index: i,
          child: MouseRegion(cursor: SystemMouseCursors.grab, child: SizedBox(width: 20, height: 32, child: Center(child: Ic(_grip, size: 16, color: t.muted)))),
        ),
        const SizedBox(width: 12),
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
          child: Center(child: Ic(folderIcon(f), size: 20, color: color)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Line('${f['name']}', uiText(13.5, 600, t.text, line: 18)),
            Line(chatsLabel(account.folderChats(f).length), uiText(12, 400, t.muted, line: 16)),
          ]),
        ),
        _act(context, _up, 'Выше', i == 0 ? null : () => unawaited(_done(context, account.moveFolder(i, i - 1)))),
        const SizedBox(width: 2),
        _act(context, _down, 'Ниже', i == account.folders.length - 1 ? null : () => unawaited(_done(context, account.moveFolder(i, i + 1)))),
        const SizedBox(width: 2),
        _act(context, AppIcon.pencil, 'Изменить', () => unawaited(folderDialog(context, account, folder: f))),
        const SizedBox(width: 2),
        _act(context, AppIcon.trash, 'Удалить', () => unawaited(deleteFolderDialog(context, account, f))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final folders = account.folders;
    final full = folders.length >= AccountSession.maxFolders;
    if (isMobile) return _phone(context, full);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const GroupTitle('Пространства'),
      SettingsCard(children: [
        SettingsRow(
          title: 'Отображать пространства',
          about: account.spaces.isNotEmpty
              ? 'Бар покажет «Общий вид» и все ваши пространства: выбор оставит в списках людей из него и чаты с ними'
              : 'Пространства объединяют людей. Сейчас вы ни в одном не состоите',
          trailing: SettingsSwitch(
              label: 'Отображать пространства',
              value: account.preference('spacesRail') == true,
              onChanged: (v) {
                account.setPreference('spacesRail', v);
                account.selectSpace(null);
              }),
        ),
      ]),
      const SizedBox(height: 18),
      const GroupTitle('Папки'),
      Text('Папки помогают разбирать чаты по темам. Чат добавляется в папку из его меню: правый клик по чату → «В папку».',
          style: uiText(13, 400, t.text2, line: 19.5), textScaler: TextScaler.noScaling),
      const SizedBox(height: 12),
      if (folders.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('Папок пока нет', textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
      else
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: folders.length,
          itemBuilder: (context, i) => _row(context, i, folders[i]),
          proxyDecorator: (child, _, _) => Material(type: MaterialType.transparency, child: child),
          onReorderItem: (from, to) => unawaited(_done(context, account.moveFolder(from, to))),
        ),
      const SizedBox(height: 12),
      SettingsButton('Новая папка', kind: ButtonKind.soft, icon: _plus, wide: true, onTap: full ? null : () => unawaited(folderDialog(context, account))),
    ]);
  }
}

/// Выделение в полосе: плитка и полоска у левого края едут вместе.
class _RailPill extends Decoration {
  const _RailPill(this.tokens, {this.plate = true});

  final Tokens tokens;
  /// У учётной записи плитки нет — только полоска.
  final bool plate;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _RailPainter(this);
}

class _RailPainter extends BoxPainter {
  _RailPainter(this.pill);

  final _RailPill pill;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    if (pill.plate) {
      final shape = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(shape.shift(const Offset(0, 1)), Paint()
        ..color = const Color(0x1F3C2814)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5));
      canvas.drawRRect(shape, Paint()..color = pill.tokens.sideBg);
    }
    canvas.drawRRect(
        RRect.fromRectAndCorners(Rect.fromLTWH(rect.left - 12, rect.top + 14, 2, 20), topRight: const Radius.circular(2), bottomRight: const Radius.circular(2)),
        Paint()..color = pill.tokens.accent);
  }
}

/// Телефон: вместо полосы слева — шторка с названиями. То же, что на полосе: пространства, папки, учётные записи.
class MobileDrawer extends StatelessWidget {
  const MobileDrawer({super.key, required this.account, required this.onClose, required this.onProfile, this.accounts});

  final AccountSession account;
  final Accounts? accounts;
  final VoidCallback onClose, onProfile;

  /// Значок выбранной папки или пространства — на кнопке в шапке списка.
  static Widget current(BuildContext context, AccountSession account) {
    final t = Tokens.of(context);
    final folder = account.folderById(account.folder);
    if (folder != null) return Ic(folderIcon(folder), size: 20, color: Color(folderColor(folder)));
    if (account.spacesShown) {
      for (final (i, s) in account.spaces.indexed) {
        if ((s['id'] as num).toInt() == account.space) {
          return Text(_spaceInitials('${s['name']}'), style: uiText(13, 700, Color(spaceColors[i % spaceColors.length]), line: 16), textScaler: TextScaler.noScaling);
        }
      }
    }
    return Ic(_allSpacesIcon, size: 20, color: t.accent);
  }

  /// То же самое для системной кнопки: значок папки или буквы пространства и цвет.
  static ({String? symbol, String? title, Color color}) face(BuildContext context, AccountSession account) {
    final folder = account.folderById(account.folder);
    if (folder != null) return (symbol: symbolOf(folderIcon(folder)) ?? 'folder', title: null, color: Color(folderColor(folder)));
    if (account.spacesShown) {
      for (final (i, s) in account.spaces.indexed) {
        if ((s['id'] as num).toInt() == account.space) {
          return (symbol: null, title: _spaceInitials('${s['name']}'), color: Color(spaceColors[i % spaceColors.length]));
        }
      }
    }
    return (symbol: 'square.grid.2x2', title: null, color: Tokens.of(context).accent);
  }

  // Боковая панель по образцу iOS: строки в одну линию, значок цветом, счётчик серым, выбранное — капсулой
  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final folder = account.folder, space = account.space;
    final user = account.session?.user ?? const {};

    Widget row({required Widget icon, required String title, bool active = false, int count = 0, required VoidCallback onTap, ValueChanged<Offset>? onHold}) {
      final line = Press(
        radius: BorderRadius.circular(23),
        color: const Color(0x00000000),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: ShapeDecoration(color: t.text.withValues(alpha: active ? (t.dark ? .12 : .07) : 0), shape: const StadiumBorder()),
          child: Row(children: [
            SizedBox(width: 32, child: Center(child: icon)),
            const SizedBox(width: 10),
            Expanded(child: Line(title, uiText(17, active ? 600 : 400, t.text, line: 22))),
            if (count > 0) Text(count > 999 ? '999+' : '$count', style: tabular(uiText(17, 400, t.muted, line: 22)), textScaler: TextScaler.noScaling),
          ]),
        ),
      );
      if (onHold == null) return line;
      return GestureDetector(
        onLongPressStart: (d) {
          bump();
          onHold(d.globalPosition);
        },
        child: line,
      );
    }

    Widget person(Widget avatar, String title, String sub, VoidCallback onTap, {int count = 0}) => Press(
          radius: BorderRadius.circular(28),
          color: const Color(0x00000000),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Line(title, uiText(17, 600, t.text, line: 22)),
                  Line(sub, uiText(13, 400, t.muted, line: 17)),
                ]),
              ),
              if (count > 0) Text('$count', style: tabular(uiText(17, 400, t.muted, line: 22)), textScaler: TextScaler.noScaling),
              const SizedBox(width: 6),
              Ic(AppIcon.next, size: 14, color: t.muted),
            ]),
          ),
        );

    Widget section(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(14, 22, 14, 8),
          child: Text(text, style: uiText(20, 700, t.text, line: 25), textScaler: TextScaler.noScaling),
        );

    // Сначала отмечается нажатая строка и переключается список под панелью, потом панель плавно уезжает
    void pick(VoidCallback choose) {
      tick();
      choose();
      Future<void>.delayed(const Duration(milliseconds: 160), onClose);
    }

    Widget symbol(String? name, AppIcon icon, Color color) => SfSymbol(name, icon, color: color, size: 22);

    final listed = accounts?.listed ?? const <AccountEntry>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
      children: [
        person(
          Avatar(
              size: 44,
              fontSize: 16,
              letters: initials('${user['display_name'] ?? ''}'),
              color: avatarColorName(account.userId, user['tag'] as String?),
              url: account.avatarUrl('users', account.userId)),
          '${user['display_name'] ?? ''}',
          account.session?.server ?? '',
          () {
            onClose();
            onProfile();
          },
        ),
        if (listed.length > 1) ...[
          section('Учётные записи'),
          for (final entry in listed)
            if (!identical(entry, accounts!.current))
              person(
                Avatar(size: 36, fontSize: 13, letters: initials('${entry.meta?['name'] ?? '?'}'), color: avatarColorName((entry.meta?['userId'] as num?)?.toInt() ?? 0, null)),
                '${entry.meta?['name'] ?? 'Вход не выполнен'}',
                '${entry.meta?['server'] ?? ''}',
                () => pick(() => accounts!.select(entry.id)),
                count: entry.session.unreadTotal,
              ),
        ],
        if (account.spacesShown) ...[
          section('Пространства'),
          row(
              icon: symbol('square.grid.2x2', _allSpacesIcon, t.accent),
              title: 'Общий вид',
              active: space == null,
              count: account.unreadIn((_) => true),
              onTap: () => pick(() => account.selectSpace(null))),
          for (final (i, s) in account.spaces.indexed)
            row(
                icon: Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(color: Color(spaceColors[i % spaceColors.length]), shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(9))),
                  child: Text(_spaceInitials('${s['name']}'), style: uiText(11, 700, Colors.white, line: 14), textScaler: TextScaler.noScaling),
                ),
                title: '${s['name']}',
                active: space == (s['id'] as num).toInt(),
                count: account.unreadIn((c) => account.chatInSpace(c, (s['id'] as num).toInt())),
                onTap: () => pick(() => account.selectSpace((s['id'] as num).toInt()))),
        ],
        if (account.folders.isNotEmpty) ...[
          section('Папки'),
          row(
              icon: symbol('bubble.left.and.bubble.right', folderIcons['chat']!, t.accent),
              title: 'Все чаты',
              active: folder == null,
              count: account.unreadIn((c) => account.folders.any((f) => account.folderChats(f).contains(c.id))),
              onTap: () => pick(() => account.selectFolder(null))),
          for (final f in account.folders)
            row(
                icon: symbol(symbolOf(folderIcon(f)), folderIcon(f), Color(folderColor(f))),
                title: '${f['name']}',
                active: folder == (f['id'] as num).toInt(),
                count: account.unreadIn((c) => account.folderChats(f).contains(c.id)),
                onTap: () => pick(() => account.selectFolder((f['id'] as num).toInt())),
                onHold: (at) => showFolderMenu(context, account, f, at)),
        ],
      ],
    );
  }
}
