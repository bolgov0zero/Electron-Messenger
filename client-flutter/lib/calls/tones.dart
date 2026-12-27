import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';

import '../core/calls.dart';

// Гудки без звуковых файлов — те же тоны, что calls.js рисует в WebAudio: синус, плавное начало и конец.

const _rate = 44100;

/// Один сигнал: несколько пачек тонов. [bursts] — (начало, длительность) в секундах, [freqs] — частоты пачки.
Uint8List toneWav(List<double> freqs, List<(double, double)> bursts, double volume) {
  final length = bursts.map((b) => b.$1 + b.$2 + 0.05).reduce(max);
  final count = (length * _rate).round();
  final samples = Float64List(count);
  for (final (start, duration) in bursts) {
    final first = (start * _rate).round(), size = (duration * _rate).round(), attack = (0.03 * _rate).round();
    for (var i = 0; i < size && first + i < count; i++) {
      final gain = i < attack ? i / attack : 1 - (i - attack) / max(1, size - attack);
      for (final f in freqs) {
        samples[first + i] += sin(2 * pi * f * i / _rate) * gain * volume;
      }
    }
  }
  final data = ByteData(44 + count * 2);
  void tag(int at, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + count * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, _rate, Endian.little);
  data.setUint32(28, _rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, count * 2, Endian.little);
  for (var i = 0; i < count; i++) {
    data.setInt16(44 + i * 2, (samples[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

class PlayerTones implements CallTones {
  PlayerTones(this.dir);

  final Directory dir;
  Player? _player;
  Timer? _timer;

  File _file(String kind) {
    final file = File('${dir.path}${Platform.pathSeparator}tone-$kind.wav');
    if (!file.existsSync()) {
      file.writeAsBytesSync(switch (kind) {
        'in' => toneWav(const [880, 1175], const [(0, 0.32), (0.42, 0.32)], 0.07),
        'out' => toneWav(const [425], const [(0, 1)], 0.05),
        _ => toneWav(const [880, 1175], const [(0, 0.25)], 0.05),
      });
    }
    return file;
  }

  Future<void> _play(String kind) async {
    try {
      final player = _player ??= Player();
      await player.open(Media(_file(kind).path));
    } catch (_) {
      // Без звукового устройства звонок всё равно виден на экране
    }
  }

  @override
  void ring(String kind) {
    stop();
    unawaited(_play(kind));
    _timer = Timer.periodic(Duration(milliseconds: kind == 'in' ? 2400 : 3500), (_) => unawaited(_play(kind)));
  }

  @override
  void stop() {
    _timer?.cancel();
    _timer = null;
    final player = _player;
    if (player != null) unawaited(player.stop());
  }

  @override
  void beep() => unawaited(_play('beep'));
}
