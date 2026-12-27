// Выбор окна для показа: картинки запрашиваются после списка и появляются по одной.
import 'dart:typed_data';

import 'package:electron_messenger/calls/call_engine.dart';
import 'package:electron_messenger/calls/call_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  CallEngine engine() => CallEngine(PinnedCerts(), media: false)
    ..sources = [for (var i = 1; i <= 3; i++) ScreenSource('$i', 'окно $i', false, null)];

  test('картинки заполняются по одной; у окна без картинки и при ошибке остаётся пусто', () async {
    final e = engine();
    var updates = 0;
    e.addListener(() => updates++);
    await e.loadThumbs(e.sources!, (source) async {
      if (source.id == '2') throw StateError('окно закрыли');
      return source.id == '3' ? null : Uint8List.fromList([int.parse(source.id)]);
    });
    expect([for (final s in e.sources!) s.thumb?.first], [1, null, null]);
    expect((e.sources!.first.name, updates), ('окно 1', 1));
  });

  test('картинка из события ставится на своё место; пустая и чужая не портят список', () async {
    final e = engine();
    // Так отвечает Windows: на запрос пусто, картинка приходит следом событием
    await e.loadThumbs(e.sources!, (source) async => Uint8List(0));
    expect([for (final s in e.sources!) s.thumb], [null, null, null]);
    e.setThumb('2', Uint8List.fromList([7]));
    e.setThumb('2', Uint8List(0));
    e.setThumb('9', Uint8List.fromList([1]));
    expect([for (final s in e.sources!) s.thumb?.first], [null, 7, null]);
    e.cancelPicker();
    e.setThumb('2', Uint8List.fromList([7]));
  });

  test('выбрали или закрыли — остальные не запрашиваются', () async {
    final e = engine();
    final asked = <String>[];
    await e.loadThumbs(e.sources!, (source) async {
      asked.add(source.id);
      e.cancelPicker();
      return Uint8List(1);
    });
    expect(asked, ['1']);
    expect(e.sources, isNull);
  });
}
