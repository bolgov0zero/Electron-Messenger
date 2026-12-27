// Выбор окна для показа на macOS: картинки запрашиваются после списка и появляются по одной.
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
    await e.loadThumbs(e.sources!, (id) async {
      if (id == '2') throw StateError('окно закрыли');
      return id == '3' ? null : Uint8List.fromList([int.parse(id)]);
    });
    expect([for (final s in e.sources!) s.thumb?.first], [1, null, null]);
    expect((e.sources!.first.name, updates), ('окно 1', 1));
  });

  test('выбрали или закрыли — остальные не запрашиваются', () async {
    final e = engine();
    final asked = <String>[];
    await e.loadThumbs(e.sources!, (id) async {
      asked.add(id);
      e.cancelPicker();
      return Uint8List(1);
    });
    expect(asked, ['1']);
    expect(e.sources, isNull);
  });
}
