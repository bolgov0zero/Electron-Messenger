// Значки из разметки прежнего клиента (Lucide), контуры без изменений. Залитыми на компьютере показываются только
// нижняя панель вкладок и значки папок ([AppIcon.filled]); на iPhone всё рисуется системными значками.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../mobile/native.dart';
import '../mobile/symbols.dart';
import 'filled.dart';
import 'pixel_snap.dart';

class AppIcon {
  const AppIcon(this.body, {this.stroke = 2, this.box = '0 0 24 24', this.filled = false});

  final String body;
  final double stroke;
  final String box;

  /// Залитый: вкладки нижней панели и значки папок (filled.dart).
  final bool filled;

  AppIcon get solid => AppIcon(body, stroke: stroke, box: box, filled: true);

  // Сравнение по рисунку: по нему ищется готовая картинка. Значок, созданный заново при перерисовке (папка на
  // аватарке), иначе рисовался бы с нуля — пропадал на кадр и копился в кэше.
  @override
  bool operator ==(Object other) => other is AppIcon && other.body == body && other.stroke == stroke && other.box == box && other.filled == filled;

  @override
  int get hashCode => Object.hash(body, stroke, box, filled);

  static const chevron = AppIcon('<path d="m6 9 6 6 6-6"/>');
  static const chevronLeft = AppIcon('<path d="m15 18-6-6 6-6"/>');
  static const chevronUp = AppIcon('<path d="m18 15-6-6-6 6"/>');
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
  // Меню «+» и панель форматирования
  static const paperclip = AppIcon('<path d="m21.44 11.05-9.19 9.19a6 6 0 0 1-8.49-8.49l8.57-8.57A4 4 0 1 1 18 8.84l-8.59 8.57a2 2 0 0 1-2.83-2.83l8.49-8.48"/>');
  static const pencil = AppIcon(
      '<path d="M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z"/><path d="m15 5 4 4"/>');
  static const codeBrackets = AppIcon('<polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/>');
  static const key = AppIcon(
      '<path d="M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z"/><circle cx="16.5" cy="7.5" r=".5" fill="#000"/>');
  static const eye = AppIcon(
      '<path d="M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0"/><circle cx="12" cy="12" r="3"/>');
  // Комнаты, темы и меню чата
  static const house = AppIcon(
      '<path d="M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8"/><path d="M3 10a2 2 0 0 1 .709-1.528l7-5.999a2 2 0 0 1 2.582 0l7 5.999A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
      stroke: 1.9);
  static const hash = AppIcon('<path d="M4 9h16"/><path d="M4 15h16"/><path d="M10 3 8 21"/><path d="M16 3l-2 18"/>');
  static const back = AppIcon('<path d="m15 18-6-6 6-6"/>');
  static const folder = AppIcon('<path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/>');
  static const bellOff = AppIcon(
      '<path d="M8.7 3A6 6 0 0 1 18 8a21.3 21.3 0 0 0 .6 5"/><path d="M17 17H3s3-2 3-9a4.67 4.67 0 0 1 .3-1.7"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/><path d="m2 2 20 20"/>');
  // Колокольчик со сроком: на часы — одна «z», на сутки — две (muteIcon)
  static const bellHours = AppIcon(
      '<g transform="translate(-.5 3.5) scale(.82)"><path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/></g><path d="M16 2.5h5.5L16 9h5.5" stroke-width="1.8"/>');
  static const bellDay = AppIcon(
      '<g transform="translate(-.5 3.5) scale(.82)"><path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/></g><path d="M13.5 8h3.5l-3.5 4.2H17" stroke-width="1.6"/><path d="M18 2.5h4L18 7.7h4" stroke-width="1.6"/>');
  static const ban = AppIcon('<circle cx="12" cy="12" r="10"/><path d="m4.9 4.9 14.2 14.2"/>');
  static const leave = AppIcon('<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/>');
  static const lock = AppIcon('<rect width="18" height="11" x="3" y="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>');
  // Настройки (CS_I в app.js)
  static const csData = AppIcon('<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/><path d="M3 12c0 1.66 4 3 9 3s9-1.34 9-3"/>');
  static const csUser = AppIcon('<path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/>');
  static const csGear = AppIcon('<path d="M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z"/><circle cx="12" cy="12" r="3"/>');
  static const csPalette = AppIcon('<circle cx="13.5" cy="6.5" r=".5" fill="#000"/><circle cx="17.5" cy="10.5" r=".5" fill="#000"/><circle cx="8.5" cy="7.5" r=".5" fill="#000"/><circle cx="6.5" cy="12.5" r=".5" fill="#000"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z"/>');
  static const csUpdate = AppIcon('<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>');
  static const sun = AppIcon('<circle cx="12" cy="12" r="4"/><path d="M12 2v2"/><path d="M12 20v2"/><path d="m4.93 4.93 1.41 1.41"/><path d="m17.66 17.66 1.41 1.41"/><path d="M2 12h2"/><path d="M20 12h2"/><path d="m6.34 17.66-1.41 1.41"/><path d="m19.07 4.93-1.41 1.41"/>');
  static const moonFill = AppIcon('<path fill="#000" d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>');
  static const monitor = AppIcon('<rect width="20" height="14" x="2" y="3" rx="2"/><line x1="8" x2="16" y1="21" y2="21"/><line x1="12" x2="12" y1="17" y2="21"/>');
  static const play = AppIcon('<polygon points="6 3 20 12 6 21 6 3"/>');
  static const download = AppIcon('<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/>');
  static const bolt = AppIcon('<path d="M4 14a1 1 0 0 1-.78-1.63l9.9-10.2a.5.5 0 0 1 .86.46l-1.92 6.02A1 1 0 0 0 13 10h7a1 1 0 0 1 .78 1.63l-9.9 10.2a.5.5 0 0 1-.86-.46l1.92-6.02A1 1 0 0 0 11 14z"/>');
  static const check = AppIcon('<path d="M20 6 9 17l-5-5"/>');
  static const eyeOff = AppIcon('<path d="M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49"/><path d="M14.084 14.158a3 3 0 0 1-4.242-4.242"/><path d="M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143"/><path d="m2 2 20 20"/>');
  static const phone = AppIcon('<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"/>');
  static const puzzle = AppIcon('<path d="M15.39 4.39a1 1 0 0 0 1.68-.474 2.5 2.5 0 1 1 3.014 3.015 1 1 0 0 0-.474 1.68l1.683 1.682a2.414 2.414 0 0 1 0 3.414L19.61 15.39a1 1 0 0 1-1.68-.474 2.5 2.5 0 1 0-3.014 3.015 1 1 0 0 1 .474 1.68l-1.683 1.682a2.414 2.414 0 0 1-3.414 0L8.61 19.61a1 1 0 0 0-1.68.474 2.5 2.5 0 1 1-3.014-3.015 1 1 0 0 0 .474-1.68l-1.683-1.682a2.414 2.414 0 0 1 0-3.414L4.39 8.61a1 1 0 0 1 1.68.474 2.5 2.5 0 1 0 3.014-3.015 1 1 0 0 1-.474-1.68l1.683-1.682a2.414 2.414 0 0 1 3.414 0z"/>');
  static const userPlus = AppIcon('<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><line x1="19" x2="19" y1="8" y2="14"/><line x1="22" x2="16" y1="11" y2="11"/>');
  static const globe = AppIcon('<circle cx="12" cy="12" r="10"/><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20"/><path d="M2 12h20"/>', stroke: 2.2);
  static const camera = AppIcon('<path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z"/><circle cx="12" cy="13" r="3"/>');
  static const image = AppIcon('<rect width="18" height="18" x="3" y="3" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/>');
  static const sidebarHide = AppIcon('<rect width="18" height="18" x="3" y="3" rx="2"/><path d="M9 3v18"/>');
  static const megaphone = AppIcon('<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>');
  static const link = AppIcon('<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>');
  static const attach = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>', stroke: 2.2);
  static const down = AppIcon('<path d="m6 9 6 6 6-6"/>');
  // Направление звонка в списке записей
  static const callOut = AppIcon('<path d="M7 17 17 7"/><path d="M9 7h8v8"/>');
  static const callIn = AppIcon('<path d="M17 7 7 17"/><path d="M15 17H7V9"/>');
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

  // Разделы панели смайлов, поиск и окно ссылки
  static const clock = AppIcon('<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>');
  static const hand = AppIcon('<path d="M18 11V6a2 2 0 0 0-2-2a2 2 0 0 0-2 2"/><path d="M14 10V4a2 2 0 0 0-2-2a2 2 0 0 0-2 2v2"/><path d="M10 10.5V6a2 2 0 0 0-2-2a2 2 0 0 0-2 2v8"/><path d="M18 8a2 2 0 1 1 4 0v6a8 8 0 0 1-8 8h-2c-2.8 0-4.5-.86-5.99-2.34l-3.6-3.6a2 2 0 0 1 2.83-2.82L7 15"/>');
  static const paw = AppIcon('<circle cx="11" cy="4" r="2"/><circle cx="18" cy="8" r="2"/><circle cx="20" cy="16" r="2"/><path d="M9 10a5 5 0 0 1 5 5v3.5a3.5 3.5 0 0 1-6.84 1.045Q6.52 17.48 4.46 16.84A3.5 3.5 0 0 1 5.5 10Z"/>');
  static const utensils = AppIcon('<path d="M3 2v7c0 1.1.9 2 2 2h4a2 2 0 0 0 2-2V2"/><path d="M7 2v20"/><path d="M21 15V2a5 5 0 0 0-5 5v6c0 1.1.9 2 2 2h3Zm0 0v7"/>');
  static const plane = AppIcon('<path d="M17.8 19.2 16 11l3.5-3.5C21 6 21.5 4 21 3c-1-.5-3 0-4.5 1.5L13 8 4.8 6.2c-.5-.1-.9.1-1.1.5l-.3.5c-.2.5-.1 1 .3 1.3L9 12l-2 3H4l-1 1 3 2 2 3 1-1v-3l3-2 3.5 5.3c.3.4.8.5 1.3.3l.5-.2c.4-.3.6-.7.5-1.2z"/>');
  static const trophy = AppIcon('<path d="M6 9H4.5a2.5 2.5 0 0 1 0-5H6"/><path d="M18 9h1.5a2.5 2.5 0 0 0 0-5H18"/><path d="M4 22h16"/><path d="M10 14.66V17c0 .55-.47.98-.97 1.21C7.85 18.75 7 20.24 7 22"/><path d="M14 14.66V17c0 .55.47.98.97 1.21C16.15 18.75 17 20.24 17 22"/><path d="M18 2H6v7a6 6 0 0 0 12 0V2Z"/>');
  static const bulb = AppIcon('<path d="M15 14c.2-1 .7-1.7 1.5-2.5 1-.9 1.5-2.2 1.5-3.5A6 6 0 0 0 6 8c0 1 .2 2.2 1.5 3.5.7.7 1.3 1.5 1.5 2.5"/><path d="M9 18h6"/><path d="M10 22h4"/>');
  static const heart = AppIcon('<path d="M19 14c1.49-1.46 3-3.21 3-5.5A5.5 5.5 0 0 0 16.5 3c-1.76 0-3 .5-4.5 2-1.5-1.5-2.74-2-4.5-2A5.5 5.5 0 0 0 2 8.5c0 2.3 1.5 4.05 3 5.5l7 7Z"/>');
  static const flag = AppIcon('<path d="M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z"/><line x1="4" x2="4" y1="22" y2="15"/>');
  static const up = AppIcon('<path d="m18 15-6-6-6 6"/>');
  static const warning = AppIcon('<path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3"/><path d="M12 9v4"/><path d="M12 17h.01"/>', stroke: 1.8);
  static const external = AppIcon('<polyline points="15 3 21 3 21 9"/><polyline points="9 21 3 21 3 15"/><line x1="21" x2="14" y1="3" y2="10"/><line x1="3" x2="10" y1="21" y2="14"/>');

  String get svg => svgWith(stroke);

  String svgWith(double width) =>
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$box" fill="none" stroke="#000" stroke-width="$width" stroke-linecap="round" stroke-linejoin="round">$body</svg>';
}

class Ic extends StatelessWidget {
  const Ic(this.icon, {super.key, required this.size, required this.color, this.height});

  final AppIcon icon;
  final double size;
  final double? height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // iPhone: системный значок, чтобы всё в приложении было одного стиля с меню и панелями iOS
    final name = nativeUi ? symbolOf(icon) : null;
    final system = name == null ? null : symbolImage(name, size: size, color: color);
    if (system != null) return SizedBox(width: size, height: height ?? size, child: system);
    final glyph = nativeUi ? null : glyphOf(icon);
    if (glyph != null) {
      // Знак набора крупнее своей коробки: поля у него внутри кегля, а место в вёрстке остаётся прежним
      return SizedBox(
        width: size,
        height: height ?? size,
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Icon(glyph.$1, size: size * glyph.$2, color: color, applyTextScaling: false),
        ),
      );
    }
    final art = nativeUi ? icon : filledArt(icon);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // На плотном экране вектор и так чёткий. На обычном рисуем сами: см. _RenderCrispIcon
    if (dpr >= 2) return SvgPicture.string(art.svg, width: size, height: height ?? size, colorFilter: ColorFilter.mode(color, BlendMode.srcIn));
    return _CrispIcon(art, Size(size, height ?? size), color, dpr);
  }
}

/// Линия не тоньше этой (в точках интерфейса): иначе на 1080p она расплывается в серую.
/// Мелким значкам меньше: 2 точки превращают их в пятно.
double minLine(double side) => side >= 18 ? 2 : (side >= 14 ? 1.5 : 0);

class _CrispIcon extends LeafRenderObjectWidget {
  const _CrispIcon(this.icon, this.box, this.color, this.dpr);

  final AppIcon icon;
  final Size box;
  final Color color;
  final double dpr;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCrispIcon(icon, box, color, dpr);

  @override
  void updateRenderObject(BuildContext context, _RenderCrispIcon renderObject) => renderObject.update(icon, box, color, dpr);
}

typedef _Shape = (AppIcon, int, int, double);

/// Готовые значки (чёрные, красятся при выводе): один на значок и размер в пикселях.
final _shapes = <_Shape, ui.Image>{};
final _loading = <_Shape, Future<void>>{};

/// Рисуем вчетверо крупнее и дважды уменьшаем вдвое: каждый пиксель — среднее по 16 точкам.
Future<void> _render(_Shape shape) async {
  final (icon, width, height, stroke) = shape;
  final info = await vg.loadPicture(SvgStringLoader(icon.svgWith(stroke)), null);
  ui.Image draw(int k, void Function(Canvas) paint) {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width * k, height * k);
    picture.dispose();
    return image;
  }

  var image = draw(4, (canvas) {
    final scale = math.min(width * 4 / info.size.width, height * 4 / info.size.height);
    canvas.translate((width * 4 - info.size.width * scale) / 2, (height * 4 - info.size.height * scale) / 2);
    canvas.scale(scale);
    canvas.drawPicture(info.picture);
  });
  for (final k in [2, 1]) {
    final large = image;
    image = draw(k, (canvas) => canvas.drawImageRect(large, Offset.zero & Size(large.width * 1.0, large.height * 1.0),
        Offset.zero & Size(width * k * 1.0, height * k * 1.0), Paint()..filterQuality = FilterQuality.low));
    large.dispose();
  }
  info.picture.dispose();
  // Размеры приходят из вёрстки: кэш не должен расти без конца
  if (_shapes.length >= 600) {
    for (final old in _shapes.values) {
      old.dispose();
    }
    _shapes.clear();
  }
  _shapes[shape] = image;
}

/// Значок на обычном экране: ровно по пикселям, с мягкими краями и линией не тоньше [minLine].
class _RenderCrispIcon extends RenderBox {
  _RenderCrispIcon(this._icon, this._box, this._color, this._dpr);

  AppIcon _icon;
  Size _box;
  Color _color;
  double _dpr;

  void update(AppIcon icon, Size box, Color color, double dpr) {
    if (icon == _icon && box == _box && color == _color && dpr == _dpr) return;
    if (box != _box) markNeedsLayout();
    _icon = icon;
    _box = box;
    _color = color;
    _dpr = dpr;
    markNeedsPaint();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _box.width;
  @override
  double computeMaxIntrinsicWidth(double height) => _box.width;
  @override
  double computeMinIntrinsicHeight(double width) => _box.height;
  @override
  double computeMaxIntrinsicHeight(double width) => _box.height;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(_box);
  @override
  void performLayout() => size = constraints.constrain(_box);
  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final width = (size.width * _dpr).round(), height = (size.height * _dpr).round();
    if (width <= 0 || height <= 0) return;
    final view = _icon.box.split(' ');
    final scale = math.min(size.width / double.parse(view[2]), size.height / double.parse(view[3]));
    final stroke = math.max(_icon.stroke, minLine(math.max(size.width, size.height)) / scale);
    final shape = (_icon, width, height, stroke);
    final image = _shapes[shape];
    if (image == null) {
      // Тело в скобках: remove возвращает это же ожидание, и вернуть его значило бы ждать самого себя
      (_loading[shape] ??= _render(shape).whenComplete(() {
        _loading.remove(shape);
      })).then((_) {
        if (attached) markNeedsPaint();
      });
      return;
    }
    final at = offset + pixelSnap(this, _dpr);
    context.canvas.drawImageRect(image, Offset.zero & Size(width * 1.0, height * 1.0), at & Size(width / _dpr, height / _dpr), Paint()
      ..filterQuality = FilterQuality.low
      ..colorFilter = ColorFilter.mode(_color, BlendMode.srcIn));
  }
}
