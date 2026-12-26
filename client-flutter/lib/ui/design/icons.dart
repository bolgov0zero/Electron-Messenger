// Значки из разметки нынешнего клиента (Lucide), контуры без изменений.
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

class AppIcon {
  const AppIcon(this.body, {this.stroke = 2, this.box = '0 0 24 24'});

  final String body;
  final double stroke;
  final String box;

  static const chevron = AppIcon('<path d="m6 9 6 6 6-6"/>');
  static const plus = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>', stroke: 2.5);
  static const search = AppIcon('<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>');
  static const bubble = AppIcon('<path d="M7.9 20A9 9 0 1 0 4 16.1L2 22Z"/>');
  static const people = AppIcon(
      '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/>');
  static const settings = AppIcon(
      '<path d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>');
  static const tickSent = AppIcon('<polyline points="7,5.5 9.5,8 15,1"/>', box: '0 0 18 9');
  static const tickDouble = AppIcon('<polyline points="1,5.5 3.5,8 9,1"/><polyline points="7,5.5 9.5,8 15,1"/>', box: '0 0 18 9');
  // Половины двойной галочки: когда прочитали не все, синяя только первая
  static const tickFirst = AppIcon('<polyline points="1,5.5 3.5,8 9,1"/>', box: '0 0 18 9');
  static const tickSecond = AppIcon('<polyline points="7,5.5 9.5,8 15,1"/>', box: '0 0 18 9');
  static const pin = AppIcon(
      '<path d="M12 17v5"/><path d="M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"/>');

  static const video = AppIcon(
      '<path d="m16 13 5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5"/><rect x="2" y="6" width="14" height="12" rx="2"/>');
  static const more = AppIcon('<circle cx="12" cy="12" r="1" fill="#000"/><circle cx="12" cy="5" r="1" fill="#000"/><circle cx="12" cy="19" r="1" fill="#000"/>');
  static const smile = AppIcon(
      '<circle cx="12" cy="12" r="10"/><path d="M8 14s1.5 2 4 2 4-2 4-2"/><line x1="9" x2="9.01" y1="9" y2="9"/><line x1="15" x2="15.01" y1="9" y2="9"/>');
  static const mic = AppIcon(
      '<path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><line x1="12" x2="12" y1="19" y2="22"/>');
  static const send = AppIcon(
      '<path d="M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z"/><path d="m21.854 2.147-10.94 10.939"/>');
  static const attach = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>', stroke: 2.2);
  static const down = AppIcon('<path d="m6 9 6 6 6-6"/>');
  static const scrollDown = AppIcon('<path d="m6 9 6 6 6-6"/>', stroke: 2.5);
  static const memberAdd = AppIcon(
      '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><line x1="19" x2="19" y1="8" y2="14"/><line x1="22" x2="16" y1="11" y2="11"/>',
      stroke: 2.3);
  static const memberRemove = AppIcon(
      '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><line x1="22" x2="16" y1="11" y2="11"/>',
      stroke: 2.3);
  static const bell = AppIcon('<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>', stroke: 2.3);

  // Меню сообщения
  static const reply = AppIcon('<polyline points="9 17 4 12 9 7"/><path d="M20 18v-2a4 4 0 0 0-4-4H4"/>');
  static const quote = AppIcon(
      '<path d="M16 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z"/><path d="M5 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z"/>');
  static const forward = AppIcon('<polyline points="15 17 20 12 15 7"/><path d="M4 18v-2a4 4 0 0 1 4-4h12"/>');
  static const forwardMark = AppIcon('<path d="m15 17 5-5-5-5"/><path d="M4 18v-2a4 4 0 0 1 4-4h12"/>', stroke: 2.4);
  static const copy = AppIcon('<rect width="14" height="14" x="8" y="8" rx="2" ry="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>');
  static const edit = AppIcon(
      '<path d="M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7"/><path d="M18.375 2.625a1 1 0 0 1 3 3l-9.013 9.014a2 2 0 0 1-.853.505l-2.873.84a.5.5 0 0 1-.62-.62l.84-2.873a2 2 0 0 1 .506-.852z"/>');
  static const read = AppIcon('<path d="M18 6 7 17l-5-5"/><path d="m22 10-7.5 7.5L13 16"/>');
  static const readFirst = AppIcon('<path d="M18 6 7 17l-5-5"/>');
  static const readSecond = AppIcon('<path d="m22 10-7.5 7.5L13 16"/>');
  static const notDelivered = AppIcon('<path d="M18 6 7 17l-5-5"/>');
  static const next = AppIcon('<path d="m9 18 6-6-6-6"/>', stroke: 2.4);
  static const trash = AppIcon(
      '<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/><line x1="10" x2="10" y1="11" y2="17"/><line x1="14" x2="14" y1="11" y2="17"/>');
  static const close = AppIcon('<path d="M18 6 6 18"/><path d="m6 6 12 12"/>');
  static const more_ = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>');

  String get svg =>
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$box" fill="none" stroke="#000" stroke-width="$stroke" stroke-linecap="round" stroke-linejoin="round">$body</svg>';
}

class Ic extends StatelessWidget {
  const Ic(this.icon, {super.key, required this.size, required this.color, this.height});

  final AppIcon icon;
  final double size;
  final double? height;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      SvgPicture.string(icon.svg, width: size, height: height ?? size, colorFilter: ColorFilter.mode(color, BlendMode.srcIn));
}
