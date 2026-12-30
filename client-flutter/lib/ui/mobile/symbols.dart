// Системные значки iOS (SF Symbols) вместо своих. На iPhone ими рисуется всё: меню, шапка и панель вкладок,
// которые рисует сама система, и всё, что рисует Flutter ([Ic]) — чтобы значки были одного стиля.
// Своими остаются только галочки доставки и прочтения: таких у системы нет.
import '../design/folder_icons.dart';
import '../design/icons.dart';

final _standard = <AppIcon, String>{
  AppIcon.chevron: 'chevron.down', AppIcon.chevronUp: 'chevron.up',
  AppIcon.plus: 'plus', AppIcon.search: 'magnifyingglass', AppIcon.bubble: 'bubble.left', AppIcon.people: 'person.2',
  AppIcon.settings: 'gearshape', AppIcon.pin: 'pin', AppIcon.video: 'video', AppIcon.more: 'ellipsis',
  AppIcon.smile: 'face.smiling', AppIcon.mic: 'mic', AppIcon.send: 'paperplane', AppIcon.paperclip: 'paperclip',
  AppIcon.pencil: 'pencil', AppIcon.codeBrackets: 'chevron.left.forwardslash.chevron.right', AppIcon.key: 'key',
  AppIcon.eye: 'eye', AppIcon.house: 'house', AppIcon.hash: 'number', AppIcon.back: 'chevron.backward',
  AppIcon.folder: 'folder', AppIcon.bellOff: 'bell.slash', AppIcon.bellHours: 'clock', AppIcon.bellDay: 'sun.max',
  AppIcon.ban: 'nosign', AppIcon.leave: 'rectangle.portrait.and.arrow.right', AppIcon.lock: 'lock',
  AppIcon.csData: 'cylinder.split.1x2', AppIcon.csUser: 'person',
  AppIcon.csPalette: 'paintpalette', AppIcon.csUpdate: 'arrow.triangle.2.circlepath', AppIcon.sun: 'sun.max',
  AppIcon.moonFill: 'moon.fill', AppIcon.monitor: 'desktopcomputer', AppIcon.play: 'play.fill',
  AppIcon.download: 'arrow.down.to.line', AppIcon.bolt: 'bolt', AppIcon.check: 'checkmark', AppIcon.eyeOff: 'eye.slash',
  AppIcon.phone: 'phone', AppIcon.puzzle: 'puzzlepiece.extension', AppIcon.userPlus: 'person.badge.plus',
  AppIcon.globe: 'globe', AppIcon.camera: 'camera', AppIcon.image: 'photo', AppIcon.sidebarHide: 'sidebar.left',
  AppIcon.megaphone: 'megaphone', AppIcon.link: 'link', AppIcon.callOut: 'arrow.up.right',
  AppIcon.callIn: 'arrow.down.left', AppIcon.memberAdd: 'person.badge.plus', AppIcon.memberRemove: 'person.badge.minus',
  AppIcon.bell: 'bell', AppIcon.reply: 'arrowshape.turn.up.left', AppIcon.quote: 'quote.opening',
  AppIcon.forward: 'arrowshape.turn.up.right', AppIcon.forwardMark: 'arrowshape.turn.up.right',
  AppIcon.copy: 'doc.on.doc', AppIcon.edit: 'square.and.pencil', AppIcon.next: 'chevron.right', AppIcon.trash: 'trash',
  AppIcon.close: 'xmark', AppIcon.clock: 'clock', AppIcon.hand: 'hand.raised', AppIcon.paw: 'pawprint',
  AppIcon.utensils: 'fork.knife', AppIcon.plane: 'airplane', AppIcon.trophy: 'trophy', AppIcon.bulb: 'lightbulb',
  AppIcon.heart: 'heart', AppIcon.flag: 'flag', AppIcon.warning: 'exclamationmark.triangle',
  AppIcon.external: 'arrow.up.right.square',
};

/// Значки, заведённые по месту (в своих файлах): узнаются по началу рисунка.
const _local = <String, String>{
  '<path d="M15 2H6a2 2 0 0 0-2 2v16': 'doc',
  '<polygon points="6 3 20 12 6 21 6 3" fill': 'play.fill',
  '<rect x="6" y="4" width="4" height="16"': 'pause.fill',
  '<circle cx="12" cy="12" r="10"/><path d="M12 16v-4"/>': 'info.circle',
  '<path d="M3 12a9 9 0 1 0 9-9': 'arrow.counterclockwise',
  '<path d="M18 6 6 18"/>': 'xmark',
  '<path d="M12 5v14"/>': 'plus',
  '<path d="M20 13c0 5-3.5 7.5': 'shield',
  '<path d="M12 20h.01"/>': 'wifi',
  '<line x1="22" x2="2" y1="12"': 'internaldrive',
  '<circle cx="10" cy="7" r="1"/>': 'externaldrive',
  '<circle cx="12" cy="12" r="10"/><path d="m15 9-6 6"/>': 'xmark.circle',
  '<circle cx="11" cy="11" r="8"/><line x1="21" x2="16.65" y1="21" y2="16.65"/><line x1="8" x2="14" y1="11" y2="11"/></': 'minus.magnifyingglass',
  '<circle cx="11" cy="11" r="8"/><line x1="21" x2="16.65" y1="21" y2="16.65"/><line x1="11"': 'plus.magnifyingglass',
  '<path d="m9 18 6-6-6-6"/>': 'chevron.right',
  '<polyline points="15 17 20 12 15 7"/>': 'arrowshape.turn.up.right',
  '<path d="M3 6h18"/>': 'trash',
  '<path d="M21 15v4a2 2 0 0 1-2 2H5': 'arrow.down.to.line',
  '<rect width="18" height="18" x="3" y="3" rx="2" ry="2"/><circle cx="9"': 'photo',
  '<circle cx="12" cy="12" r="1"/><circle cx="19"': 'ellipsis',
  '<circle cx="9" cy="12" r="1"/>': 'line.3.horizontal',
  '<path d="m18 15-6-6-6 6"/>': 'chevron.up',
  '<path d="m6 9 6 6 6-6"/>': 'chevron.down',
  '<path d="M20 6 9 17l-5-5"/>': 'checkmark',
  '<path d="m15.5 7.5': 'key',
  '<rect width="20" height="14"': 'desktopcomputer',
  '<rect width="18" height="11" x="3" y="11"': 'lock',
  // Переключение камеры в окне звонка
  '<path d="M11 19H4a2 2 0 0 1-2-2V7': 'arrow.triangle.2.circlepath.camera',
  '<rect width="7" height="7" x="3" y="3"': 'square.grid.2x2',
};

/// Значки папок — по их названиям.
const _folders = {
  'folder': 'folder', 'briefcase': 'briefcase', 'star': 'star', 'heart': 'heart', 'home': 'house',
  'code': 'chevron.left.forwardslash.chevron.right', 'users': 'person.2', 'bell': 'bell', 'bookmark': 'bookmark',
  'flag': 'flag', 'bolt': 'bolt', 'chat': 'bubble.left', 'calendar': 'calendar', 'cart': 'cart', 'book': 'book',
  'camera': 'camera', 'music': 'music.note', 'globe': 'globe', 'shield': 'shield', 'gift': 'gift',
  'coffee': 'cup.and.saucer', 'rocket': 'paperplane', 'cog': 'gearshape', 'mail': 'envelope', 'pin': 'pin',
  'tag': 'tag', 'cloud': 'cloud', 'wrench': 'wrench.adjustable', 'pen': 'pencil', 'trophy': 'trophy',
};

// По рисунку, а не по значку: тот же значок с другой толщиной линии — тот же системный
final Map<String, String> _byBody = {
  for (final e in _standard.entries) e.key.body: e.value,
  for (final e in folderIcons.entries) e.value.body: _folders[e.key]!,
};
final _found = <String, String?>{};

/// Системный значок для [icon]; null — такого нет, остаётся свой рисунок.
String? symbolOf(AppIcon icon) => _found.putIfAbsent(icon.body, () {
      final own = _byBody[icon.body];
      if (own != null) return own;
      for (final e in _local.entries) {
        if (icon.body.startsWith(e.key)) return e.value;
      }
      return null;
    });

/// Все системные значки приложения: их картинки берутся у системы один раз при запуске.
Set<String> get allSymbols => {
      ..._standard.values,
      ..._local.values,
      ..._folders.values,
      // Плитки профиля и панель папок называют значки сами
      'message', 'phone', 'video', 'bell', 'bell.slash', 'person.badge.plus', 'bubble.left.and.bubble.right', 'square.grid.2x2',
    };
