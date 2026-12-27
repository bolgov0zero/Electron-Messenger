// DPAPI-NG: зашифрованное для учётной записи домена открывается под ней на любом компьютере этого домена.
// Нужно для профиля HA: человек садится за другой компьютер, а ключ лежит на его сетевом диске.
// Вне домена шифрование на SID не проходит — тогда вызывающий шифрует обычным DPAPI.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const _silent = 0x40; // NCRYPT_SILENT_FLAG: никаких окон

typedef _Create = int Function(Pointer<Utf16> rule, int flags, Pointer<IntPtr> descriptor);
typedef _Protect = int Function(
    int descriptor, int flags, Pointer<Uint8> data, int length, Pointer<Void> para, int window, Pointer<Pointer<Uint8>> out, Pointer<Uint32> outLength);
typedef _Unprotect = int Function(
    Pointer<IntPtr> descriptor, int flags, Pointer<Uint8> data, int length, Pointer<Void> para, int window, Pointer<Pointer<Uint8>> out, Pointer<Uint32> outLength);

final _ncrypt = DynamicLibrary.open('ncrypt.dll');
final _kernel = DynamicLibrary.open('kernel32.dll');
final _advapi = DynamicLibrary.open('advapi32.dll');

void _free(Pointer<NativeType> memory) =>
    _kernel.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree')(memory.cast());

String _status(int status) => '0x${(status & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}';

/// SID пользователя, под которым запущен клиент.
String currentUserSid() => using((arena) {
      final process = _kernel.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess')();
      final openToken = _advapi.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<IntPtr>), int Function(int, int, Pointer<IntPtr>)>('OpenProcessToken');
      final information = _advapi.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
          int Function(int, int, Pointer<Void>, int, Pointer<Uint32>)>('GetTokenInformation');
      final toText = _advapi.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Pointer<Utf16>>), int Function(Pointer<Void>, Pointer<Pointer<Utf16>>)>(
          'ConvertSidToStringSidW');
      final close = _kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      final token = arena<IntPtr>();
      if (openToken(process, 8 /* TOKEN_QUERY */, token) == 0) throw StateError('не открыть токен пользователя');
      try {
        // TOKEN_USER начинается с указателя на SID
        final buffer = arena<Uint8>(256), length = arena<Uint32>();
        if (information(token.value, 1 /* TokenUser */, buffer.cast(), 256, length) == 0) throw StateError('не прочитать SID пользователя');
        final text = arena<Pointer<Utf16>>();
        if (toText(buffer.cast<Pointer<Void>>().value, text) == 0) throw StateError('не записать SID строкой');
        final sid = text.value.toDartString();
        _free(text.value);
        return sid;
      } finally {
        close(token.value);
      }
    });

/// Зашифровать по правилу DPAPI-NG, например «SID=S-1-5-21-…».
Uint8List ngProtect(Uint8List input, String rule) => using((arena) {
      final create = _ncrypt.lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Pointer<IntPtr>), _Create>('NCryptCreateProtectionDescriptor');
      final protect = _ncrypt.lookupFunction<
          Int32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint32, Pointer<Void>, IntPtr, Pointer<Pointer<Uint8>>, Pointer<Uint32>), _Protect>('NCryptProtectSecret');
      final close = _ncrypt.lookupFunction<Int32 Function(IntPtr), int Function(int)>('NCryptCloseProtectionDescriptor');
      final descriptor = arena<IntPtr>();
      var status = create(rule.toNativeUtf16(allocator: arena), 0, descriptor);
      if (status != 0) throw StateError('DPAPI-NG: правило не принято (${_status(status)})');
      try {
        final data = arena<Uint8>(input.length)..asTypedList(input.length).setAll(0, input);
        final out = arena<Pointer<Uint8>>(), length = arena<Uint32>();
        status = protect(descriptor.value, _silent, data, input.length, nullptr, 0, out, length);
        if (status != 0) throw StateError('DPAPI-NG: не зашифровал (${_status(status)})');
        final result = Uint8List.fromList(out.value.asTypedList(length.value));
        _free(out.value);
        return result;
      } finally {
        close(descriptor.value);
      }
    });

Uint8List ngUnprotect(Uint8List input) => using((arena) {
      final unprotect = _ncrypt.lookupFunction<
          Int32 Function(Pointer<IntPtr>, Uint32, Pointer<Uint8>, Uint32, Pointer<Void>, IntPtr, Pointer<Pointer<Uint8>>, Pointer<Uint32>),
          _Unprotect>('NCryptUnprotectSecret');
      final data = arena<Uint8>(input.length)..asTypedList(input.length).setAll(0, input);
      final out = arena<Pointer<Uint8>>(), length = arena<Uint32>();
      final status = unprotect(nullptr, _silent, data, input.length, nullptr, 0, out, length);
      if (status != 0) throw StateError('DPAPI-NG: не расшифровал (${_status(status)})');
      final result = Uint8List.fromList(out.value.asTypedList(length.value));
      _free(out.value);
      return result;
    });
