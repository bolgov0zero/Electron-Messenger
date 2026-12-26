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
  static const pin = AppIcon(
      '<path d="M12 17v5"/><path d="M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"/>');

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
