// Вкладка «Контакты» (renderContactsList): люди по группам «Онлайн», «Отошёл», «Не в сети», внутри по имени.
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/flag.dart';
import '../core/format.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

// Порядок букв как у localeCompare('ru'): кириллица раньше латиницы, «ё» рядом с «е»
String _collate(String s) {
  final out = StringBuffer();
  for (final c in s.toLowerCase().runes) {
    out.writeCharCode(c == 0x451
        ? 0x1000 + 0x435 * 2 + 1
        : c >= 0x400 && c < 0x500
            ? 0x1000 + c * 2
            : c >= 0x61 && c <= 0x7a
                ? 0x2000 + c
                : c);
  }
  return out.toString();
}

/// Сравнение имён с числами по значению и без учёта регистра.
int naturalCompare(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final x = parts.allMatches(a).map((m) => m[0]!).toList(), y = parts.allMatches(b).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final n = int.tryParse(x[i]), m = int.tryParse(y[i]);
    final order = n != null && m != null ? n.compareTo(m) : _collate(x[i]).compareTo(_collate(y[i]));
    if (order != 0) return order;
  }
  return x.length - y.length;
}

/// Аватарка человека с точкой присутствия.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar(
      {super.key, required this.account, required this.person, this.size = 36, this.fontSize = 13, this.dot = true, this.halo, this.markSize = 9, this.markRing = 2});

  final AccountSession account;
  final Map<String, dynamic> person;
  final double size, fontSize;
  final bool dot;
  /// Ободок отметки «в сети»: цвет фона под аватаром.
  final Color? halo;
  final double markSize, markRing;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final id = (person['id'] as num?)?.toInt() ?? 0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Avatar(
          size: size,
          fontSize: fontSize,
          letters: initials('${person['display_name'] ?? person['username'] ?? ''}'),
          color: avatarColorName(id, person['tag'] as String?),
          url: account.avatarUrl('users', id),
        ),
        if (dot)
          ListenableBuilder(listenable: account.activity, builder: (context, _) {
            final status = account.presence[id];
            return status == null || status == 'offline'
                ? const SizedBox.shrink()
                : PresenceMark(status: status, mobile: account.presenceMobile.contains(id), halo: halo ?? t.sideBg, size: markSize, ring: markRing);
          }),
      ]),
    );
  }
}

/// Значок пространства или другого сервера под именем (wsTag).
Widget? workspaceChip(Tokens t, AccountSession account, Map<String, dynamic> person) {
  final mine = (account.session?.user['workspaces'] as List?)?.length ?? 1;
  String? label;
  if (flag(person['federated'])) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(99)),
      child: Ic(AppIcon.globe, size: 12, color: t.accent),
    );
  }
  if (person['rel'] == 'ws') {
    final shared = (person['shared_workspaces'] as List?)?.cast<String>() ?? const [];
    if (mine > 1 && shared.isNotEmpty) {
      final full = shared.join(' · ');
      label = full.length <= 22 ? full : '${shared.first} +${shared.length - 1}';
    }
  } else if ((person['rel'] == 'other' || person['rel'] == 'chat') && person['workspace_name'] != null) {
    label = '${person['workspace_name']}';
  }
  if (label == null) return null;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(99)),
    child: Text(label, style: uiText(11, 600, t.accent, line: 13), textScaler: TextScaler.noScaling),
  );
}

/// Строка человека: аватар, имя с тегом, значок под именем.
class PersonRow extends StatelessWidget {
  const PersonRow({super.key, required this.account, required this.person, required this.onTap, this.onAvatar, this.onMenu, this.trailing, this.selected = false, this.dot = true});

  final AccountSession account;
  final Map<String, dynamic> person;
  final VoidCallback onTap;
  final VoidCallback? onAvatar;
  final ValueChanged<Offset>? onMenu;
  final Widget? trailing;
  final bool selected, dot;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final tag = person['tag'] as String?;
    final chip = workspaceChip(t, account, person);
    final avatar = PersonAvatar(account: account, person: person, dot: dot);
    // Телефон: строка списка iOS; выбранное отмечает только кружок
    if (isMobile) {
      return GestureDetector(
        onLongPressStart: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        child: Press(
          onTap: onTap,
          radius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                onAvatar == null ? avatar : GestureDetector(onTap: onAvatar, child: avatar),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Line('${person['display_name'] ?? person['username'] ?? ''}', uiText(17, 400, t.text, line: 22)),
                    if (tag != null && tag.isNotEmpty) Line(tag, uiText(13, 400, nameColor(avatarColorName(0, tag), t), line: 17)),
                    if (chip != null) Padding(padding: const EdgeInsets.only(top: 2), child: chip),
                  ]),
                ),
                if (trailing != null) ...[const SizedBox(width: 10), trailing!],
              ]),
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
      onLongPressStart: !isMobile || onMenu == null ? null : (d) => onMenu!(d.globalPosition),
      child: Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(color: selected ? t.accentSoft : (hovered ? t.hover : null), borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            onAvatar == null ? avatar : Hover(onTap: onAvatar, builder: (context, _) => avatar),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Flexible(child: Line('${person['display_name'] ?? person['username'] ?? ''}', uiText(13.5, 500, t.text, line: 18))),
                  if (tag != null && tag.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                      decoration: BoxDecoration(color: nameColor(avatarColorName(0, tag), t).withValues(alpha: .14), borderRadius: BorderRadius.circular(8)),
                      child: Text(tag, style: uiText(11, 600, nameColor(avatarColorName(0, tag), t), line: 15), textScaler: TextScaler.noScaling),
                    ),
                  ],
                ]),
                if (chip != null) Padding(padding: const EdgeInsets.only(top: 2), child: chip),
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ]),
        ),
      ),
    );
  }
}

/// Люди по присутствию, внутри по имени.
List<(String, List<Map<String, dynamic>>)> byPresence(AccountSession account, List<Map<String, dynamic>> people) {
  int rank(Map<String, dynamic> u) => switch (account.presence[(u['id'] as num).toInt()]) { 'online' => 0, 'away' => 1, _ => 2 };
  final sorted = [...people]..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : naturalCompare('${a['display_name']}', '${b['display_name']}'));
  return [
    for (final (r, label) in const [(0, 'Онлайн'), (1, 'Отошёл'), (2, 'Не в сети')])
      if (sorted.any((u) => rank(u) == r)) (label, [for (final u in sorted) if (rank(u) == r) u]),
  ];
}

/// Подходит ли человек под запрос (имя или логин).
bool personMatches(Map<String, dynamic> u, String query) =>
    query.isEmpty || '${u['display_name'] ?? ''}'.toLowerCase().contains(query) || '${u['username'] ?? ''}'.toLowerCase().contains(query);
