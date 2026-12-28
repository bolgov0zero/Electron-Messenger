// Запись голосового удержанием кнопки (voice.js): пороги, огибающая громкости и состояния жеста.
// Микрофон отделён от логики, чтобы её можно было проверять без него.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

const voiceWaveBars = 48, voiceMaxSeconds = 600, voiceMinSeconds = 0.8, voiceHoldMin = Duration(milliseconds: 500);
const voiceCancelDx = 110.0, voiceLockDy = 80.0;

abstract class Microphone {
  Future<bool> allowed();
  Future<void> start(String path);
  /// Пиковая громкость 0…1.
  Future<double> peak();
  Future<void> stop();
  Future<void> cancel();
  Future<void> dispose();
}

class SystemMicrophone implements Microphone {
  final _recorder = AudioRecorder();

  @override
  Future<bool> allowed() => _recorder.hasPermission();

  // AAC в m4a понимают все клиенты и принимает сервер. Шумо- и эхоподавление выключены, как в нынешнем клиенте: с ними звук
  // «как из бочки»; на macOS автоусиление включает и эхоподавление, поэтому там его нет
  @override
  Future<void> start(String path) => _recorder.start(
        RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 48000, numChannels: 1, autoGain: !Platform.isMacOS),
        path: path,
      );

  @override
  Future<double> peak() async {
    final db = (await _recorder.getAmplitude()).current;
    return db.isFinite ? pow(10, min(0, db) / 20).toDouble() : 0;
  }

  @override
  Future<void> stop() => _recorder.stop();

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Огибающая громкости → 48 столбиков 2…31 (самый громкий момент — 31).
List<int> makeWave(List<double> samples) {
  if (samples.isEmpty) return List.filled(voiceWaveBars, 4);
  final peak = max(0.15, samples.reduce(max));
  return [
    for (var i = 0; i < voiceWaveBars; i++)
      () {
        final a = i * samples.length ~/ voiceWaveBars, b = max(a + 1, (i + 1) * samples.length ~/ voiceWaveBars);
        var m = 0.0;
        for (var j = a; j < b && j < samples.length; j++) {
          m = max(m, samples[j]);
        }
        return max(2, (min(1, m / peak) * 31).round());
      }(),
  ];
}

class VoiceRecord {
  const VoiceRecord(this.path, this.seconds, this.wave);

  final String path;
  final double seconds;
  final List<int> wave;
}

/// Запись, готовая к отправке: куда и с чем (ответ) она уходит.
typedef UnsentVoice = ({int chatId, VoiceRecord record, Map<String, dynamic> extra, Map<String, dynamic> view});

class VoiceRecording extends ChangeNotifier {
  VoiceRecording({required this.microphone, required this.file, required this.onSend, required this.say, Duration Function()? clock})
      : _clock = clock ?? _stopwatch();

  final Microphone Function() microphone;
  /// Куда писать очередную запись.
  final String Function() file;
  final void Function(VoiceRecord record) onSend;
  /// Короткая подсказка над кнопкой.
  final void Function(String text) say;
  final Duration Function() _clock;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  var active = false, locked = false, holding = false;
  /// Утянули влево: отпускание отменит запись.
  var willCancel = false;
  /// Смещение кнопки от места нажатия (только влево и вверх).
  var dx = 0.0, dy = 0.0;
  var level = 0.0, seconds = 0.0;
  final samples = <double>[];
  /// Растёт при каждой отмене — для значка корзины.
  var cancelled = 0;

  Microphone? _mic;
  String? _path;
  Timer? _timer;
  var _pressed = Duration.zero, _started = Duration.zero, _lastSample = Duration.zero;
  var _serial = 0;
  var _ticking = false;

  double get lockProgress => min(1, -dy / voiceLockDy);

  Future<void> press() async {
    if (active) return;
    final serial = ++_serial;
    active = holding = true;
    locked = willCancel = false;
    dx = dy = level = seconds = 0;
    samples.clear();
    _pressed = _clock();
    notifyListeners();
    final mic = microphone();
    try {
      if (!await mic.allowed()) throw const _Denied();
      if (serial != _serial) return unawaited(mic.dispose());
      final path = file();
      await mic.start(path);
      // Пока открывался микрофон, кнопку отпустили или запись отменили
      if (serial != _serial || (!holding && !locked)) {
        await mic.cancel();
        await mic.dispose();
        if (serial == _serial) {
          _reset();
          say('Удерживайте микрофон, чтобы записать голосовое');
        }
        return;
      }
      _mic = mic;
      _path = path;
      _started = _lastSample = _clock();
      _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
    } catch (e) {
      unawaited(mic.dispose());
      if (serial != _serial) return;
      _reset();
      say(e is _Denied ? 'Нет доступа к микрофону — разрешите его в настройках' : 'Не удалось начать запись');
    }
  }

  Future<void> _tick() async {
    final mic = _mic;
    if (mic == null || _ticking) return;
    _ticking = true;
    try {
      final peak = await mic.peak();
      if (mic != _mic) return;
      // Пик речи в несколько раз выше среднего — отсюда множитель
      level += (min(1.0, peak * 1.3) - level) * 0.4;
      final now = _clock();
      seconds = (now - _started).inMicroseconds / 1e6;
      if (now - _lastSample >= const Duration(milliseconds: 80)) {
        _lastSample = now;
        samples.add(level);
      }
      notifyListeners();
      if (seconds >= voiceMaxSeconds) await finish(send: true);
    } finally {
      _ticking = false;
    }
  }

  /// Движение удерживаемой кнопки от места нажатия.
  void drag(double x, double y) {
    if (!active || !holding || locked) return;
    dx = min(0, x);
    dy = min(0, y);
    willCancel = dx < -voiceCancelDx;
    if (lockProgress >= 1 && !willCancel) {
      locked = true;
      dx = dy = 0;
      say('Запись зафиксирована — можно отпустить');
    }
    notifyListeners();
  }

  void release({bool interrupted = false}) {
    if (!holding) return;
    holding = false;
    if (locked) return notifyListeners();
    // Микрофон ещё открывается — press() сам отменит запись, увидев, что кнопку отпустили
    if (_mic == null) return notifyListeners();
    if (interrupted || willCancel) {
      cancel();
    } else if (_clock() - _pressed < voiceHoldMin) {
      cancel('Удерживайте микрофон, чтобы записать голосовое');
    } else {
      unawaited(finish(send: true));
    }
  }

  void cancel([String? message]) {
    if (!active) return;
    _serial++;
    final mic = _mic;
    _reset();
    cancelled++;
    notifyListeners();
    if (mic != null) unawaited(mic.cancel().whenComplete(mic.dispose));
    if (message != null) say(message);
  }

  Future<void> finish({required bool send}) async {
    if (!active) return;
    final mic = _mic, path = _path;
    if (!send || mic == null || path == null) return cancel();
    final duration = min(voiceMaxSeconds.toDouble(), (_clock() - _started).inMicroseconds / 1e6);
    if (duration < voiceMinSeconds) return cancel('Слишком короткое — запись не отправлена');
    final wave = makeWave(samples);
    _serial++;
    _reset();
    try {
      await mic.stop();
      onSend(VoiceRecord(path, duration, wave));
    } catch (_) {
      say('Не удалось отправить голосовое');
    } finally {
      unawaited(mic.dispose());
    }
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _mic = null;
    _path = null;
    active = locked = holding = willCancel = false;
    dx = dy = level = seconds = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _serial++;
    _timer?.cancel();
    final mic = _mic;
    _mic = null;
    active = false;
    if (mic != null) unawaited(mic.cancel().whenComplete(mic.dispose));
    super.dispose();
  }
}

class _Denied implements Exception {
  const _Denied();
}
