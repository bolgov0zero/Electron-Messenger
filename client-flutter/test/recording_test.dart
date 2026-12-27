import 'dart:async';

import 'package:electron_messenger/core/recording.dart';
import 'package:flutter_test/flutter_test.dart';

class _Mic implements Microphone {
  _Mic(this.log, {this.permit = true, this.opening});

  final List<String> log;
  final bool permit;
  final Completer<void>? opening;

  @override
  Future<bool> allowed() async => permit;
  @override
  Future<void> start(String path) async {
    await opening?.future;
    log.add('start');
  }

  @override
  Future<double> peak() async => .5;
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> cancel() async => log.add('cancel');
  @override
  Future<void> dispose() async {}
}

void main() {
  late List<String> log, hints;
  late List<VoiceRecord> sent;
  late Duration now;

  setUp(() {
    log = [];
    hints = [];
    sent = [];
    now = Duration.zero;
  });

  VoiceRecording recording({bool permit = true, Completer<void>? opening}) => VoiceRecording(
        microphone: () => _Mic(log, permit: permit, opening: opening),
        file: () => 'voice.m4a',
        onSend: sent.add,
        say: hints.add,
        clock: () => now,
      );

  Future<void> pause() => Future<void>.delayed(const Duration(milliseconds: 180));
  void pass(int ms) => now += Duration(milliseconds: ms);

  test('удержание и отпускание отправляют запись', () async {
    final r = recording();
    await r.press();
    pass(100);
    await pause();
    pass(1900);
    r.release();
    await pause();
    expect(sent.single.seconds, 2);
    expect(sent.single.wave.length, voiceWaveBars);
    expect(sent.single.wave.reduce((a, b) => a > b ? a : b), 31);
    expect(log, ['start', 'stop']);
    expect(r.active, isFalse);
    expect(hints, isEmpty);
  });

  test('короткое нажатие и слишком короткая запись не отправляются', () async {
    final r = recording();
    await r.press();
    pass(300);
    r.release();
    await r.press();
    pass(700);
    r.release();
    await pause();
    expect(sent, isEmpty);
    expect(hints, ['Удерживайте микрофон, чтобы записать голосовое', 'Слишком короткое — запись не отправлена']);
  });

  test('влево — отмена, вверх — закрепление', () async {
    final r = recording();
    await r.press();
    pass(2000);
    r.drag(-130, 0);
    expect(r.willCancel, isTrue);
    r.release();
    await pause();
    expect(sent, isEmpty);
    expect(r.cancelled, 1);

    await r.press();
    r.drag(0, -85);
    expect(r.locked, isTrue);
    r.release();
    expect(r.active, isTrue, reason: 'закреплённая запись идёт и без кнопки');
    pass(3000);
    await r.finish(send: true);
    expect(sent.single.seconds, 3);
  });

  test('отпустили, пока открывался микрофон, и нет доступа', () async {
    final opening = Completer<void>();
    final r = recording(opening: opening);
    final pressed = r.press();
    r.release();
    opening.complete();
    await pressed;
    expect(r.active, isFalse);
    expect(log, ['start', 'cancel']);
    expect(hints.single, 'Удерживайте микрофон, чтобы записать голосовое');

    hints.clear();
    await recording(permit: false).press();
    expect(hints.single, 'Нет доступа к микрофону — разрешите его в настройках');
  });

  test('огибающая тихой записи не раздувается', () {
    expect(makeWave([]), List.filled(voiceWaveBars, 4));
    expect(makeWave(List.filled(100, .05)).first, 10);
    expect(makeWave([0, 0, 1]).last, 31);
  });
}
