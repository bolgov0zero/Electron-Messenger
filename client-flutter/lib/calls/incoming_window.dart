import 'dart:async';
import '../platform/mobile.dart';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:material_ui/material_ui.dart';

import '../core/flag.dart';
import '../core/format.dart';
import '../smoke.dart';
import '../ui/design/avatar.dart';
import '../ui/design/icons.dart';
import '../ui/design/tokens.dart';
import 'bridge.dart';
import 'call_window.dart' show photoCircle;
import 'call_theme.dart';

// Карточка входящего звонка в отдельном окне поверх всех — callin.html, callin.js и callin.css.

/// Windows не умеет прозрачных окон Flutter: там карточка занимает всё окно, а углы скругляет система.
bool get _opaque => Platform.isWindows;

class IncomingController extends ChangeNotifier {
  Map<String, dynamic>? info;
  rtc.RTCVideoRenderer? preview;
  rtc.MediaStream? _stream;
  var _generation = 0;

  bool get video => flag(info?['video']);
  bool get group => flag(info?['group']);

  Future<void> show(Map<String, dynamic> next) async {
    await _stopPreview();
    final generation = ++_generation;
    info = next;
    notifyListeners();
    var camera = false;
    // На телефоне предпросмотра нет: во входящем он не нужен, и камера до ответа не включается
    if (!isMobile && flag(next['video']) && Platform.environment['CHAT_SMOKE_NOMEDIA'] != '1') {
      // Камеру показываем, только если доступ к ней уже выдан: окно само запрос разрешения не вызывает
      try {
        camera = await nativeWindow.invokeMethod<bool>('mediaGranted', {'kind': 'camera'}) ?? true;
      } on MissingPluginException {
        camera = true;
      } catch (_) {}
    }
    if (generation != _generation) return;
    await _place(false);
    if (camera) await _startPreview(generation);
  }

  Future<void> _place(bool withPreview) async {
    final height = (video ? (group ? 221 : 216) : (group ? 167 : 162)) + (withPreview ? 126 : 0);
    await nativeWindow.invokeMethod('setup', {
      'kind': incomingWindowKind,
      'width': _opaque ? 348.0 : 372.0,
      'height': (_opaque ? height - 26 : height).toDouble(),
      'dark': (info?['theme'] as Map?)?['dark'] == true,
    }).catchError((Object _) => null);
  }

  Future<void> _startPreview(int generation) async {
    try {
      final stream = await rtc.navigator.mediaDevices.getUserMedia({'video': true});
      // Без камеры Windows отдаёт пустой поток без ошибки: предпросмотр был бы чёрным квадратом
      if (stream.getVideoTracks().isEmpty) return await stream.dispose();
      final renderer = rtc.RTCVideoRenderer();
      await renderer.initialize();
      if (generation != _generation) {
        for (final t in stream.getTracks()) {
          await t.stop();
        }
        await stream.dispose();
        await renderer.dispose();
        return;
      }
      renderer.srcObject = stream;
      _stream = stream;
      preview = renderer;
      notifyListeners();
      await _place(true);
    } catch (_) {
      // Камеры нет или она занята — карточка без предпросмотра
    }
  }

  Future<void> _stopPreview() async {
    final renderer = preview, stream = _stream;
    preview = null;
    _stream = null;
    if (renderer != null) {
      renderer.srcObject = null;
      await renderer.dispose();
    }
    if (stream != null) {
      for (final t in stream.getTracks()) {
        await t.stop();
      }
      await stream.dispose();
    }
  }

  Future<void> hide() async {
    _generation++;
    info = null;
    notifyListeners();
    await _stopPreview();
    await nativeWindow.invokeMethod('hide').catchError((Object _) => null);
  }

  Future<void> act(String action) async {
    if (info == null) return;
    await hide();
    await toMain.invokeMethod('action', {'action': action});
  }
}

Future<IncomingController> startIncomingWindow() async {
  final controller = IncomingController();
  await toIncoming.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'show':
        unawaited(controller.show(asMap(call.arguments)));
      case 'hide':
        await controller.hide();
    }
    return true;
  });
  nativeWindow.setMethodCallHandler((call) async {
    if (call.method == 'closeRequested') await controller.act('decline');
  });
  runApp(smokeWindow(IncomingApp(controller: controller), shot: 'CHAT_SMOKE_INSHOT', play: 'CHAT_SMOKE_INDO', run: controller.act, when: () => controller.info != null));
  await toMain.invokeMethod('ready', {'kind': incomingWindowKind});
  return controller;
}

class IncomingApp extends StatelessWidget {
  const IncomingApp({super.key, required this.controller});

  final IncomingController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final theme = controller.info?['theme'] as Map?;
          final colors = CallColors(flag(theme?['dark']), '${theme?['accent'] ?? ''}');
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: colors.dark ? Brightness.dark : Brightness.light),
            color: Colors.transparent,
            home: Material(
              type: _opaque ? MaterialType.canvas : MaterialType.transparency,
              color: _opaque ? colors.modalBg : null,
              child: controller.info == null
                  ? const SizedBox.expand()
                  : Padding(
                      padding: _opaque ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 8, 12, 18),
                      child: Align(alignment: Alignment.topCenter, child: IncomingCard(key: ValueKey(controller.info), controller: controller, colors: colors)),
                    ),
            ),
          );
        },
      );
}

class IncomingCard extends StatefulWidget {
  const IncomingCard({super.key, required this.controller, required this.colors});

  final IncomingController controller;
  final CallColors colors;

  @override
  State<IncomingCard> createState() => _IncomingCardState();
}

class _IncomingCardState extends State<IncomingCard> with TickerProviderStateMixin {
  late final _ring = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..repeat();
  late final _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 280))..forward();

  @override
  void dispose() {
    _ring.dispose();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors, c = widget.controller, info = c.info ?? const <String, dynamic>{};
    final name = '${info['name'] ?? ''}';
    final group = c.group, video = c.video;
    final sub = group
        ? '${video ? 'Групповой видеозвонок' : 'Групповой аудиозвонок'}\n${info['by'] ?? ''} начал звонок · в нём ${info['count'] ?? 0}'
        : flag(info['conf'])
            ? 'Зовёт в разговор · ${video ? 'видео' : 'аудио'}…'
            : 'Входящий ${video ? 'видеозвонок' : 'аудиозвонок'}…';
    final card = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.modalBg,
        // Телефон: крупные углы, как у баннера входящего в iOS
        borderRadius: BorderRadius.circular(_opaque ? 0 : (isMobile ? 34 : 22)),
        boxShadow: _opaque ? null : colors.cardShadow,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
          child: Row(children: [
            SizedBox(
              width: 48,
              height: 48,
              child: Stack(clipBehavior: Clip.none, children: [
                for (final phase in const [0.0, .5])
                  Positioned(
                    left: -7,
                    top: -7,
                    right: -7,
                    bottom: -7,
                    child: AnimatedBuilder(
                      animation: _ring,
                      builder: (_, _) {
                        final t = (_ring.value + phase) % 1.0;
                        final k = Curves.easeOut.transform(t);
                        return Opacity(
                          opacity: .9 * (1 - k),
                          child: Transform.scale(
                            scale: .9 + .6 * k,
                            child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: colors.accent.withValues(alpha: .45), width: 1.5))),
                          ),
                        );
                      },
                    ),
                  ),
                Container(
                  width: 48,
                  height: 48,
                  foregroundDecoration: photoCircle(info['avatar'] as String?),
                  child: Avatar(size: 48, letters: initials(name), color: '${info['color'] ?? 'blue'}'),
                ),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: uiText(16, 700, colors.text, spacing: -.16), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Text(sub, style: uiText(12.5, 400, colors.text2)),
              ]),
            ),
          ]),
        ),
        if (c.preview != null) ...[
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 112,
              child: Stack(fit: StackFit.expand, children: [
                const ColoredBox(color: Color(0xFF0D1217)),
                rtc.RTCVideoView(c.preview!, mirror: true, objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Container(
                    height: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(color: colors.vpanel, borderRadius: BorderRadius.circular(7)),
                    alignment: Alignment.center,
                    child: Text('Вы · предпросмотр камеры', style: uiText(11, 600, Colors.white)),
                  ),
                ),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (video) ...[
          _button(colors, group ? 'Присоединиться с видео' : 'Принять с видео', AppIcon.video, 'accept-video', background: colors.ok, foreground: Colors.white, big: true),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: _button(colors, 'Только звук', AppIcon.phone, 'accept-audio')),
            const SizedBox(width: 8),
            Expanded(
              child: group
                  ? _button(colors, 'Не сейчас', null, 'decline')
                  : _button(colors, 'Отклонить', AppIcon.phone, 'decline', background: colors.dangerBg, foreground: colors.danger, hang: true),
            ),
          ]),
        ] else
          Row(children: [
            Expanded(
              child: group
                  ? _button(colors, 'Не сейчас', null, 'decline')
                  : _button(colors, 'Отклонить', AppIcon.phone, 'decline', background: colors.no, foreground: Colors.white, hang: true),
            ),
            const SizedBox(width: 8),
            Expanded(child: _button(colors, group ? 'Присоединиться' : 'Принять', AppIcon.phone, 'accept-audio', background: colors.ok, foreground: Colors.white)),
          ]),
      ]),
    );
    return FadeTransition(
      opacity: _in,
      child: SlideTransition(position: Tween(begin: const Offset(0, -.05), end: Offset.zero).animate(CurvedAnimation(parent: _in, curve: const Cubic(.22, 1, .36, 1))), child: card),
    );
  }

  Widget _button(CallColors colors, String text, AppIcon? icon, String action, {Color? background, Color? foreground, bool big = false, bool hang = false}) {
    var over = false, down = false;
    final base = background ?? colors.card2;
    final hover = background == null
        ? Color.lerp(colors.modalBg, colors.text, .14)!
        : (background == colors.dangerBg ? Color.lerp(colors.modalBg, colors.danger, .20)! : Color.lerp(background, Colors.white, .08)!);
    return StatefulBuilder(builder: (context, set) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => set(() => over = true),
        onExit: (_) => set(() => over = down = false),
        child: GestureDetector(
          onTapDown: (_) => set(() => down = true),
          onTapCancel: () => set(() => down = false),
          onTap: () => unawaited(widget.controller.act(action)),
          child: AnimatedScale(
            scale: down ? .95 : 1,
            duration: const Duration(milliseconds: 150),
            child: Container(
              height: isMobile ? 50 : (big ? 46 : 40),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: over ? hover : base, borderRadius: BorderRadius.circular(isMobile ? 25 : 12)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Transform.rotate(angle: hang ? 135 * pi / 180 : 0, child: Ic(icon, size: 16, color: foreground ?? colors.text)),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(text, style: uiText(big ? 14 : 13, 600, foreground ?? colors.text), maxLines: 1, softWrap: false)),
              ]),
            ),
          ),
        ),
      );
    });
  }
}
