// Просмотр фото и видео на всё окно (lightbox.html): кто и когда, подпись, миниатюры, масштаб, скачать.
import 'mobile/photo_viewer.dart';
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/downloads.dart';
import '../core/media_cache.dart';
import '../core/media_stream.dart';
import 'cached_image.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';

/// Один кадр ленты просмотра.
class ViewerItem {
  const ViewerItem({
    required this.url,
    required this.name,
    required this.video,
    this.thumb,
    this.sender = '',
    this.sentAt = 0,
    this.caption = '',
    this.messageId = 0,
    this.mine = false,
    this.total = 1,
    this.image,
    this.bytes,
  });

  /// Расшифрованная картинка секретного чата: показывается и сохраняется не по адресу, а из этих источников.
  final ImageProvider? image;
  final Future<Uint8List?> Function()? bytes;
  final Uri url;
  final Uri? thumb;
  final String name, sender, caption;
  final bool video, mine;
  final int sentAt, messageId;
  /// Сколько вложений в этом же сообщении — для предупреждения при удалении.
  final int total;
}

enum ViewerAction { forward, delete }

/// Миниатюра, по которой нажали: фото вырастает из неё и в неё же уезжает.
class ViewerOrigin {
  ViewerOrigin._(this.rect, this.preview, this.size);

  /// Где миниатюра в окне, что на ней и каков размер самого снимка, если известен.
  final Rect rect;
  final ImageProvider preview;
  final Size? size;

  /// Для ближайшего [showViewer]: нажатая миниатюра кладёт себя сюда.
  static ViewerOrigin? next;

  static void tapped(BuildContext tile, ImageProvider preview, {Size? size}) {
    final box = tile.findRenderObject() as RenderBox?;
    final space = Navigator.of(tile, rootNavigator: true).overlay?.context.findRenderObject();
    next = box == null || !box.hasSize || space == null ? null : ViewerOrigin._(box.localToGlobal(Offset.zero, ancestor: space) & box.size, preview, size);
  }
}

/// Что пользователь выбрал в просмотре; null — просто закрыл.
Future<({ViewerAction action, ViewerItem item})?> showViewer(BuildContext context, List<ViewerItem> items, int index) {
  if (isMobile) {
    ViewerOrigin.next = null;
    return showPhotoViewer(context, items, index);
  }
  // Ролик не летит из кадра-превью: у него своя рамка
  final origin = items[index].video ? null : ViewerOrigin.next;
  ViewerOrigin.next = null;
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: false,
    transitionDuration: Duration(milliseconds: origin == null ? 150 : 240),
    reverseTransitionDuration: Duration(milliseconds: origin == null ? 150 : 200),
    pageBuilder: (context, _, _) => _Viewer(items: items, index: index, origin: origin),
    transitionsBuilder: (context, animation, _, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
  ));
}

const _chevronLeft = AppIcon('<path d="m15 18-6-6 6-6"/>', stroke: 2.2);
const _chevronRight = AppIcon('<path d="m9 18 6-6-6-6"/>', stroke: 2.2);
const _forwardIcon = AppIcon('<polyline points="15 17 20 12 15 7"/><path d="M4 18v-2a4 4 0 0 1 4-4h12"/>');
const _trashIcon = AppIcon('<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/>');
const _closeIcon = AppIcon('<path d="M18 6 6 18"/><path d="m6 6 12 12"/>');
const _downloadIcon = AppIcon('<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/>');
const _checkIcon = AppIcon('<path d="M20 6 9 17l-5-5"/>');
const _zoomOut = AppIcon('<circle cx="11" cy="11" r="8"/><line x1="21" x2="16.65" y1="21" y2="16.65"/><line x1="8" x2="14" y1="11" y2="11"/>');
const _zoomReset = AppIcon('<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>');
const _zoomIn = AppIcon('<circle cx="11" cy="11" r="8"/><line x1="21" x2="16.65" y1="21" y2="16.65"/><line x1="11" x2="11" y1="8" y2="14"/><line x1="8" x2="14" y1="11" y2="11"/>');

const _fill = Color(0x24FFFFFF), _fillHover = Color(0x42FFFFFF);

class _Viewer extends StatefulWidget {
  const _Viewer({required this.items, required this.index, this.origin});

  final ViewerOrigin? origin;

  final List<ViewerItem> items;
  final int index;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late var _index = widget.index;
  var _scale = 1.0;
  var _offset = Offset.zero;
  Player? _player;
  VideoController? _video;

  ViewerItem get _item => widget.items[_index];

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    unawaited(_player?.dispose());
    super.dispose();
  }

  void _show() {
    _scale = 1;
    _offset = Offset.zero;
    if (_item.video) {
      var player = _player;
      if (player == null) {
        player = _player = Player();
        _video = VideoController(player);
      }
      unawaited(_openVideo(player, _item.url));
    } else {
      unawaited(_player?.stop());
    }
  }

  // Из кэша, а чего там нет — качается один раз и заодно сохраняется
  Future<void> _openVideo(Player player, Uri url) async {
    final source = await mediaStreams.playable(url, MediaKind.video);
    // Пока готовили, пролистали дальше или закрыли просмотр
    if (!mounted || _item.url != url) return;
    await player.open(Media(source));
  }

  // Летим, только пока на экране тот снимок, что открыли, и он не увеличен
  ViewerOrigin? get _flying => _index == widget.index && _scale == 1 ? widget.origin : null;

  static Size _fitted(ViewerOrigin origin, Size window) => applyBoxFit(BoxFit.scaleDown, origin.size ?? origin.rect.size * 100, window).destination;

  /// Снимок между местом миниатюры и серединой окна — по ходу открытия и закрытия.
  Widget _flight(Widget media) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || widget.origin == null) return media;
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: animation,
        child: media,
        builder: (context, child) {
          final origin = _flying;
          final v = origin == null ? 1.0 : const Cubic(.22, 1, .36, 1).transform(animation.value);
          final fitted = origin == null ? Size.zero : _fitted(origin, box.biggest);
          final start = origin == null || fitted.isEmpty ? 1.0 : max(origin.rect.width / fitted.width, origin.rect.height / fitted.height);
          final shift = origin == null ? Offset.zero : origin.rect.center - box.biggest.center(Offset.zero);
          return Transform.translate(offset: shift * (1 - v), child: Transform.scale(scale: start + (1 - start) * v, child: child));
        },
      ),
    );
  }

  void _go(int index) {
    if (index < 0 || index >= widget.items.length || index == _index) return;
    setState(() {
      _index = index;
      _show();
    });
  }

  void _zoom(int direction) => setState(() {
        _scale = (_scale + direction * .5).clamp(1.0, 4.0);
        if (_scale == 1) _offset = Offset.zero;
      });

  Future<void> _download() async {
    final item = _item;
    if (downloads.pathOf(item.url) != null) return;
    final String? saved;
    if (item.bytes == null) {
      saved = await downloads.fetch(item.url, item.name);
    } else {
      final data = await item.bytes!();
      saved = data == null ? null : await downloads.save(item.url, item.name, data);
    }
    if (!mounted) return;
    showActionToast(context, saved == null ? 'Не удалось скачать файл' : 'Файл сохранён в «Загрузки»');
  }

  static String _when(int seconds) {
    if (seconds == 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000), now = DateTime.now();
    final time = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return 'сегодня, $time';
    const months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
    return '${d.day} ${months[d.month - 1]}${d.year == now.year ? '' : ' ${d.year} г.'}, $time';
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _go(_index - 1);
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _go(_index + 1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _button(AppIcon icon, String label, VoidCallback onTap, {double width = 40, double height = 40, double size = 20}) => Semantics(
        button: true,
        label: label,
        child: Hover(
          onTap: onTap,
          builder: (context, hovered) => Container(
            width: width,
            height: height,
            decoration: BoxDecoration(color: hovered ? _fillHover : _fill, borderRadius: BorderRadius.circular(12)),
            child: Center(child: Ic(icon, size: size, color: Colors.white)),
          ),
        ),
      );

  Widget _text(String text, double size, int weight, {Color color = Colors.white, TextAlign? align}) => Text(text,
      style: uiText(size, weight, color, line: size * 1.3), textAlign: align, textScaler: TextScaler.noScaling, maxLines: 4, overflow: TextOverflow.ellipsis);

  @override
  Widget build(BuildContext context) {
    final items = widget.items, item = _item, many = items.length > 1;
    final from = max(0, min(_index - 10, items.length - 21)), to = min(items.length, from + 21);

    final media = item.video
        ? Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 90, vertical: 84),
              child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Video(controller: _video!, fill: Colors.transparent)),
            ),
          )
        : LayoutBuilder(
            builder: (context, box) => Listener(
              onPointerSignal: (signal) {
                if (signal is PointerScrollEvent) _zoom(signal.scrollDelta.dy < 0 ? 1 : -1);
              },
              child: Center(
                child: GestureDetector(
                  onTap: () {},
                  onPanUpdate: _scale > 1 ? (d) => setState(() => _offset += d.delta) : null,
                  child: MouseRegion(
                    cursor: _scale > 1 ? SystemMouseCursors.grab : MouseCursor.defer,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.translationValues(_offset.dx, _offset.dy, 0)..scaleByDouble(_scale, _scale, 1, 1),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        // Крупное фото вписывается в окно, мелкое не растягивается
                        child: Image(image: item.image ?? CachedImage('${item.url}', item.name.toLowerCase().endsWith('.gif') ? MediaKind.gif : MediaKind.photo),
                            // Пока снимок разбирается, на его месте растянута миниатюра
                            frameBuilder: (context, child, frame, _) {
                              final origin = _flying;
                              return frame != null || origin == null
                                  ? child
                                  : SizedBox.fromSize(size: _fitted(origin, box.biggest), child: Image(image: origin.preview, fit: BoxFit.cover));
                            },
                            fit: BoxFit.scaleDown,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, _, _) => _text('Не удалось загрузить изображение', 14, 400)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: const ColoredBox(color: Color(0xE008080A)),
            ),
          ),
          Positioned.fill(child: _flight(media)),
          if (item.sender.isNotEmpty || item.sentAt > 0)
            Positioned(
              left: 24,
              top: 22,
              child: Container(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .4),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: _fill, borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  _text(item.sender, 14, 600),
                  _text(_when(item.sentAt), 12, 400, color: const Color(0xBFFFFFFF)),
                ]),
              ),
            ),
          if (many)
            Positioned(
              top: 30,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: _fill, borderRadius: BorderRadius.circular(10)),
                  child: Center(widthFactor: 1, child: _text('${_index + 1} из ${items.length}', 13, 600)),
                ),
              ),
            ),
          if (many && _index > 0)
            Positioned(
              left: 24,
              top: 0,
              bottom: 0,
              child: Center(child: _button(_chevronLeft, 'Назад', () => _go(_index - 1), width: 44, height: 64, size: 22)),
            ),
          if (many && _index < items.length - 1)
            Positioned(
              right: 24,
              top: 0,
              bottom: 0,
              child: Center(child: _button(_chevronRight, 'Дальше', () => _go(_index + 1), width: 44, height: 64, size: 22)),
            ),
          Positioned(
            top: 24,
            right: 24,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (item.messageId > 0 && item.mine) ...[
                _button(_trashIcon, 'Удалить', () => Navigator.of(context).pop((action: ViewerAction.delete, item: item))),
                const SizedBox(width: 8),
              ],
              if (item.messageId > 0) ...[
                _button(_forwardIcon, 'Переслать', () => Navigator.of(context).pop((action: ViewerAction.forward, item: item))),
                const SizedBox(width: 8),
              ],
              ListenableBuilder(
                listenable: downloads,
                builder: (context, _) =>
                    _button(downloads.pathOf(item.url) != null ? _checkIcon : _downloadIcon, 'Скачать', () => unawaited(_download())),
              ),
              const SizedBox(width: 8),
              _button(_closeIcon, 'Закрыть', () => Navigator.of(context).pop()),
            ]),
          ),
          if (item.caption.isNotEmpty || many)
            Positioned(
              left: 90,
              right: 90,
              bottom: 84,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (item.caption.isNotEmpty)
                  Container(
                    constraints: const BoxConstraints(maxWidth: 640),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                    decoration: BoxDecoration(color: _fill, borderRadius: BorderRadius.circular(12)),
                    child: _text(item.caption, 14, 400, align: TextAlign.center),
                  ),
                if (item.caption.isNotEmpty && many) const SizedBox(height: 10),
                if (many)
                  Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
                    for (var i = from; i < to; i++)
                      Hover(
                        onTap: () => _go(i),
                        builder: (context, hovered) => SizedBox(
                          width: 40,
                          height: 40,
                          child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
                            Opacity(
                              opacity: i == _index ? 1 : (hovered ? .9 : .55),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: ColoredBox(
                                  color: const Color(0xFF222222),
                                  child: items[i].thumb == null
                                      ? const SizedBox.expand()
                                      : Image(
                                          image: ResizeImage(items[i].image ?? CachedImage('${items[i].thumb}', items[i].video ? MediaKind.video : MediaKind.photo, MediaTier.small), width: 100),
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => const SizedBox()),
                                ),
                              ),
                            ),
                            // Обводка выбранной — снаружи, через зазор (outline-offset)
                            if (i == _index)
                              Positioned(
                                left: -4,
                                top: -4,
                                right: -4,
                                bottom: -4,
                                child: DecoratedBox(
                                    decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(12))),
                              ),
                          ]),
                        ),
                      ),
                  ]),
              ]),
            ),
          if (!item.video)
            Positioned(
              bottom: 28,
              left: 0,
              right: 0,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _button(_zoomOut, 'Уменьшить', () => _zoom(-1), size: 18),
                const SizedBox(width: 8),
                _button(_zoomReset, 'Сбросить масштаб', () => setState(() {
                      _scale = 1;
                      _offset = Offset.zero;
                    }), size: 18),
                const SizedBox(width: 8),
                _button(_zoomIn, 'Увеличить', () => _zoom(1), size: 18),
              ]),
            ),
        ]),
      ),
    );
  }
}
