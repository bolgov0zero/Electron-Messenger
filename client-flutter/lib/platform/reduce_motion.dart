// Системная настройка «Уменьшить движение». На компьютере Flutter её не сообщает (только Android и iOS),
// поэтому читаем сами: macOS — NSWorkspace, Windows — SystemParametersInfo, Linux — настройка GNOME.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _Lookup = Pointer<Void> Function(Pointer<Utf8>);
typedef _Send = Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _SendBoolNative = Bool Function(Pointer<Void>, Pointer<Void>);
typedef _SendBool = bool Function(Pointer<Void>, Pointer<Void>);
typedef _ParametersNative = Int32 Function(Uint32, Uint32, Pointer<Int32>, Uint32);
typedef _Parameters = int Function(int, int, Pointer<Int32>, int);

/// true — человек просил систему двигать поменьше. Не узнали — false.
Future<bool> systemReducesMotion() async {
  try {
    if (Platform.isMacOS) return _mac();
    if (Platform.isWindows) return _windows();
    if (Platform.isLinux) {
      final result = await Process.run('gsettings', ['get', 'org.gnome.desktop.interface', 'enable-animations']);
      return '${result.stdout}'.trim() == 'false';
    }
  } on Object {
    // нет такой настройки — двигаемся как обычно
  }
  return false;
}

bool _mac() {
  final runtime = DynamicLibrary.process();
  final type = runtime.lookupFunction<_Lookup, _Lookup>('objc_getClass');
  final selector = runtime.lookupFunction<_Lookup, _Lookup>('sel_registerName');
  final send = runtime.lookupFunction<_Send, _Send>('objc_msgSend');
  final ask = runtime.lookupFunction<_SendBoolNative, _SendBool>('objc_msgSend');
  return using((arena) {
    final workspace = type('NSWorkspace'.toNativeUtf8(allocator: arena));
    if (workspace == nullptr) return false;
    final shared = send(workspace, selector('sharedWorkspace'.toNativeUtf8(allocator: arena)));
    return ask(shared, selector('accessibilityDisplayShouldReduceMotion'.toNativeUtf8(allocator: arena)));
  });
}

bool _windows() {
  const getClientAreaAnimation = 0x1042;
  final ask = DynamicLibrary.open('user32.dll').lookupFunction<_ParametersNative, _Parameters>('SystemParametersInfoW');
  return using((arena) {
    final on = arena<Int32>();
    return ask(getClientAreaAnimation, 0, on, 0) != 0 && on.value == 0;
  });
}
