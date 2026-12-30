// Вложения в пузыре: фото и видео плиткой или сеткой, файлы строками, голосовое с волной (app.js, voice.js).
// Размеры и цвета сняты с нынешнего клиента.
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/attachment.dart';
import '../core/audio.dart';
import '../core/downloads.dart';
import '../core/gif.dart';
import '../core/media_cache.dart';
import '../core/secret_chats.dart';
import '../platform/open_url.dart';
import 'cached_image.dart';
import 'design/motion.dart';
import 'design/controls.dart';
import 'design/emoji.dart' show Line;
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'viewer.dart';

const _playIcon = AppIcon('<polygon points="6 3 20 12 6 21 6 3" fill="currentColor"/>');
const _pauseIcon = AppIcon('<rect x="6" y="4" width="4" height="16" rx="1" fill="currentColor"/><rect x="14" y="4" width="4" height="16" rx="1" fill="currentColor"/>');
const _fileIcon = AppIcon('<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/>');
const _downloadIcon = AppIcon('<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/>');

/// Размеры кадров без width/height в сообщении: узнаём при первой загрузке и помним, чтобы лента не прыгала.
final _sizes = <String, Size>{};

Size? _sizeOf(Att a) => a.width > 0 && a.height > 0 ? Size(a.width, a.height) : _sizes[a.url];

/// Ширина пузыря с одним кадром и подписью (bubble-fit) — и без подписи.
double mediaWidth(List<Att> items, {required bool bare}) {
  if (items.length > 1) return 300;
  final size = _sizeOf(items.single);
  if (size == null) return 280;
  return bare ? max(96, min(280, size.width)) : max(180, min(280, size.width.roundToDouble()));
}

/// Плитки сетки по числу вложений: прямоугольники в поле шириной 300 (.bubble-grid.nN).
List<Rect> gridRects(int n) {
  const w = 300.0, g = 2.0;
  Rect r(double x, double y, double width, double height) => Rect.fromLTWH(x, y, width, height);
  switch (n) {
    case 2:
      return [r(0, 0, 149, 150), r(151, 0, 149, 150)];
    case 3:
      const big = (w - g) * 2 / 3, small = (w - g) / 3;
      return [r(0, 0, big, 200), r(big + g, 0, small, 99), r(big + g, 101, small, 99)];
    case 4:
      return [r(0, 0, 149, 149), r(151, 0, 149, 149), r(0, 151, 149, 149), r(151, 151, 149, 149)];
    case 5:
      const third = (w - 2 * g) / 3;
      return [r(0, 0, 149, 124), r(151, 0, 149, 124), for (var i = 0; i < 3; i++) r(i * (third + g), 126, third, 124)];
    case 6:
      const third = (w - 2 * g) / 3;
      return [for (var i = 0; i < 6; i++) r((i % 3) * (third + g), (i ~/ 3) * 101, third, 99)];
    default:
      const third = (w - 2 * g) / 3;
      final rest = n % 3;
      final full = n - (rest == 1 ? 1 : (rest == 2 ? 2 : 0));
      final result = [for (var i = 0; i < full; i++) r((i % 3) * (third + g), (i ~/ 3) * (third + g), third, third)];
      final y = (full ~/ 3) * (third + g);
      if (rest == 1) result.add(r(0, y, w, 100));
      if (rest == 2) result.addAll([r(0, y, 149, 149 * 2 / 3), r(151, y, 149, 149 * 2 / 3)]);
      return result;
  }
}

/// Один кадр или сетка; радиусы задаёт пузырь.
class MediaBlock extends StatefulWidget {
  const MediaBlock({super.key, required this.account, required this.items, required this.width, required this.onOpen, required this.claim});

  final AccountSession account;
  final List<Att> items;
  final double width;
  final ValueChanged<Att> onOpen;
  final VoidCallback claim;

  @override
  State<MediaBlock> createState() => _MediaBlockState();
}

class _MediaBlockState extends State<MediaBlock> {
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(MediaBlock old) {
    super.didUpdateWidget(old);
    if (old.items.first.url != widget.items.first.url) _measure();
  }

  void _measure() {
    _stop();
    final a = widget.items.first;
    final path = a.isVideo ? a.thumb : a.previewPath;
    if (widget.items.length > 1 || _sizeOf(a) != null || path.isEmpty) return;
    final url = widget.account.fileUrl(path);
    if (url == null) return;
    _stream = attImage(widget.account, a, url).resolve(ImageConfiguration.empty);
    _listener = ImageStreamListener((info, _) {
      _sizes[a.url] = Size(info.image.width.toDouble(), info.image.height.toDouble());
      if (mounted) setState(() {});
    }, onError: (_, _) {});
    _stream!.addListener(_listener!);
  }

  void _stop() {
    if (_listener != null) _stream?.removeListener(_listener!);
    _listener = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  Widget _tile(Tokens t, Att a, double width, double height, {required bool grid}) {
    // У видео кадр — миниатюра сервера; без ffmpeg на сервере её нет
    final path = a.isVideo ? a.thumb : a.previewPath;
    final url = path.isEmpty ? null : widget.account.fileUrl(path);
    final density = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: a.isVideo ? 'Открыть видео' : 'Открыть изображение',
      child: MouseRegion(
        cursor: SystemMouseCursors.zoomIn,
        child: Listener(
          onPointerDown: (_) => widget.claim(),
          child: Builder(builder: (context) => GestureDetector(
            onTap: () {
              // Просмотр вырастет из этой плитки
              if (url != null && !a.isVideo) {
                ViewerOrigin.tapped(context, ResizeImage(attImage(widget.account, a, url), width: (max(width, height) * density * 1.5).round()), size: _sizeOf(a));
              }
              widget.onOpen(a);
            },
            child: Container(
              width: width,
              height: height,
              color: t.hover,
              child: Stack(fit: StackFit.expand, children: [
                if (url != null)
                  Image(
                      image: ResizeImage(attImage(widget.account, a, url), width: (max(width, height) * density * 1.5).round()),
                      fit: BoxFit.cover,
                      frameBuilder: fadeLoaded,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => const SizedBox()),
                if (a.isVideo)
                  Center(
                    child: Transform.scale(
                      scale: grid ? .8 : 1,
                      child: Container(
                        width: 52,
                        height: 52,
                        padding: const EdgeInsets.only(left: 3),
                        decoration: const BoxDecoration(
                            color: Color(0x80000000), shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 4))]),
                        child: const Center(child: Ic(_playIcon, size: 20, color: Colors.white)),
                      ),
                    ),
                  ),
              ]),
            ),
          )),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final items = widget.items;
    if (items.length == 1) {
      final a = items.single;
      final size = _sizeOf(a);
      var height = size == null || size.width <= 0 ? 160.0 : min(300.0, widget.width * size.height / size.width);
      // .bubble-image img: ниже 160 кадр не сжимается
      if (a.encrypted) height = max(160, height);
      return _tile(t, a, widget.width, height, grid: false);
    }
    final rects = gridRects(items.length);
    // Растянутая под хвостик сетка: плитки раздвигаются пропорционально
    final k = widget.width / 300;
    final height = rects.fold(0.0, (m, r) => max(m, r.bottom));
    return SizedBox(
      width: widget.width,
      height: height,
      child: Stack(children: [
        for (final (i, r) in rects.indexed)
          Positioned(left: r.left * k, top: r.top, width: r.width * k, height: r.height, child: _tile(t, items[i], r.width * k, r.height, grid: true)),
      ]),
    );
  }
}

/// Картинка вложения: обычная — по адресу, из секретного чата — после расшифровки.
ImageProvider attImage(AccountSession account, Att a, Uri url) =>
    a.encrypted
        ? SecretImage(account.secrets, a.secretChat, url, a.fiv)
        // У видео по этому адресу лежит только кадр-превью
        : a.isVideo
            ? CachedImage('$url', MediaKind.video, MediaTier.small)
            : CachedImage('$url', a.mime.contains('gif') ? MediaKind.gif : MediaKind.photo);

class SecretImage extends ImageProvider<SecretImage> {
  SecretImage(this.secrets, this.chatId, this.url, this.fiv);

  final SecretChats secrets;
  final int chatId;
  final Uri url;
  final String fiv;

  @override
  Future<SecretImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(SecretImage key, ImageDecoderCallback decode) => MultiFrameImageStreamCompleter(
        codec: () async {
          final bytes = await secrets.attachment(chatId, url, fiv);
          if (bytes == null) {
            PaintingBinding.instance.imageCache.evict(key);
            throw StateError('вложение не расшифровано');
          }
          return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
        }(),
        scale: 1,
      );

  @override
  bool operator ==(Object other) => other is SecretImage && other.url == url && other.fiv == fiv;

  @override
  int get hashCode => Object.hash(url, fiv);
}

/// Файл строкой: скачать в «Загрузки», после этого «Открыть».
class FileCard extends StatelessWidget {
  const FileCard({super.key, required this.account, required this.att, required this.mine, required this.claim});

  final AccountSession account;
  final Att att;
  final bool mine;
  final VoidCallback claim;

  Future<void> _tap(BuildContext context, Uri url) async {
    final path = downloads.pathOf(url);
    if (path != null) {
      if (!await openSaved(path) && context.mounted) showActionToast(context, 'Не удалось открыть файл');
      return;
    }
    final name = att.name.isEmpty ? 'file' : att.name;
    String? saved;
    if (att.encrypted) {
      final bytes = await account.secrets.attachment(att.secretChat, url, att.fiv);
      saved = bytes == null ? null : await downloads.save(url, name, bytes);
    } else {
      saved = await downloads.fetch(url, name);
    }
    if (!context.mounted) return;
    showActionToast(context, saved == null ? 'Не удалось скачать файл' : 'Файл сохранён в «Загрузки»');
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final url = account.fileUrl(att.url);
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final done = url != null && downloads.pathOf(url) != null;
        final busy = url != null && downloads.busy(url);
        Widget box(double size, double radius, Color color, Widget child) =>
            Container(width: size, height: size, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius)), child: Center(child: child));
        return Listener(
          onPointerDown: (_) => claim(),
          child: Hover(
            onTap: url == null ? null : () => unawaited(_tap(context, url)),
            builder: (context, hovered) => Container(
              width: 300,
              height: 58,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: mine ? Color.fromRGBO(255, 255, 255, hovered ? .22 : .16) : Color.lerp(t.bubbleBg, t.text, hovered ? .10 : .06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(children: [
                box(42, 10, mine ? const Color(0x38FFFFFF) : t.accentSoft, Ic(_fileIcon, size: 20, color: mine ? Colors.white : t.accentInk)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Line(att.name.isEmpty ? 'Файл' : att.name, uiText(14, 600, mine ? Colors.white : (done ? t.accentInk : t.text), line: 18)),
                    if (att.sizeLabel.isNotEmpty) Line(att.sizeLabel, uiText(12, 400, mine ? const Color(0xBFFFFFFF) : t.text2, line: 16)),
                  ]),
                ),
                const SizedBox(width: 12),
                if (done)
                  Text('Открыть', style: uiText(11, 600, mine ? Colors.white : t.accentInk, line: 14), textScaler: TextScaler.noScaling)
                else
                  box(
                    34,
                    10,
                    mine ? const Color(0x33FFFFFF) : t.text.withValues(alpha: .08),
                    busy
                        ? Spinner(size: 14, color: mine ? Colors.white : t.text2)
                        : Ic(_downloadIcon, size: 16, color: mine ? Colors.white : t.text2),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// «Файл удалён» и вложение, которое не удалось получить с другого сервера.
String? missingNote(Att a) {
  if (a.unavailable != null) return a.unavailable == 'policy' ? 'Вложение недоступно: не соответствует настройкам сервера' : 'Вложение не удалось получить';
  if (a.url.isNotEmpty && a.expired) return 'Файл удалён';
  return null;
}

String voiceTime(num seconds) {
  final s = max(0, seconds.floor());
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Голосовое сообщение: кнопка, волна из 38 столбиков, время, скорость; [meta] — время и галочки сообщения.
class VoiceMessage extends StatelessWidget {
  const VoiceMessage({super.key, required this.account, required this.att, required this.mine, required this.messageId, required this.meta, required this.claim});

  final AccountSession account;
  final Att att;
  final bool mine;
  final int messageId;
  final Widget meta;
  final VoidCallback claim;

  static const bars = 38;

  /// Волна сообщения (до 48 значений) → высоты столбиков, как в voice.js.
  static List<double> heights(List<num> wave) {
    final w = wave.isEmpty ? List<num>.filled(48, 8) : wave;
    final points = [
      for (var i = 0; i < bars; i++)
        () {
          final x = i * (w.length - 1) / (bars - 1), i0 = x.floor(), i1 = min(w.length - 1, i0 + 1);
          return w[i0] + (w[i1] - w[i0]) * (x - i0);
        }()
    ];
    return [
      for (var i = 0; i < bars; i++)
        () {
          final v = (i > 0 ? points[i - 1] : points[i]) * .25 + points[i] * .5 + (i < bars - 1 ? points[i + 1] : points[i]) * .25;
          return max(2.0, (4 + pow(min(1, max(0, v) / 28), .8) * 22).roundToDouble());
        }()
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final voice = att.voice!;
    final duration = max(1, (voice['dur'] as num?) ?? 1);
    final wave = (voice['wave'] as List?)?.cast<num>() ?? const <num>[];
    final url = '${account.fileUrl(att.url)}';
    final id = messageId > 0 ? '$messageId' : '';
    final barColor = mine ? Colors.white : t.accent;
    final high = heights(wave);
    return ListenableBuilder(
      listenable: voicePlayer,
      builder: (context, _) {
        final current = voicePlayer.current == url;
        final playing = current && voicePlayer.playing;
        final position = current ? voicePlayer.position.inMilliseconds / 1000 : 0.0;
        final act = playing || position > 0;
        final filled = min(1.0, position / duration) * bars;
        return Container(
          constraints: const BoxConstraints(minWidth: 238),
          padding: const EdgeInsets.only(top: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Listener(
              onPointerDown: (_) => claim(),
              child: Hover(
                onTap: () => unawaited(voicePlayer.toggle(url, id: id)),
                builder: (context, hovered) => Semantics(
                  button: true,
                  label: playing ? 'Пауза' : 'Воспроизвести',
                  child: Container(
                    width: 36,
                    height: 36,
                    padding: EdgeInsets.only(left: playing ? 0 : 1),
                    decoration: BoxDecoration(
                        color: mine ? const Color(0xF5FFFFFF) : t.accent,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: mine ? null : [BoxShadow(color: t.accent.withValues(alpha: .32), blurRadius: 10, offset: const Offset(0, 3))]),
                    child: Center(
                        child: Ic(playing ? _pauseIcon : _playIcon,
                            size: 16, color: mine ? t.accentFill : (Theme.of(context).brightness == Brightness.dark ? const Color(0xFF07201C) : Colors.white))),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            // В узком пузыре волна чуть короче, а не вылезает за край
            Flexible(
              child: SizedBox(
              width: 190,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Listener(
                  onPointerDown: (e) {
                    claim();
                    final share = (e.localPosition.dx / 188).clamp(0.0, .999);
                    unawaited(voicePlayer.toggle(url, id: id, from: Duration(milliseconds: (share * duration * 1000).round())));
                  },
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: SizedBox(height: 30, child: CustomPaint(painter: _Wave(high, filled, barColor))),
                  ),
                ),
                const SizedBox(height: 1),
                SizedBox(
                  height: 18,
                  child: Row(children: [
                    Text(voiceTime(act ? position : duration),
                        style: uiText(11.5, 400, mine ? const Color(0xE0FFFFFF) : t.text2, line: 15).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        textScaler: TextScaler.noScaling),
                    if (!mine && id.isNotEmpty && !voicePlayer.heard(id)) ...[
                      const SizedBox(width: 7),
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)),
                    ],
                    if (act) ...[
                      const SizedBox(width: 7),
                      Listener(
                        onPointerDown: (_) => claim(),
                        child: Hover(
                          onTap: voicePlayer.cycleSpeed,
                          builder: (context, hovered) => Container(
                            height: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            decoration: BoxDecoration(color: mine ? const Color(0x38FFFFFF) : t.accentSoft, borderRadius: BorderRadius.circular(9)),
                            child: Center(
                              widthFactor: 1,
                              child: Text('${voicePlayer.speed == 1.5 ? '1,5' : voicePlayer.speed.toInt()}×',
                                  style: uiText(10.5, 700, mine ? Colors.white : t.accentInk, line: 14), textScaler: TextScaler.noScaling),
                            ),
                          ),
                        ),
                      ),
                    ],
                    // Отметки времени и пересылок не должны вылезать за край, каким бы ни был шрифт
                    Expanded(child: Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, child: meta))),
                  ]),
                ),
              ]),
            ),
            ),
          ]),
        );
      },
    );
  }
}

class _Wave extends CustomPainter {
  _Wave(this.heights, this.filled, this.color);

  final List<double> heights;
  /// Сколько столбиков пройдено, с долей.
  final double filled;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final done = Paint()..color = color, rest = Paint()..color = color.withValues(alpha: .38);
    for (final (i, h) in heights.indexed) {
      final rect = Rect.fromLTWH(i * 5.0, (size.height - h) / 2, 3, h);
      final shape = RRect.fromRectAndRadius(rect, const Radius.circular(2));
      final share = (filled - i).clamp(0.0, 1.0);
      canvas.drawRRect(shape, share >= 1 ? done : rest);
      if (share > 0 && share < 1) {
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(rect.left, rect.top, rect.width * share, rect.height));
        canvas.drawRRect(shape, done);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_Wave old) => old.filled != filled || old.color != color || old.heights != heights;
}

/// Ширина и высота GIF в ленте (messageHtml в gif-klipy.js).
Size gifSize(Map<String, dynamic> gif) {
  final w = (gif['w'] as num?)?.toDouble() ?? 320, h = (gif['h'] as num?)?.toDouble() ?? 240;
  final width = min(280.0, max(160.0, w <= 0 ? 320.0 : w));
  return Size(width, width * (h <= 0 ? 240 : h) / (w <= 0 ? 320 : w));
}

/// GIF из Klipy: файла на сервере нет, картинка берётся по ссылке.
class GifBlock extends StatelessWidget {
  const GifBlock({super.key, required this.gif, required this.width, required this.height, required this.via, this.hidden = 0});

  final Map<String, dynamic> gif;
  final double width, height;
  /// Сколько точек слева срезано хвостиком пузыря: на столько же отодвигается плашка.
  final double hidden;
  /// «GIF через сервер»: переключили — картинка загружается заново по новому пути.
  final ValueListenable<GifRoute?> via;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(valueListenable: via, builder: (context, route, _) => _frame(context, route));

  Widget _frame(BuildContext context, GifRoute? route) {
    final t = Tokens.of(context);
    final url = Uri.tryParse(gif['webp'] as String? ?? gif['jpg'] as String? ?? '');
    final off = Center(
        child: Text('GIF недоступна', style: uiText(12.5, 400, t.text2, line: 17), textAlign: TextAlign.center, textScaler: TextScaler.noScaling));
    return Container(
      width: width,
      height: height,
      color: t.hover,
      child: Stack(fit: StackFit.expand, children: [
        if (url != null && url.scheme == 'https')
          Image(image: CachedImage('$url', MediaKind.gif, MediaTier.normal, route?.media(url)), fit: BoxFit.cover, frameBuilder: fadeLoaded, gaplessPlayback: true, errorBuilder: (_, _, _) => off)
        else
          off,
        Positioned(
          left: 8 + hidden,
          top: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(color: const Color(0x80000000), borderRadius: BorderRadius.circular(8)),
            child: Text('GIF · KLIPY', style: uiText(10, 700, Colors.white, line: 13), textScaler: TextScaler.noScaling),
          ),
        ),
      ]),
    );
  }
}
