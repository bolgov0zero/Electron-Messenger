// Залитые значки настольного клиента: только нижняя панель вкладок и значки папок ([AppIcon.filled]) — набором
// CupertinoIcons, чего в нём нет — своим залитым рисунком. Всё остальное в клиенте — контуры ([AppIcon]).
// Число рядом со знаком — кегль в долях стороны значка: занимает столько же места, сколько прежний контур.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons, IconData;

import 'folder_icons.dart';
import 'icons.dart';

/// Значок набора: знак и кегль.
typedef Glyph = (IconData, double);

// По названиям значков папок. Вкладки «Чаты», «Контакты» и «Настройки» рисуются теми же, что «chat», «users» и «cog»
const _byFolder = <String, Glyph>{
  'folder': (CupertinoIcons.folder_fill, 0.96),
  'briefcase': (CupertinoIcons.briefcase_fill, 0.99),
  'star': (CupertinoIcons.star_fill, 0.97),
  'heart': (CupertinoIcons.heart_fill, 1.08),
  'home': (CupertinoIcons.house_fill, 0.89),
  'code': (CupertinoIcons.chevron_left_slash_chevron_right, 0.86),
  'users': (CupertinoIcons.person_2_fill, 0.98),
  'bell': (CupertinoIcons.bell_fill, 1.03),
  'bookmark': (CupertinoIcons.bookmark_fill, 0.92),
  'flag': (CupertinoIcons.flag_fill, 1.07),
  'bolt': (CupertinoIcons.bolt_fill, 1.05),
  'chat': (CupertinoIcons.chat_bubble_fill, 0.95),
  'cart': (CupertinoIcons.cart_fill, 0.98),
  'book': (CupertinoIcons.book_fill, 1.07),
  'camera': (CupertinoIcons.camera_fill, 0.92),
  'music': (CupertinoIcons.music_note, 1.08),
  'globe': (CupertinoIcons.globe, 1.09),
  'shield': (CupertinoIcons.shield_fill, 1.08),
  'gift': (CupertinoIcons.gift_fill, 0.94),
  'rocket': (CupertinoIcons.rocket_fill, 1.06),
  'cog': (CupertinoIcons.gear_alt_fill, 1.06),
  'mail': (CupertinoIcons.envelope_fill, 0.99),
  'pin': (CupertinoIcons.pin_fill, 0.97),
  'tag': (CupertinoIcons.tag_fill, 0.97),
  'cloud': (CupertinoIcons.cloud_fill, 0.97),
  'wrench': (CupertinoIcons.wrench_fill, 0.91),
  'pen': (CupertinoIcons.pencil, 1.35),
};

// Чашки, кубка и календаря в наборе нет
const _drawn = <String, String>{
  'coffee':
      '<path d="M10 2v2"/><path d="M14 2v2"/><path d="M6 2v2"/><path fill="#000" d="M4 8h12a1 1 0 0 1 1 1v8a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4V9a1 1 0 0 1 1-1z"/><path d="M17 8h1a4 4 0 1 1 0 8h-1"/>',
  'trophy':
      '<path d="M6 9H4.5a2.5 2.5 0 0 1 0-5H6"/><path d="M18 9h1.5a2.5 2.5 0 0 0 0-5H18"/><path d="M4 22h16"/><path d="M10 14.66V17c0 .55-.47.98-.97 1.21C7.85 18.75 7 20.24 7 22"/><path d="M14 14.66V17c0 .55.47.98.97 1.21C16.15 18.75 17 20.24 17 22"/><path fill="#000" d="M18 2H6v7a6 6 0 0 0 12 0V2Z"/>',
  'calendar':
      '<path d="M8 2v4"/><path d="M16 2v4"/><path fill="#000" d="M5 4h14a2 2 0 0 1 2 2v2H3V6a2 2 0 0 1 2-2z"/><path fill="#000" d="M3 12h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
};

final Map<String, Glyph> _glyphs = {
  for (final e in folderIcons.entries)
    if (_byFolder[e.key] != null) e.value.body: _byFolder[e.key]!,
  AppIcon.bubble.body: _byFolder['chat']!,
  AppIcon.people.body: _byFolder['users']!,
  AppIcon.settings.body: _byFolder['cog']!,
};
final Map<String, String> _art = {for (final e in _drawn.entries) folderIcons[e.key]!.body: e.value};

/// Знак набора для залитого значка; null — значок не залитый или в наборе такого нет.
Glyph? glyphOf(AppIcon icon) => icon.filled ? _glyphs[icon.body] : null;

/// Что рисовать, когда знака нет: свой залитый рисунок или сам [icon].
AppIcon filledArt(AppIcon icon) {
  final art = icon.filled ? _art[icon.body] : null;
  return art == null ? icon : AppIcon(art, stroke: icon.stroke, box: icon.box);
}
