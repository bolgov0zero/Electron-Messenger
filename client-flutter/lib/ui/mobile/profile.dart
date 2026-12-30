// Страница профиля на телефоне — как карточка контакта iOS: крупный снимок и имя по середине, под ними ряд
// действий, дальше сгруппированные списки на сером фоне.
import 'package:material_ui/material_ui.dart';

import '../design/icons.dart';
import '../design/tokens.dart';
import 'ios.dart';
import 'large_title.dart';
import 'native.dart';

/// Прокручиваемая страница листа: сверху кнопка закрытия, под неё уходит содержимое.
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.children, this.trailing});

  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return FloatingHeader(
      color: t.surf2,
      header: NavigationToolbar(
        leading: Center(widthFactor: 1, child: NavButton(AppIcon.close, size: 20, onTap: () => Navigator.of(context).maybePop())),
        trailing: trailing == null ? null : Center(widthFactor: 1, child: trailing),
      ),
      child: Builder(
        builder: (context) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top, 16, 28),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    );
  }
}

/// Снимок, имя и строка под ним.
class ProfileHead extends StatelessWidget {
  const ProfileHead({super.key, required this.avatar, required this.name, required this.about, this.online = false, this.extra});

  final Widget avatar;
  final Widget name;
  final String about;
  final bool online;

  /// Метка под строкой («тег» человека, «Изменить фото»).
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Column(children: [
      Center(child: avatar),
      const SizedBox(height: 12),
      name,
      const SizedBox(height: 2),
      Text(about, textAlign: TextAlign.center, style: uiText(15, 400, online ? t.accentInk : t.muted, line: 20), textScaler: TextScaler.noScaling),
      if (extra != null) Padding(padding: const EdgeInsets.only(top: 6), child: extra),
    ]);
  }
}

typedef ProfileAction = ({String symbol, AppIcon icon, String label, VoidCallback onTap});

/// Ряд действий под именем: равные плитки со значком и подписью.
class ProfileActions extends StatelessWidget {
  const ProfileActions(this.actions, {super.key});

  final List<ProfileAction> actions;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(children: [
        for (final (i, a) in actions.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              button: true,
              label: a.label,
              child: Press(
                dim: true,
                onTap: a.onTap,
                child: Container(
                  height: 66,
                  decoration: ShapeDecoration(color: t.sideBg, shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(20))),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    SfSymbol(a.symbol, a.icon, color: t.accentInk, size: 22),
                    const SizedBox(height: 4),
                    Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(11, 500, t.accentInk, line: 14), textScaler: TextScaler.noScaling),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Сведение: мелкая подпись и значение; нажатие копирует.
class ProfileValue extends StatelessWidget {
  const ProfileValue(this.label, this.value, {super.key, this.onTap});

  final String label, value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Press(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: uiText(13, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
          Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: uiText(17, 400, onTap == null ? t.text : t.accentInk, line: 22), textScaler: TextScaler.noScaling),
        ]),
      ),
    );
  }
}
