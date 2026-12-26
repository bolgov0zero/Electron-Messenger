// Открыть адрес в браузере по умолчанию — без дополнительных пакетов. Только http и https.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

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
