// Фото профиля и группы: квадрат по центру, 256×256, JPEG 0.88 (resizeAvatarFile).
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// null — файл не картинка. Считается в отдельном потоке: снимок может быть большим.
Future<String?> avatarJpeg(Uint8List bytes) => compute(_crop, bytes);

String? _crop(Uint8List bytes) {
  final source = img.decodeImage(bytes);
  if (source == null) return null;
  final upright = img.bakeOrientation(source);
  final side = upright.width < upright.height ? upright.width : upright.height;
  final square = img.copyCrop(upright, x: (upright.width - side) ~/ 2, y: (upright.height - side) ~/ 2, width: side, height: side);
  return base64Encode(img.encodeJpg(img.copyResize(square, width: 256, height: 256, interpolation: img.Interpolation.average), quality: 88));
}
