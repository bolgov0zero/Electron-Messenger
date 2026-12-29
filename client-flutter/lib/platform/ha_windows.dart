// Windows-часть «Высокой доступности»: настройка в ProgramData (одна на компьютер),
// список дисков и папка пользователя на выбранном диске.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../core/ha.dart';
import 'dpapi_ng.dart';
import 'key_vault.dart';

File? haConfigFile() {
  final data = Platform.isWindows ? Platform.environment['PROGRAMDATA'] : null;
  return data == null ? null : File('$data\\Electron\\ha-config.json');
}

/// Буква выбранного диска или null — режим выключен.
String? haDrive() {
  try {
    final drive = (jsonDecode(haConfigFile()!.readAsStringSync()) as Map)['drive'];
    return drive is String && RegExp(r'^[A-Za-z]$').hasMatch(drive) ? drive : null;
  } catch (_) {
    return null;
  }
}

/// true — записано; применяется после перезапуска.
bool setHaDrive(String? drive) {
  final file = haConfigFile();
  if (file == null) return false;
  try {
    if (drive == null) {
      if (file.existsSync()) file.deleteSync();
    } else {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode({'drive': drive}), flush: true);
    }
    return true;
  } on FileSystemException {
    return false;
  }
}

String _folderSafe(String name) => name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

HaDisk? openHaDisk({void Function(String)? log}) {
  final drive = haDrive();
  if (drive == null) return null;
  var user = _folderSafe(Platform.environment['USERNAME'] ?? '');
  if (user.isEmpty) user = 'user';
  final domain = _folderSafe(Platform.environment['USERDOMAIN'] ?? '');
  String? sid;
  if (domain.isNotEmpty && domain.toUpperCase() != (Platform.environment['COMPUTERNAME'] ?? '').toUpperCase()) {
    try {
      sid = currentUserSid();
    } catch (e) {
      log?.call('ОШИБКА · Диск: Учётная запись домена не определена: $e');
    }
  }
  String? holder;
  try {
    holder = haOwnerFile(Directory('$drive:\\Electron\\$user')).readAsStringSync().trim();
  } on FileSystemException {
    // папку ещё никто не занял
  }
  return HaDisk(
    Directory('$drive:\\Electron\\${haFolderName(user, domain, holder: holder, sid: sid)}'),
    log: log,
    owner: sid,
    // Обращение к контроллеру домена может занять время, поэтому не в потоке окна
    seal: (plain) async {
      try {
        final sealed = await Isolate.run(() => ngProtect(utf8.encode(plain), 'SID=${currentUserSid()}'));
        return (haRoaming, base64Encode(sealed));
      } catch (e) {
        log?.call('Диск: Ключ профиля привязан к этому компьютеру: $e');
        return ('dpapi', base64Encode(dpapi(utf8.encode(plain), protect: true)));
      }
    },
    open: (kind, data) async {
      try {
        if (kind == haRoaming) {
          final sealed = base64Decode(data);
          return utf8.decode(await Isolate.run(() => ngUnprotect(sealed)));
        }
        if (kind == 'dpapi') return utf8.decode(dpapi(base64Decode(data), protect: false));
      } catch (e) {
        log?.call('ОШИБКА · Диск: Ключ профиля не расшифрован: $e');
      }
      return null;
    },
  );
}

List<Drive> listDrives() {
  if (!Platform.isWindows) return const [];
  final kernel = DynamicLibrary.open('kernel32.dll');
  final mask = kernel.lookupFunction<Uint32 Function(), int Function()>('GetLogicalDrives')();
  final type = kernel.lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetDriveTypeW');
  final volume = kernel.lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Utf16>, Uint32),
      int Function(Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Utf16>, int)>('GetVolumeInformationW');
  final errors = kernel.lookupFunction<Uint32 Function(Uint32), int Function(int)>('SetErrorMode');
  // Пустой привод не должен открывать системное окно «вставьте диск»
  final previous = errors(1);
  try {
    return using((arena) => [
          for (var i = 0; i < 26; i++)
            if (mask & (1 << i) != 0)
              () {
                final letter = String.fromCharCode(65 + i);
                final root = '$letter:\\'.toNativeUtf16(allocator: arena);
                final name = arena<Uint16>(261).cast<Utf16>();
                final found = volume(root, name, 260, nullptr, nullptr, nullptr, nullptr, 0) != 0;
                final kind = const {2: 'removable', 3: 'local', 4: 'network', 5: 'optical'}[type(root)] ?? 'other';
                return Drive(letter, found ? name.toDartString() : '', kind);
              }(),
        ]);
  } finally {
    errors(previous);
  }
}
