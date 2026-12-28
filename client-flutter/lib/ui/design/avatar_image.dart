// Фото для аватарки, готовое к выводу пиксель в пиксель: уменьшено усреднением до нужного размера, край и тёмная
// рамка посчитаны по точкам. Уменьшать 256×256 в 5 раз и резать круг при выводе выходит мыльно и ступеньками.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../core/media_cache.dart';

/// Рамка по краю фото, толщиной в точку интерфейса.
const avatarRing = Color(0x59000000);

class AvatarImage extends ImageProvider<AvatarImage> {
  const AvatarImage(this.url, {required this.side, required this.radius, required this.dpr, required this.from, required this.to});

  final String url;

  /// Сторона и скругление в пикселях экрана.
  final int side;
  final double radius;
  final double dpr;

  /// Градиент под прозрачными местами.
  final Color from, to;

  @override
  Future<AvatarImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(AvatarImage key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(() async {
        try {
          return ImageInfo(image: await _load(), scale: dpr);
        } catch (_) {
          // Неудачу не запоминаем: в следующий раз попробуем снова
          PaintingBinding.instance.imageCache.evict(key);
          rethrow;
        }
      }());

  Future<ui.Image> _load() async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await media.bytes(Uri.parse(url), MediaKind.other, MediaTier.small));
    // Аватарка бывает какой угодно: огромную сначала уменьшает сам разбор
    final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (width, height) {
      final short = math.min(width, height);
      return short <= 1024 ? const ui.TargetImageSize() : ui.TargetImageSize(width: width * 1024 ~/ short, height: height * 1024 ~/ short);
    });
    final source = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = (await source.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    final pixels = avatarPixels(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), source.width, source.height,
        side: side, radius: radius, ring: dpr, from: from, to: to);
    source.dispose();
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, side, side, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  @override
  bool operator ==(Object other) =>
      other is AvatarImage && other.url == url && other.side == side && other.radius == radius && other.dpr == dpr && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(url, side, radius, dpr, from, to);
}

/// Середина картинки [rgba] (как BoxFit.cover), уменьшенная до [side]×[side]: круг или скруглённый квадрат
/// с рамкой шириной [ring] пикселей. Цвета на выходе умножены на прозрачность.
Uint8List avatarPixels(Uint8List rgba, int width, int height,
    {required int side, required double radius, required double ring, required Color from, required Color to}) {
  final short = math.min(width, height);
  final left = (width - short) / 2, top = (height - short) / 2, step = short / side;
  final out = Uint8List(side * side * 4);
  final half = side / 2, r = math.min(radius, half);
  // Расстояние до края фигуры: внутри отрицательное
  double edge(double x, double y) {
    final qx = (x - half).abs() - (half - r), qy = (y - half).abs() - (half - r);
    final ox = math.max(qx, 0.0), oy = math.max(qy, 0.0);
    return math.sqrt(ox * ox + oy * oy) + math.min(math.max(qx, qy), 0.0) - r;
  }

  const k = 8; // у края пиксель считается по 8×8 точкам
  for (var y = 0; y < side; y++) {
    final y0 = top + y * step, y1 = y0 + step;
    for (var x = 0; x < side; x++) {
      final center = edge(x + .5, y + .5);
      if (center > 1) continue; // целиком снаружи
      var cover = 1.0, rim = 0.0;
      if (center > -ring - 1) {
        var inside = 0, onRing = 0;
        for (var j = 0; j < k; j++) {
          for (var i = 0; i < k; i++) {
            final d = edge(x + (i + .5) / k, y + (j + .5) / k);
            if (d > 0) continue;
            inside++;
            if (d > -ring) onRing++;
          }
        }
        if (inside == 0) continue;
        cover = inside / (k * k);
        rim = onRing / inside;
      }
      // Среднее по всем пикселям источника под этим пикселем, с долями по краям
      final x0 = left + x * step, x1 = x0 + step;
      var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0, area = 0.0;
      for (var sy = y0.floor(); sy < y1 && sy < height; sy++) {
        final h = math.min(y1, sy + 1.0) - math.max(y0, sy.toDouble());
        for (var sx = x0.floor(); sx < x1 && sx < width; sx++) {
          final w = h * (math.min(x1, sx + 1.0) - math.max(x0, sx.toDouble()));
          final at = (sy * width + sx) * 4;
          final a = w * rgba[at + 3] / 255;
          red += rgba[at] * a;
          green += rgba[at + 1] * a;
          blue += rgba[at + 2] * a;
          alpha += a;
          area += w;
        }
      }
      final t = (x + y + 1) / (2 * side), solid = alpha / area;
      final shade = 1 - rim * avatarRing.a;
      int channel(double sum, double a, double b) => ((sum / area + 255 * (a + (b - a) * t) * (1 - solid)) * shade * cover).round().clamp(0, 255);
      final at = (y * side + x) * 4;
      out[at] = channel(red, from.r, to.r);
      out[at + 1] = channel(green, from.g, to.g);
      out[at + 2] = channel(blue, from.b, to.b);
      out[at + 3] = (cover * 255).round();
    }
  }
  return out;
}
