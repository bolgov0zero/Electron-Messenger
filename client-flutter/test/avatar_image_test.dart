import 'dart:typed_data';

import 'package:electron_messenger/ui/design/avatar_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // Белый источник 8×4: берётся середина 4×4
  Uint8List white(int alpha) => Uint8List.fromList([for (var i = 0; i < 8 * 4; i++) ...[255, 255, 255, alpha]]);
  List<int> at(Uint8List p, int x, int y) => p.sublist((y * 48 + x) * 4, (y * 48 + x) * 4 + 4);

  test('круг: мягкий край, тёмная рамка, углы пустые', () {
    final p = avatarPixels(white(255), 8, 4, side: 48, radius: 24, ring: 1, from: Colors.red, to: Colors.red);
    expect(at(p, 0, 0), [0, 0, 0, 0]);
    expect(at(p, 24, 24), [255, 255, 255, 255]);
    expect(at(p, 24, 0)[0], closeTo(255 * (1 - avatarRing.a), 8)); // верхняя точка круга — рамка
    final partial = [for (var i = 3; i < p.length; i += 4) if (p[i] > 0 && p[i] < 255) p[i]];
    // круг симметричен, поэтому разных значений не так много, как пикселей на краю
    expect(partial.toSet().length, greaterThan(10));
  });

  test('квадратная аватарка комнаты: скруглённые углы и рамка по форме', () {
    final p = avatarPixels(white(255), 8, 4, side: 48, radius: 16, ring: 1, from: Colors.red, to: Colors.red);
    expect(at(p, 0, 0), [0, 0, 0, 0]);
    expect(at(p, 6, 6), [255, 255, 255, 255]); // у круга здесь уже пусто
    expect(at(p, 24, 0)[0], closeTo(255 * (1 - avatarRing.a), 8));
    expect(at(p, 0, 24)[0], closeTo(255 * (1 - avatarRing.a), 8));
  });

  test('буквы встают в середину по своему контуру, а не по полям строки', () {
    // нарисованное — прямоугольник в стороне от центра крупной картинки
    final ink = Uint8List(96 * 96 * 4);
    for (var y = 4; y < 36; y++) {
      for (var x = 8; x < 48; x++) {
        ink.fillRange((y * 96 + x) * 4, (y * 96 + x) * 4 + 4, 255);
      }
    }
    final out = Uint8List(24 * 24 * 4);
    centerInk(out, 24, ink, 96);
    final xs = [for (var x = 0; x < 24; x++) if (out[(12 * 24 + x) * 4 + 3] > 0) x];
    final ys = [for (var y = 0; y < 24; y++) if (out[(y * 24 + 12) * 4 + 3] > 0) y];
    expect((xs.first, xs.last, ys.first, ys.last), (7, 16, 8, 15));
  });

  test('прозрачные места закрываются градиентом', () {
    final p = avatarPixels(white(0), 8, 4, side: 48, radius: 24, ring: 1, from: const Color(0xFF102030), to: const Color(0xFF102030));
    expect(at(p, 24, 24), [16, 32, 48, 255]);
  });
}
