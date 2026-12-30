// Короткий сигнал о новом сообщении: синус 880 Гц, 0,3 с с затуханием (playNotificationSound). Звук проигрывает
// сама система: afplay на macOS, PlaySound на Windows, paplay или aplay на Linux.
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'app_shell.dart';

typedef _PlayNative = Int32 Function(Pointer<Utf16> name, IntPtr module, Uint32 flags);
typedef _Play = int Function(Pointer<Utf16> name, int module, int flags);

/// Сам сигнал в формате WAV (16 бит, моно, 44,1 кГц).
Uint8List toneWav() {
  const rate = 44100, seconds = .3, samples = 13230;
  final data = ByteData(44 + samples * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    final t = i / rate;
    // Громкость от 0,3 затухает по экспоненте до 0,001
    final gain = .3 * pow(.001 / .3, t / seconds);
    data.setInt16(44 + i * 2, (sin(2 * pi * 880 * t) * gain * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

File? _file;

Future<void> playNotificationSound() async {
  try {
    var file = _file;
    if (file == null || !file.existsSync()) {
      file = File('${Directory.systemTemp.path}${Platform.pathSeparator}electron-messenger-tone.wav')..writeAsBytesSync(toneWav());
      _file = file;
    }
    if (Platform.isIOS) {
      await shellCall('sound', {'path': file.path});
    } else if (Platform.isWindows) {
      final play = DynamicLibrary.open('winmm.dll').lookupFunction<_PlayNative, _Play>('PlaySoundW');
      final name = file.path.toNativeUtf16();
      // SND_FILENAME | SND_ASYNC | SND_NODEFAULT; строка живёт, пока звук читает файл, — не освобождаем сразу
      play(name, 0, 0x00020000 | 0x0001 | 0x0002);
    } else if (Platform.isMacOS) {
      await Process.start('afplay', [file.path], mode: ProcessStartMode.detached);
    } else {
      try {
        await Process.start('paplay', [file.path], mode: ProcessStartMode.detached);
      } on ProcessException {
        await Process.start('aplay', ['-q', file.path], mode: ProcessStartMode.detached);
      }
    }
  } catch (_) {
    // нет звука — не повод ронять клиент
  }
}
