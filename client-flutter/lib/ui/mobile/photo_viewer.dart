// Просмотр фото и видео на телефоне, как в «Фото»: листание пальцем, щипок и двойное нажатие — увеличить,
// смахнуть вниз — закрыть, нажатие — спрятать или показать кнопки.
import '../design/controls.dart';
import 'dart:ui' show ImageFilter;
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/downloads.dart';
import '../../core/media_cache.dart';
import '../../core/media_stream.dart';
import '../cached_image.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import '../viewer.dart';
import 'ios.dart';

Future<({ViewerAction action, ViewerItem item})?> showPhotoViewer(BuildContext context, List<ViewerItem> items, int index) {
  hideKeyboard();
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => _Viewer(items: items, index: index),
    transitionsBuilder: (context, animation, _, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child),
  ));
}

class _Viewer extends StatefulWidget {
  const _Viewer({required this.items, required this.index});

  final List<ViewerItem> items;
  final int index;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late var _index = widget.index;
  late final _pages = PageController(initialPage: widget.index);
  var _chrome = true;
  var _zoomed = false;
  var _drag = 0.0;

  ViewerItem get _item => widget.items[_index];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    final item = _item;
    var saved = downloads.pathOf(item.url);
    if (saved == null) {
      if (item.bytes == null) {
        saved = await downloads.fetch(item.url, item.name);
      } else {
        final data = await item.bytes!();
        saved = data == null ? null : await downloads.save(item.url, item.name, data);
      }
    }
    if (!mounted) return;
    if (saved == null) return showActionToast(context, 'Не удалось скачать файл');
    // Системное «Поделиться»: сохранить в «Фото», в «Файлы» или отправить дальше
    unawaited(downloads.share(saved));
  }

  String _when(int seconds) {
    if (seconds == 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000), now = DateTime.now();
    final time = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return 'сегодня, $time';
    const months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
    return '${d.day} ${months[d.month - 1]}, $time';
  }

  // Поверх фото стекло всегда тёмное, в любой теме
  Widget _button(AppIcon icon, VoidCallback onTap) => Press(
        dim: true,
        onTap: onTap,
        child: ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x33FFFFFF), border: Border.fromBorderSide(BorderSide(color: Color(0x33FFFFFF), width: .5))),
              child: SizedBox(width: 44, height: 44, child: Center(child: Ic(icon, size: 22, color: Colors.white))),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final padding = MediaQuery.paddingOf(context);
    final height = MediaQuery.sizeOf(context).height;
    // Чем дальше утянули вниз, тем прозрачнее фон
    final away = (_drag.abs() / (height * .5)).clamp(0.0, 1.0);
    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: 1 - away * .85))),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _chrome = !_chrome),
            // Пока картинка увеличена, палец двигает её, а не закрывает просмотр
            onVerticalDragUpdate: _zoomed ? null : (d) => setState(() => _drag += d.delta.dy),
            onVerticalDragEnd: _zoomed
                ? null
                : (d) {
                    if (_drag.abs() > 110 || (d.primaryVelocity ?? 0).abs() > 900) {
                      tick();
                      Navigator.of(context).pop();
                    } else {
                      setState(() => _drag = 0);
                    }
                  },
            child: Transform.translate(
              offset: Offset(0, _drag),
              child: Transform.scale(
                scale: 1 - away * .15,
                child: PageView.builder(
                  controller: _pages,
                  physics: _zoomed ? const NeverScrollableScrollPhysics() : const BouncingScrollPhysics(),
                  itemCount: widget.items.length,
                  onPageChanged: (i) => setState(() {
                    _index = i;
                    _zoomed = false;
                  }),
                  itemBuilder: (context, i) => widget.items[i].video
                      ? _VideoPage(item: widget.items[i], active: i == _index)
                      : _PhotoPage(item: widget.items[i], onZoom: (value) {
                          if (value != _zoomed) setState(() => _zoomed = value);
                        }),
                ),
              ),
            ),
          ),
        ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: _chrome && _drag == 0 ? 1 : 0,
          child: IgnorePointer(
            ignoring: !_chrome,
            child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Container(
                decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB3000000), Color(0x00000000)])),
                padding: EdgeInsets.fromLTRB(16, padding.top, 16, 10),
                child: SizedBox(
                  height: 52,
                  child: Row(children: [
                    _button(AppIcon.close, () => Navigator.of(context).pop()),
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        if (item.sender.isNotEmpty) Text(item.sender, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(16, 600, Colors.white, line: 20), textScaler: TextScaler.noScaling),
                        Text(
                            [if (widget.items.length > 1) '${_index + 1} из ${widget.items.length}', _when(item.sentAt)].where((s) => s.isNotEmpty).join(' · '),
                            style: uiText(12, 400, const Color(0xB3FFFFFF), line: 15),
                            textScaler: TextScaler.noScaling),
                      ]),
                    ),
                    const SizedBox(width: 44),
                  ]),
                ),
              ),
              Container(
                decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xB3000000), Color(0x00000000)])),
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(24, 12, 24, padding.bottom > 0 ? padding.bottom : 12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (item.caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                      child: Text(item.caption, maxLines: 4, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: uiText(15, 400, Colors.white, line: 20), textScaler: TextScaler.noScaling),
                    ),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    _button(AppIcon.download, () => unawaited(_download())),
                    _button(AppIcon.forward, () => Navigator.of(context).pop((action: ViewerAction.forward, item: item))),
                    item.mine ? _button(AppIcon.trash, () => Navigator.of(context).pop((action: ViewerAction.delete, item: item))) : const SizedBox(width: 44),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _PhotoPage extends StatefulWidget {
  const _PhotoPage({required this.item, required this.onZoom});

  final ViewerItem item;
  final ValueChanged<bool> onZoom;

  @override
  State<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<_PhotoPage> with SingleTickerProviderStateMixin {
  final _view = TransformationController();
  late final _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 250));
  Animation<Matrix4>? _move;
  var _at = Offset.zero;

  @override
  void initState() {
    super.initState();
    _animation.addListener(() => _view.value = _move!.value);
    _view.addListener(() => widget.onZoom(_view.value.getMaxScaleOnAxis() > 1.01));
  }

  @override
  void dispose() {
    _animation.dispose();
    _view.dispose();
    super.dispose();
  }

  // Двойное нажатие увеличивает там, где нажали, и так же возвращает
  void _toggle() {
    const scale = 2.5;
    final zoomed = _view.value.getMaxScaleOnAxis() > 1.01;
    final target = zoomed
        ? Matrix4.identity()
        : (Matrix4.translationValues(-_at.dx * (scale - 1), -_at.dy * (scale - 1), 0)..scaleByDouble(scale, scale, 1, 1));
    _move = Matrix4Tween(begin: _view.value, end: target).animate(CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic));
    unawaited(_animation.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return GestureDetector(
      onDoubleTapDown: (d) => _at = d.localPosition,
      onDoubleTap: _toggle,
      child: InteractiveViewer(
        transformationController: _view,
        minScale: 1,
        maxScale: 5,
        child: SizedBox.expand(
          child: Image(
              image: item.image ?? CachedImage('${item.url}', item.name.toLowerCase().endsWith('.gif') ? MediaKind.gif : MediaKind.photo),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              loadingBuilder: (context, child, progress) => progress == null ? child : const Center(child: Spinner(size: 24, color: Colors.white)),
              errorBuilder: (_, _, _) => Center(child: Text('Не удалось загрузить изображение', style: uiText(15, 400, Colors.white, line: 20), textScaler: TextScaler.noScaling))),
        ),
      ),
    );
  }
}

class _VideoPage extends StatefulWidget {
  const _VideoPage({required this.item, required this.active});

  final ViewerItem item;
  final bool active;

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> {
  final _player = Player();
  late final _video = VideoController(_player);

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final source = await mediaStreams.playable(widget.item.url, MediaKind.video);
    if (!mounted) return;
    await _player.open(Media(source), play: widget.active);
  }

  @override
  void didUpdateWidget(_VideoPage old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active) unawaited(_player.pause());
  }

  @override
  void dispose() {
    unawaited(_player.dispose());
    super.dispose();
  }

  // Своё управление: у встроенного свои жесты, и с ними не пролистать и не смахнуть вниз
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 96),
        child: Stack(fit: StackFit.expand, children: [
          IgnorePointer(child: Video(controller: _video, fill: Colors.transparent, controls: NoVideoControls)),
          StreamBuilder<bool>(
            stream: _player.stream.playing,
            initialData: _player.state.playing,
            builder: (context, playing) => Center(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: playing.data == true ? 0 : 1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => unawaited(_player.playOrPause()),
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: const BoxDecoration(color: Color(0x80000000), shape: BoxShape.circle),
                    child: const Center(child: Ic(AppIcon.play, size: 30, color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
          // Пока играет, пауза — нажатием на середину
          Center(
            child: FractionallySizedBox(
              widthFactor: .4,
              heightFactor: .3,
              child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: () => unawaited(_player.playOrPause())),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 8,
            child: StreamBuilder<Duration>(
              stream: _player.stream.position,
              initialData: _player.state.position,
              builder: (context, position) {
                final total = _player.state.duration.inMilliseconds;
                final share = total == 0 ? 0.0 : (position.data!.inMilliseconds / total).clamp(0.0, 1.0);
                return LinearProgressIndicator(value: share, minHeight: 3, color: Colors.white, backgroundColor: const Color(0x40FFFFFF), borderRadius: BorderRadius.circular(2));
              },
            ),
          ),
        ]),
      );
}
