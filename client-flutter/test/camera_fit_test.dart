// Вертикальное видео с телефона в широком окне не обрезается.
import 'package:electron_messenger/calls/call_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('вертикальный кадр в широком окне — целиком, остальное — на всё место', () {
    const wide = Size(800, 500), tall = Size(300, 500);
    expect(cameraFit(360 / 640, wide), VideoViewFit.contain);
    expect(cameraFit(360 / 640, tall), VideoViewFit.cover);
    expect(cameraFit(640 / 360, wide), VideoViewFit.cover);
    expect(cameraFit(640 / 360, tall), VideoViewFit.cover);
    // Пока кадров нет, проигрыватель отвечает 1
    expect(cameraFit(1, wide), VideoViewFit.cover);
  });
}
