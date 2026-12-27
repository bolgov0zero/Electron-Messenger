import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../ui/design/tokens.dart';
import 'bridge.dart';
import 'call_engine.dart';

// Рамка и плашка «Вы показываете экран / окно» (shareframe.js и share.html). Окна над всеми остальными ставит система
// (app/callwin: shareStart, shareStop), а саму плашку рисуем здесь — шрифтом и цветами клиента — и отдаём картинкой.

/// Плашка: картинка в точках экрана и место кнопки «Остановить» на ней (в логических точках).
Future<({ByteData pixels, ui.Image image, Rect button})> drawSharePill(String window, double scale) async {
  TextPainter text(String value, TextStyle style, double max) =>
      TextPainter(text: TextSpan(text: value, style: style), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')..layout(maxWidth: max);
  final stop = text('Остановить', uiText(12.5, 600, Colors.white), 200);
  final buttonWidth = stop.width.ceilToDouble() + 28;
  final rest = 16 + 8 + 10 + 10 + buttonWidth + 6;
  final label = text(window.isEmpty ? 'Вы показываете экран' : 'Вы показываете окно «$window»', uiText(13, 600, const Color(0xFFEEF2F6)), 432 - rest);
  final width = (label.width.ceilToDouble() + rest).clamp(0.0, 432.0);
  const height = 44.0;
  final button = Rect.fromLTWH(width - 6 - buttonWidth, 6, buttonWidth, 32);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, width, height), const Radius.circular(16)), Paint()..color = const Color(0xFF18202A));
  canvas.drawCircle(const Offset(20, height / 2), 4, Paint()..color = const Color(0xFF3FD573));
  label.paint(canvas, Offset(34, (height - label.height) / 2));
  canvas.drawRRect(RRect.fromRectAndRadius(button, const Radius.circular(12)), Paint()..color = const Color(0xFFEF6F6F));
  stop.paint(canvas, Offset(button.left + (button.width - stop.width) / 2, button.top + (button.height - stop.height) / 2));
  final image = await recorder.endRecording().toImage((width * scale).round(), (height * scale).round());
  final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  return (pixels: pixels, image: image, button: button);
}

class ShareOverlay {
  var _wanted = 0;

  /// Показать рамку и плашку для того, что сейчас транслируется.
  Future<void> show(ScreenSource source) async {
    final turn = ++_wanted;
    final scale = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    final name = source.screen ? '' : source.name.substring(0, source.name.length.clamp(0, 60));
    final pill = await drawSharePill(name, scale);
    // Пока рисовали, показ могли уже выключить
    if (turn != _wanted) return;
    final path = Platform.environment['CHAT_SMOKE_PILL'];
    if (path != null) {
      final png = await pill.image.toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    }
    try {
      final placed = await nativeWindow.invokeMethod<Object?>('shareStart', {
        'window': !source.screen,
        'id': source.id,
        'pill': pill.pixels.buffer.asUint8List(),
        'width': pill.image.width,
        'height': pill.image.height,
        'scale': scale,
        'bx': pill.button.left,
        'by': pill.button.top,
        'bw': pill.button.width,
        'bh': pill.button.height,
      });
      if (path != null) stdout.writeln('SMOKE плашка показа: $placed');
    } catch (_) {
      // нет оверлея — показ экрана идёт и без него
    }
  }

  Future<void> hide() async {
    _wanted++;
    try {
      await nativeWindow.invokeMethod('shareStop');
    } catch (_) {}
  }
}
