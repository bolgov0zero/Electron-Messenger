// Картинка с сервера через кэш на диске (media_cache.dart) вместо Image.network, который хранит только в памяти.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../core/media_cache.dart';

class CachedImage extends ImageProvider<CachedImage> {
  const CachedImage(this.url, this.kind, [this.tier = MediaTier.normal, this.from]);

  final String url;
  /// Откуда качать, если не по [url] (GIF через сервер). В кэше на диске картинка всё равно лежит под [url].
  final Uri? from;
  final MediaKind kind;
  final MediaTier tier;

  @override
  Future<CachedImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedImage key, ImageDecoderCallback decode) => MultiFrameImageStreamCompleter(
        codec: () async {
          try {
            return await decode(await ui.ImmutableBuffer.fromUint8List(await media.bytes(Uri.parse(url), kind, tier, from)));
          } catch (_) {
            // Неудачу не запоминаем: в следующий раз попробуем снова
            PaintingBinding.instance.imageCache.evict(key);
            rethrow;
          }
        }(),
        scale: 1,
      );

  @override
  bool operator ==(Object other) => other is CachedImage && other.url == url && other.from == from;

  @override
  int get hashCode => Object.hash(url, from);
}
