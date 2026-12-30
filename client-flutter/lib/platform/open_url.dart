// Открыть адрес в браузере по умолчанию — без дополнительных пакетов. Только http и https.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'app_shell.dart';

typedef _ShellExecuteC = IntPtr Function(IntPtr hwnd, Pointer<Utf16> verb, Pointer<Utf16> file, Pointer<Utf16> params, Pointer<Utf16> dir, Int32 show);
typedef _ShellExecute = int Function(int hwnd, Pointer<Utf16> verb, Pointer<Utf16> file, Pointer<Utf16> params, Pointer<Utf16> dir, int show);

/// Адрес, который можно отдать системе: веб-страница с именем узла.
Uri? webUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty ? uri : null;
}

/// false — адрес не веб-страница или система не смогла его открыть.
Future<bool> openInBrowser(String url) async {
  final uri = webUrl(url);
  if (uri == null) return false;
  final target = uri.toString();
  try {
    if (Platform.isIOS) return await shellCall<bool>('openUrl', {'url': target}) ?? false;
    if (Platform.isWindows) {
      final open = DynamicLibrary.open('shell32.dll').lookupFunction<_ShellExecuteC, _ShellExecute>('ShellExecuteW');
      final code = using((arena) => open(0, 'open'.toNativeUtf16(allocator: arena), target.toNativeUtf16(allocator: arena), nullptr, nullptr, 1));
      return code > 32;
    }
    await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', [target], mode: ProcessStartMode.detached);
    return true;
  } on Object {
    return false;
  }
}

/// Что из переписки открывается сразу: картинки, звук, видео, документы и архивы. Всё остальное (программы, скрипты,
/// ярлыки и всё незнакомое) только показывается в папке — перечислить всё запускаемое на трёх системах нельзя.
const _openable = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif', 'tif', 'tiff', //
  'mp4', 'mov', 'webm', 'm4v', 'mkv', 'avi', 'mp3', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'flac', //
  'pdf', 'txt', 'log', 'md', 'csv', 'rtf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp', 'pages', 'numbers', 'key', //
  'zip', 'rar', '7z',
};

/// Можно ли открыть файл программой по умолчанию. Имя с точкой или пробелом на конце не проходит: Windows их отбрасывает,
/// и «x.exe.» на деле оказывается программой.
bool openableFile(String path) {
  final name = path.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 && _openable.contains(name.substring(dot + 1).toLowerCase());
}

/// Открыть скачанный файл программой по умолчанию.
Future<bool> openSaved(String path) async {
  if (!File(path).existsSync()) return false;
  final reveal = !openableFile(path);
  try {
    // На телефоне — просмотр системы; незнакомое — только окно «Поделиться»
    if (Platform.isIOS) return await shellCall<bool>('openFile', {'path': path, 'share': reveal}) ?? false;
    if (Platform.isWindows) {
      if (reveal) {
        await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
        return true;
      }
      final open = DynamicLibrary.open('shell32.dll').lookupFunction<_ShellExecuteC, _ShellExecute>('ShellExecuteW');
      final code = using((arena) => open(0, 'open'.toNativeUtf16(allocator: arena), path.toNativeUtf16(allocator: arena), nullptr, nullptr, 1));
      return code > 32;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [if (reveal) '-R', path], mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', [reveal ? File(path).parent.path : path], mode: ProcessStartMode.detached);
    }
    return true;
  } on Object {
    return false;
  }
}
