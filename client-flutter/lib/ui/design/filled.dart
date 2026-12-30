// Залитые значки настольного клиента: CupertinoIcons вместо контуров Lucide. Значок называется так же, как системный
// на iPhone ([symbolOf]); число — кегль в долях стороны значка: занимает столько же места, сколько прежний контур.
// Чего в наборе нет, нарисовано здесь залитым. Галочки доставки и прочтения остаются своими.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons, IconData;

import '../mobile/symbols.dart';
import 'folder_icons.dart';
import 'icons.dart';

/// Значок набора: знак и кегль.
typedef Glyph = (IconData, double);

const _bySymbol = <String, Glyph>{
  'bubble.left': (CupertinoIcons.chat_bubble_fill, 0.95),
  'person.2': (CupertinoIcons.person_2_fill, 0.98),
  'person': (CupertinoIcons.person_fill, 1.03),
  'person.badge.plus': (CupertinoIcons.person_badge_plus_fill, 0.97),
  'person.badge.minus': (CupertinoIcons.person_badge_minus_fill, 0.97),
  'gearshape': (CupertinoIcons.gear_alt_fill, 1.06),
  'square.grid.2x2': (CupertinoIcons.square_grid_2x2_fill, 1.06),
  'house': (CupertinoIcons.house_fill, 0.89),
  'magnifyingglass': (CupertinoIcons.search, 1.03),
  'minus.magnifyingglass': (CupertinoIcons.zoom_out, 1.03),
  'plus.magnifyingglass': (CupertinoIcons.zoom_in, 1.03),
  'plus': (CupertinoIcons.plus, 0.91),
  'xmark': (CupertinoIcons.xmark, 0.82),
  'xmark.circle': (CupertinoIcons.xmark_circle_fill, 1.06),
  'checkmark': (CupertinoIcons.checkmark, 0.93),
  'chevron.down': (CupertinoIcons.chevron_down, 0.74),
  'chevron.up': (CupertinoIcons.chevron_up, 0.74),
  'chevron.backward': (CupertinoIcons.chevron_back, 0.84),
  'chevron.right': (CupertinoIcons.chevron_right, 0.74),
  'phone': (CupertinoIcons.phone_fill, 1.16),
  'video': (CupertinoIcons.videocam_fill, 1.27),
  'mic': (CupertinoIcons.mic_fill, 1.06),
  'camera': (CupertinoIcons.camera_fill, 0.92),
  'photo': (CupertinoIcons.photo_fill, 0.88),
  'pin': (CupertinoIcons.pin_fill, 0.97),
  'paperclip': (CupertinoIcons.paperclip, 1.03),
  'face.smiling': (CupertinoIcons.smiley_fill, 1.06),
  'paperplane': (CupertinoIcons.paperplane_fill, 1.03),
  'doc': (CupertinoIcons.doc_fill, 1.01),
  'doc.on.doc': (CupertinoIcons.doc_on_doc_fill, 0.95),
  'arrow.down.to.line': (CupertinoIcons.arrow_down_to_line, 1.14),
  'arrow.up.right.square': (CupertinoIcons.arrow_up_right_square_fill, 1.06),
  'arrow.counterclockwise': (CupertinoIcons.arrow_counterclockwise, 0.95),
  'arrow.triangle.2.circlepath': (CupertinoIcons.arrow_2_circlepath, 0.87),
  'rectangle.portrait.and.arrow.right': (CupertinoIcons.square_arrow_right_fill, 0.95),
  'play.fill': (CupertinoIcons.play_fill, 1.11),
  'pause.fill': (CupertinoIcons.pause_fill, 1.06),
  'folder': (CupertinoIcons.folder_fill, 0.96),
  'bell': (CupertinoIcons.bell_fill, 1.03),
  'megaphone': (CupertinoIcons.bell_fill, 1.03),
  'bell.slash': (CupertinoIcons.bell_slash_fill, 1.04),
  'nosign': (CupertinoIcons.nosign, 1.06),
  'trash': (CupertinoIcons.trash_fill, 1.02),
  'arrowshape.turn.up.left': (CupertinoIcons.arrowshape_turn_up_left_fill, 0.77),
  'arrowshape.turn.up.right': (CupertinoIcons.arrowshape_turn_up_right_fill, 0.77),
  'square.and.pencil': (CupertinoIcons.square_pencil_fill, 1.02),
  'pencil': (CupertinoIcons.pencil, 1.35),
  'chevron.left.forwardslash.chevron.right': (CupertinoIcons.chevron_left_slash_chevron_right, 0.86),
  'number': (CupertinoIcons.number, 0.99),
  'lock': (CupertinoIcons.lock_fill, 1.14),
  'eye': (CupertinoIcons.eye_fill, 0.93),
  'eye.slash': (CupertinoIcons.eye_slash_fill, 1),
  'link': (CupertinoIcons.link, 1.01),
  'globe': (CupertinoIcons.globe, 1.09),
  'wifi': (CupertinoIcons.wifi, 0.98),
  'shield': (CupertinoIcons.shield_fill, 1.08),
  'info.circle': (CupertinoIcons.info_circle_fill, 1.06),
  'exclamationmark.triangle': (CupertinoIcons.exclamationmark_triangle_fill, 1.05),
  'paintpalette': (CupertinoIcons.paintbrush_fill, 0.95),
  'sun.max': (CupertinoIcons.sun_max_fill, 1),
  'moon.fill': (CupertinoIcons.moon_fill, 0.98),
  'desktopcomputer': (CupertinoIcons.desktopcomputer, 0.93),
  'sidebar.left': (CupertinoIcons.sidebar_left, 0.88),
  'bolt': (CupertinoIcons.bolt_fill, 1.05),
  'clock': (CupertinoIcons.clock_fill, 1.06),
  'hand.raised': (CupertinoIcons.hand_raised_fill, 1.09),
  'pawprint': (CupertinoIcons.paw_solid, 1.04),
  'airplane': (CupertinoIcons.airplane, 0.9),
  'lightbulb': (CupertinoIcons.lightbulb_fill, 0.92),
  'heart': (CupertinoIcons.heart_fill, 1.08),
  'flag': (CupertinoIcons.flag_fill, 1.07),
};

// Значки папок — по их названиям: чашки, кубка и календаря в наборе нет, они нарисованы ниже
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

/// Свои залитые рисунки вместо контуров — по началу исходного рисунка.
const _drawn = <String, String>{
  // База данных
  '<ellipse cx="12" cy="5" rx="9" ry="3"/>':
      '<ellipse fill="#000" cx="12" cy="5" rx="9" ry="3"/><path fill="#000" d="M3 9.5c1.8 1.4 5.2 2.2 9 2.2s7.2-.8 9-2.2V12c0 1.66-4 3-9 3s-9-1.34-9-3z"/><path fill="#000" d="M3 16.5c1.8 1.4 5.2 2.2 9 2.2s7.2-.8 9-2.2V19c0 1.66-4 3-9 3s-9-1.34-9-3z"/>',
  // Приборы
  '<path d="M3 2v7c0 1.1.9 2 2 2h4':
      '<path d="M3 2v7c0 1.1.9 2 2 2h4a2 2 0 0 0 2-2V2"/><path d="M7 2v20"/><path fill="#000" d="M21 15V2a5 5 0 0 0-5 5v6c0 1.1.9 2 2 2z"/><path d="M21 15v7"/>',
  // Кубок
  '<path d="M6 9H4.5':
      '<path d="M6 9H4.5a2.5 2.5 0 0 1 0-5H6"/><path d="M18 9h1.5a2.5 2.5 0 0 0 0-5H18"/><path d="M4 22h16"/><path d="M10 14.66V17c0 .55-.47.98-.97 1.21C7.85 18.75 7 20.24 7 22"/><path d="M14 14.66V17c0 .55.47.98.97 1.21C16.15 18.75 17 20.24 17 22"/><path fill="#000" d="M18 2H6v7a6 6 0 0 0 12 0V2Z"/>',
  // Чашка
  '<path d="M10 2v2"/><path d="M14 2v2"/>':
      '<path d="M10 2v2"/><path d="M14 2v2"/><path d="M6 2v2"/><path fill="#000" d="M4 8h12a1 1 0 0 1 1 1v8a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4V9a1 1 0 0 1 1-1z"/><path d="M17 8h1a4 4 0 1 1 0 8h-1"/>',
  // Календарь
  '<path d="M8 2v4"/><path d="M16 2v4"/>':
      '<path d="M8 2v4"/><path d="M16 2v4"/><path fill="#000" d="M5 4h14a2 2 0 0 1 2 2v2H3V6a2 2 0 0 1 2-2z"/><path fill="#000" d="M3 12h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  // Ключ
  '<path d="M2.586 17.414':
      '<path fill="#000" fill-rule="evenodd" d="M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4zM16.5 5.2a2.3 2.3 0 1 0 0 4.6 2.3 2.3 0 1 0 0-4.6z"/>',
  '<path d="m15.5 7.5':
      '<path d="m15.5 7.5 2.3 2.3a1 1 0 0 0 1.4 0l2.1-2.1a1 1 0 0 0 0-1.4L19 4"/><path d="m21 2-9.6 9.6"/><circle fill="#000" cx="7.5" cy="15.5" r="5.5"/>',
  // Пазл
  '<path d="M15.39 4.39': 'fill',
  // Цитата
  '<path d="M16 3a2 2 0 0 0-2 2': 'fill',
  // Колокольчик со сроком: «z» остаётся, колокольчик залит
  '<g transform="translate(-.5 3.5) scale(.82)">': 'bell',
  // Выключенная камера
  '<path d="M10.66 6H14':
      '<path fill="#000" d="M10.8 6H14a2 2 0 0 1 2 2v5.2z"/><path fill="#000" d="M3.2 6.6 14.6 18H4a2 2 0 0 1-2-2V8a2 2 0 0 1 1.2-1.4z"/><path fill="#000" d="m16.5 10.2 4.7-2.6a.5.5 0 0 1 .8.3v8.3z"/><path d="m2 2 20 20"/>',
  // Показ экрана: стрелка вырезана в залитом мониторе
  '<path d="m9 10 3-3 3 3"/>':
      '<path fill="#000" fill-rule="evenodd" stroke="none" d="M4 2h16a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H4a3 3 0 0 1-3-3V5a3 3 0 0 1 3-3zM12 4.5 6.5 10.2H10V15h4v-4.8h3.5z"/><path d="M12 17v4"/><path d="M8 21h8"/>',
  // Носитель
  '<line x1="22" x2="2" y1="12"':
      '<path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/><path fill="#000" fill-rule="evenodd" stroke="none" d="M1 11h22v7a3 3 0 0 1-3 3H4a3 3 0 0 1-3-3zM6 14.4a1.6 1.6 0 1 0 0 3.2 1.6 1.6 0 1 0 0-3.2zM11 14.4a1.6 1.6 0 1 0 0 3.2 1.6 1.6 0 1 0 0-3.2z"/>',
  // Надпись GIF в данных
  '<rect x="2" y="5" width="20" height="14" rx="3"/>':
      '<path fill="#000" fill-rule="evenodd" stroke="none" d="M5 4h14a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3zM5 9v6h5v-3.5H7.8V13h.7v.5H6.5v-3H10V9zM11.3 9v6h1.6V9zM14.3 9v6h1.6v-2.2h2v-1.5h-2v-.8H19V9z"/>',
};

// Звук, микрофон и добавление участника в окне звонка: на iPhone их рисунки свои, названия у них нет
const _byBody = <String, Glyph>{
  '<line x1="2" x2="22" y1="2" y2="22"/><path d="M18.89': (CupertinoIcons.mic_slash_fill, 1.08),
  '<path d="M11 5 6 9H2v6h4l5 4z"/>': (CupertinoIcons.speaker_2_fill, 0.88),
  // Уменьшение в просмотрщике: по названию не узнаётся
  '<circle cx="11" cy="11" r="8"/><line x1="21" x2="16.65" y1="21" y2="16.65"/><line x1="8"': (CupertinoIcons.zoom_out, 1.03),
  '<path d="M2 21a8 8 0 0 1 13.292-6"/>': (CupertinoIcons.person_badge_plus_fill, 0.97),
  // Три точки столбиком и перетаскивание остаются столбиком
  '<circle cx="12" cy="12" r="1" fill="#000"/><circle cx="12" cy="5"': (CupertinoIcons.ellipsis_vertical, 0.86),
};
// Горизонтальные три точки
const _dots = (CupertinoIcons.ellipsis, 0.86);

final Map<String, Glyph> _folderBodies = {
  for (final e in folderIcons.entries)
    if (_byFolder[e.key] != null) e.value.body: _byFolder[e.key]!,
};
final _glyphs = <String, Glyph?>{};
final _filled = <AppIcon, AppIcon>{};

/// Залитый значок набора для [icon]; null — рисуется свой ([filledArt]).
Glyph? glyphOf(AppIcon icon) => _glyphs.putIfAbsent(icon.body, () {
      final folder = _folderBodies[icon.body];
      if (folder != null) return folder;
      if (_drawnFor(icon.body) != null) return null;
      for (final e in _byBody.entries) {
        if (icon.body.startsWith(e.key)) return e.value;
      }
      final name = symbolOf(icon);
      if (name == 'ellipsis') return _dots;
      return name == null ? null : _bySymbol[name];
    });

String? _drawnFor(String body) {
  for (final e in _drawn.entries) {
    if (body.startsWith(e.key)) return e.value;
  }
  return null;
}

/// Свой рисунок, залитый где это возможно; [icon] без изменений, если заливать нечего.
AppIcon filledArt(AppIcon icon) => _filled.putIfAbsent(icon, () {
      final art = _drawnFor(icon.body);
      if (art == null) return icon;
      final body = switch (art) {
        'fill' => icon.body.replaceAll('<path ', '<path fill="#000" '),
        'bell' => icon.body.replaceFirst('<path d="M6 8', '<path fill="#000" d="M6 8'),
        _ => art,
      };
      return AppIcon(body, stroke: icon.stroke, box: icon.box);
    });
