// Вкладки «Контакты» и «Настройки» на телефоне и страница раздела настроек.
import '../settings/appearance_pane.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/accounts.dart';
import '../../core/format.dart';
import '../contacts.dart';
import '../design/avatar.dart';
import '../design/emoji.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../folders.dart';
import '../nav.dart';
import '../people_dialogs.dart';
import '../settings/kit.dart';
import '../settings/panes.dart';
import 'chat_list.dart';
import 'glass.dart';
import 'ios.dart';
import 'large_title.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key, required this.account, required this.nav, required this.onDrawer});

  final AccountSession account;
  final Nav nav;
  final VoidCallback onDrawer;

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _search = TextEditingController();

  AccountSession get account => widget.account;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([account, account.activity]),
        builder: (context, _) {
          final t = Tokens.of(context);
          final query = _search.text.trim().toLowerCase();
          final space = account.space;
          final groups = byPresence(account, [for (final u in account.pickable) if (personMatches(u, query) && (space == null || account.personInSpace(u, space))) u]);
          final items = <Widget Function()>[
            for (final (label, people) in groups) ...[
              () => listHeader(context, label),
              for (final (i, u) in people.indexed) () => _person(t, u, last: i == people.length - 1),
            ],
          ];
          return LargeTitlePage(
            title: 'Контакты',
            leading: NavButton(AppIcon.folder,
                  onTap: widget.onDrawer,
                  symbol: MobileDrawer.face(context, account).symbol,
                  title: MobileDrawer.face(context, account).title,
                  color: MobileDrawer.face(context, account).color,
                  child: MobileDrawer.current(context, account)),
            trailing: NavButton(AppIcon.userPlus, onTap: () => unawaited(addContactDialog(context, account))),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: iosSearch(context, _search, onChanged: (_) => setState(() {}), onClear: () => setState(_search.clear)),
                ),
              ),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(query.isEmpty ? 'Контактов пока нет' : 'Никого не нашлось', style: uiText(20, 600, t.text, line: 25), textScaler: TextScaler.noScaling),
                        const SizedBox(height: 6),
                        Text(query.isEmpty ? 'Человека из другого пространства можно добавить по логину.' : 'Проверьте написание имени или логина.',
                            textAlign: TextAlign.center, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling),
                      ]),
                    ),
                  ),
                )
              else
                SliverList.builder(itemCount: items.length, itemBuilder: (context, i) => items[i]()),
              SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 12)),
            ],
          );
        },
      );

  Widget _person(Tokens t, Map<String, dynamic> u, {required bool last}) {
    final id = (u['id'] as num).toInt();
    return GestureDetector(
      key: ValueKey('person-$id'),
      onLongPress: () {
        bump();
        showContactMenu(context, account, u, Offset.zero, widget.nav);
      },
      child: ListRow(
        height: 62,
        avatar: GestureDetector(onTap: () => unawaited(profileDialog(context, account, id, widget.nav)), child: PersonAvatar(account: account, person: u, size: 44, fontSize: 16, markSize: 11)),
        title: '${u['display_name'] ?? ''}',
        last: last,
        onTap: () => unawaited(chatKindDialog(context, account, id, widget.nav)),
        subtitle: Line(statusText(account, id), uiText(14, 400, t.muted, line: 18)),
      ),
    );
  }
}

/// Значки разделов — цветные квадраты, как в «Настройках» iOS.
const _tiles = {
  SettingsSection.general: (AppIcon.csGear, Color(0xFF8E8E93)),
  SettingsSection.appearance: (AppIcon.csPalette, Color(0xFF5E5CE6)),
  SettingsSection.blocks: (AppIcon.ban, Color(0xFFFF453A)),
  SettingsSection.modules: (AppIcon.puzzle, Color(0xFFBF5AF2)),
  SettingsSection.calls: (AppIcon.phone, Color(0xFF30B94D)),
  SettingsSection.folders: (AppIcon.folder, Color(0xFF0A84FF)),
  SettingsSection.data: (AppIcon.csData, Color(0xFF32ADE6)),
  SettingsSection.update: (AppIcon.csUpdate, Color(0xFFFF9F0A)),
};

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.account, required this.nav});

  final AccountSession account;
  final Nav nav;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final t = Tokens.of(context);
          final user = account.session?.user ?? const {};
          Widget row(SettingsSection s) {
            final (icon, color) = _tiles[s]!;
            return Press(
              onTap: () => nav.settings(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(children: [
                  Container(width: 30, height: 30, decoration: ShapeDecoration(color: color, shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(9))), child: Center(child: Ic(icon, size: 18, color: Colors.white))),
                  const SizedBox(width: 14),
                  Expanded(child: Text(s.label, style: uiText(17, 400, t.text, line: 22), textScaler: TextScaler.noScaling)),
                  Ic(AppIcon.next, size: 14, color: t.muted),
                ]),
              ),
            );
          }

          Widget group(List<Widget> rows) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 22),
                child: IosGrouped(child: SettingsCard(children: rows)),
              );

          return ColoredBox(
            color: t.surf2,
            child: LargeTitlePage(
              title: 'Настройки',
              color: t.surf2,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      group([
                        Press(
                          onTap: () => nav.settings(SettingsSection.profile),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: Row(children: [
                              Avatar(
                                  size: 60,
                                  fontSize: 22,
                                  letters: initials('${user['display_name'] ?? ''}'),
                                  color: avatarColorName(account.userId, user['tag'] as String?),
                                  url: account.avatarUrl('users', account.userId)),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Line('${user['display_name'] ?? ''}', uiText(20, 400, t.text, line: 25)),
                                  Line('@${account.session?.username ?? ''}', uiText(13, 400, t.muted, line: 18)),
                                ]),
                              ),
                              Ic(AppIcon.next, size: 14, color: t.muted),
                            ]),
                          ),
                        ),
                      ]),
                      group([row(SettingsSection.general), row(SettingsSection.appearance), if (account.calls.enabled) row(SettingsSection.calls)]),
                      group([row(SettingsSection.folders), row(SettingsSection.blocks), row(SettingsSection.modules)]),
                      group([row(SettingsSection.data), row(SettingsSection.update)]),
                    ]),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 12)),
              ],
            ),
          );
        },
      );
}

/// Страница раздела: шапка со стрелкой назад и сами настройки сгруппированным списком.
class SettingsDetail extends StatelessWidget {
  const SettingsDetail({super.key, required this.account, required this.section, this.accounts});

  final AccountSession account;
  final Accounts? accounts;
  final SettingsSection section;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Material(
      color: t.surf2,
      child: FloatingHeader(
        color: t.surf2,
        header: NavigationToolbar(
              // Center: иначе шапка растянула бы круг по своей высоте
              leading: Center(widthFactor: 1, child: NavButton(AppIcon.back, size: 24, onTap: () => unawaited(Navigator.of(context).maybePop()))),
              middle: Text(section.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling),
              trailing: section == SettingsSection.appearance
                  ? Center(
                      widthFactor: 1,
                      child: GlassButton(
                        onTap: resetAppearance,
                        child: SizedBox(
                            height: 44,
                            child: Center(
                                widthFactor: 1,
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 16),
                                    child: Text('Сбросить', style: uiText(17, 400, t.text, line: 22), textScaler: TextScaler.noScaling)))),
                      ),
                    )
                  : null,
            ),
        child: IosGrouped(child: SettingsPane(account: account, section: section, addAccount: accounts?.single == true ? null : accounts?.add, bare: true)),
      ),
    );
  }
}
