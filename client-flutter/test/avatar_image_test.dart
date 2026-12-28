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

  test('прозрачные места закрываются градиентом', () {
    final p = avatarPixels(white(0), 8, 4, side: 48, radius: 24, ring: 1, from: const Color(0xFF102030), to: const Color(0xFF102030));
    expect(at(p, 24, 24), [16, 32, 48, 255]);
  });
}
