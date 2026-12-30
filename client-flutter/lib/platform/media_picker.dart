// Выбор фото, видео и камера. На iOS окно выбора файлов не показывает медиатеку — для неё свои вызовы (Shell.swift).
import 'dart:io';

import 'package:file_selector/file_selector.dart';

import 'app_shell.dart';

/// Фото и видео из медиатеки iPhone; пусто — ничего не выбрали.
Future<List<String>> pickMedia({bool multiple = true, bool video = true}) async =>
    (await shellCall<List>('pickMedia', {'multiple': multiple, 'video': video}))?.cast<String>() ?? const [];

/// Снимок или ролик с камеры.
Future<List<String>> takePhoto() async => (await shellCall<List>('camera', {'video': true}))?.cast<String>() ?? const [];

/// Одна картинка для аватарки.
Future<XFile?> pickImage() async {
  if (Platform.isIOS) {
    final paths = await pickMedia(multiple: false, video: false);
    return paths.isEmpty ? null : XFile(paths.first);
  }
  return openFile(acceptedTypeGroups: const [
    XTypeGroup(label: 'Изображения', extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'], uniformTypeIdentifiers: ['public.image']),
  ]);
}
