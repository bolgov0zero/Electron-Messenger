import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;
import 'package:material_ui/material_ui.dart';

import '../core/flag.dart';
import '../core/format.dart';
import '../platform/mobile.dart';
import '../smoke.dart';
import '../ui/design/icons.dart';
import '../ui/design/tokens.dart';
import 'bridge.dart';
import 'call_engine.dart';
import 'call_theme.dart';
import 'share_overlay.dart';
import '../ui/design/controls.dart';

// Окно разговора — call.html и call.css.

/// Запуск окна разговора: своя связь с главным окном и свой движок звонка.
Future<CallEngine> startCallWindow() async {
  final certs = PinnedCerts();
  HttpOverrides.global = certs;
  final engine = CallEngine(certs, media: Platform.environment['CHAT_SMOKE_NOMEDIA'] != '1');
  await toCall.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'open':
        // Соединение идёт своим ходом: главное окно ждать его не должно
        engine.open(asMap(call.arguments));
      case 'cmd':
        await engine.command(asMap(call.arguments));
      case 'close':
        await engine.close();
    }
    return true;
  });
  // Рамка и плашка «Остановить» живут ровно столько, сколько идёт показ экрана
  final overlay = ShareOverlay();
  var shown = false;
  engine.addListener(() {
    final source = engine.screen ? engine.shared : null;
    if ((source != null) == shown) return;
    shown = source != null;
    unawaited(source == null ? overlay.hide() : overlay.show(source));
  });
  nativeWindow.setMethodCallHandler((call) async {
    if (call.method == 'closeRequested') await engine.windowClosed();
    if (call.method == 'shareStop') await engine.setScreen(null);
  });
  runApp(smokeWindow(CallWindowApp(engine: engine), shot: 'CHAT_SMOKE_CALLSHOT', play: 'CHAT_SMOKE_CALLDO', when: () => engine.phase == 'live', run: (command) {
    switch (command) {
      case 'people':
        engine.askPeople();
      case 'mic':
        engine.setMicrophone(!engine.mic);
      case 'cam':
        engine.setCamera(!engine.cam);
      case 'screen':
        engine.toggleScreen();
      case 'overlay':
        // Рамка и плашка без самой трансляции: проверка без разрешения на запись экрана
        unawaited(overlay.show(const ScreenSource('0', '', true, null)));
      case 'share' || 'sharewin':
        // Показ первого экрана или окна из списка — без выбора мышью
        unawaited(engine.toggleScreen().then((_) async {
          final source = engine.sources?.where((s) => s.screen == (command == 'share')).firstOrNull;
          stdout.writeln('SMOKE источников показа: ${engine.sources?.length}');
          if (source != null) await engine.setScreen(source.id);
        }));
      case 'video':
        // Что на самом деле идёт по сети: снимок окна видео не захватывает, поэтому смотрим счётчики кадров
        unawaited(() async {
          for (final p in engine.participants) {
            final track = CallEngine.videoOf(p, TrackSource.screenShareVideo);
            if (track is LocalVideoTrack) {
              for (final s in await track.getSenderStats()) {
                stdout.writeln('SMOKE экран отдаём: ${s.frameWidth}×${s.frameHeight}, кадров ${s.framesSent}, байт ${s.bytesSent}, ограничение ${s.qualityLimitationReason}');
              }
            } else if (track is RemoteVideoTrack) {
              final s = await track.getReceiverStats();
              stdout.writeln('SMOKE экран получаем: ${s?.frameWidth}×${s?.frameHeight}, кадров ${s?.framesDecoded}, байт ${s?.bytesReceived}');
            }
          }
        }());
      case 'end':
        engine.askEnd();
      case 'state':
        stdout.writeln('SMOKE окно звонка: ${engine.phase} участников ${engine.participants.length} «${engine.status}» показ ${engine.screen}, чужой ${engine.remoteScreen}');
    }
  }));
  await toMain.invokeMethod('ready', {'kind': callWindowKind});
  return engine;
}

class CallWindowApp extends StatelessWidget {
  const CallWindowApp({super.key, required this.engine});

  final CallEngine engine;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: engine,
        builder: (context, _) {
          final theme = engine.init?['theme'] as Map?;
          final colors = CallColors(flag(theme?['dark']), '${theme?['accent'] ?? ''}');
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: colors.dark ? Brightness.dark : Brightness.light, scaffoldBackgroundColor: colors.modalBg),
            home: Scaffold(
              backgroundColor: colors.modalBg,
              body: engine.init == null ? const SizedBox.shrink() : CallView(engine: engine, colors: colors),
            ),
          );
        },
      );
}

class CallView extends StatelessWidget {
  const CallView({super.key, required this.engine, required this.colors, this.onMinimize});

  /// Телефон: свернуть разговор и вернуться к переписке.
  final VoidCallback? onMinimize;

  final CallEngine engine;
  final CallColors colors;

  @override
  Widget build(BuildContext context) {
    final list = engine.participants;
    final screens = _screens();
    final grid = engine.group || screens.isNotEmpty;
    final title = engine.group ? '${engine.peerName.isEmpty ? 'Группа' : engine.peerName} · ${list.length}' : (engine.peerName.isEmpty ? 'Звонок' : engine.peerName);
    final body = Column(children: [
      // Телефон: имя крупно по центру, под ним состояние — как в звонке iOS; свернуть — стеклянным кругом слева
      if (isMobile)
        SizedBox(
          height: 92,
          child: Stack(children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 72),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(24, 600, colors.text, line: 30), textScaler: TextScaler.noScaling),
                  const SizedBox(height: 2),
                  Text(engine.status, style: tabular(uiText(15, 400, colors.text2, line: 20)), textScaler: TextScaler.noScaling),
                ]),
              ),
            ),
            if (onMinimize != null)
              Positioned(
                left: 14,
                top: 8,
                child: _Press(
                  color: const Color(0x24FFFFFF),
                  radius: 22,
                  onTap: onMinimize!,
                  child: SizedBox(width: 44, height: 44, child: Center(child: Ic(AppIcon.chevron, size: 22, color: colors.text))),
                ),
              ),
          ]),
        )
      else
      SizedBox(
        height: 52,
        child: Stack(children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: isMobile ? null : (_) => nativeWindow.invokeMethod('drag'),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: Platform.isMacOS ? 84 : 16),
                child: Center(
                  child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Flexible(child: Text(title, style: uiText(13.5, 700, colors.text), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Text(engine.status, style: tabular(uiText(12.5, 600, colors.accentInk))),
                ]),
                ),
              ),
            ),
          ),
          if (engine.quality.isNotEmpty && engine.phase == 'live' && !isMobile) Positioned(right: 16, top: 13, child: _QualityChip(engine.quality, colors)),
          if (onMinimize != null)
            Positioned(left: 8, top: 6, child: IconBtn(icon: (_) => Ic(AppIcon.chevron, size: 22, color: colors.text), onTap: onMinimize!)),
        ]),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: LayoutBuilder(builder: (context, box) {
            return Stack(children: [
              if (grid)
                Positioned.fill(bottom: isMobile ? 100 : 84, child: _grid(context, list, screens))
              else
                Positioned.fill(child: _remote(box)),
              if (!grid && engine.cam && engine.room != null) _pip(box),
              Positioned(left: 0, right: 0, bottom: 8, child: Center(child: _controls())),
              if (engine.link && engine.owner && engine.waiting.isNotEmpty) Positioned(top: 10, right: 10, child: _Waiting(engine, colors, box.maxHeight / 2)),
            ]);
          }),
        ),
      ),
    ]);
    return LayoutBuilder(
      builder: (context, window) => Stack(children: [
        Positioned.fill(child: body),
        if (engine.note.isNotEmpty)
          Positioned(
            // На телефоне шапка выше: под именем и состоянием
            top: isMobile ? 100 : 60,
            left: 0,
            right: 0,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: window.maxWidth * .8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(color: colors.vpanel, borderRadius: BorderRadius.circular(isMobile ? 24 : 10)),
                  child: Text(engine.note, style: uiText(13, 600, Colors.white), textAlign: TextAlign.center),
                ),
              ),
            ),
          ),
        if (engine.people != null) Positioned.fill(child: _PeoplePicker(engine, colors)),
        if (engine.sources != null) Positioned.fill(child: _ScreenPicker(engine, colors)),
      ]),
    );
  }

  // ── Двое ──

  Widget _remote(BoxConstraints box) {
    final p = engine.room?.remoteParticipants.values.firstOrNull;
    final track = p == null ? null : CallEngine.videoOf(p, TrackSource.screenShareVideo) ?? CallEngine.videoOf(p, TrackSource.camera);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: const Color(0xFF0D1217),
        child: Stack(fit: StackFit.expand, children: [
          if (track != null)
            engine.remoteScreen
                ? VideoTrackRenderer(track, key: ValueKey(track.sid), fit: VideoViewFit.contain, autoCenter: false)
                : _CameraView(track, key: ValueKey(track.sid))
          else
            _Placeholder(hue: hueOf(engine.peerId), child: _bigAvatar(engine.peerName, hueOf(engine.peerId), min(min(box.maxWidth, box.maxHeight) * .34, 200), min(min(box.maxWidth, box.maxHeight) * .11, 64), engine.photoOf(engine.peerId))),
          Positioned(
            left: 12,
            top: 12,
            child: _NameChip(colors: colors, name: engine.peerName, muted: !engine.remoteMic && p != null),
          ),
        ]),
      ),
    );
  }

  Widget _pip(BoxConstraints box) {
    final track = CallEngine.videoOf(engine.room!.localParticipant!, TrackSource.camera);
    // Телефон: камера вертикальная, окошко передвигают и оно не заходит на кнопки
    if (isMobile) return SelfView(key: const ValueKey('self-view'), area: Size(box.maxWidth, box.maxHeight - 104), track: track, colors: colors);
    final width = min(220.0, box.maxWidth * .28);
    return Positioned(
      right: 16,
      bottom: 88,
      width: width,
      height: width * 10 / 16,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0D1217),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [const BoxShadow(color: Colors.white, spreadRadius: 2), cssShadow(0, 8, 20, const Color(0x59000000))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(fit: StackFit.expand, children: [
            if (track != null) VideoTrackRenderer(track, key: ValueKey(track.sid), fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror, autoCenter: false),
            Positioned(left: 8, bottom: 8, child: _NameChip(colors: colors, name: 'Вы', kind: _Chip.pip)),
          ]),
        ),
      ),
    );
  }

  Widget _bigAvatar(String name, int hue, double size, double font, [String? photo]) => Container(
        foregroundDecoration: photoCircle(photo),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [hsl(hue, .62, .52), hsl(hue + 28, .68, .40)]),
          border: Border.all(color: const Color(0x40FFFFFF)),
        ),
        child: Text(initials(name), style: uiText(font, 700, Colors.white, line: (font * 1.3).roundToDouble())),
      );

  // ── Группа и показ экрана ──

  List<({String id, bool self, String name, VideoTrack? track})> _screens() {
    final room = engine.room;
    if (room == null) return const [];
    return [
      if (engine.screen) (id: 'me', self: true, name: 'Вы', track: null),
      for (final p in room.remoteParticipants.values)
        if (CallEngine.videoOf(p, TrackSource.screenShareVideo) case final track?) (id: p.identity, self: false, name: p.name.isEmpty ? 'Участник' : p.name, track: track),
    ];
  }

  Widget _grid(BuildContext context, List<Participant> list, List<({String id, bool self, String name, VideoTrack? track})> screens) {
    final pending = engine.pending;
    if (screens.isEmpty) {
      final count = min(list.length + pending.length, 12);
      final columns = count <= 1 ? 1 : (count == 2 || count == 4 ? 2 : (const [7, 8, 10, 11, 12].contains(count) ? 4 : 3));
      final tiles = [for (final p in list) _personTile(p), for (final u in pending) _pendingTile(u)];
      final rows = (tiles.length / columns).ceil();
      return Column(children: [
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: 10),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: 10),
                Expanded(child: r * columns + c < tiles.length ? tiles[r * columns + c] : const SizedBox.shrink()),
              ],
            ]),
          ),
        ],
      ]);
    }
    // Режим «докладчик»: сверху полоса из уменьшенных плиток, остальное окно — показываемый экран
    final main = screens.where((s) => s.id == engine.screenPick).firstOrNull ?? screens.last;
    return Column(children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 216),
        child: SingleChildScrollView(
          child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (final p in list) SizedBox(width: 168, height: 104, child: _personTile(p, small: true)),
            for (final s in screens)
              if (s.id != main.id && !s.self)
                SizedBox(
                  width: 168,
                  height: 104,
                  child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: () => engine.pickScreen(s.id), child: _screenTile(s.name, s.track!, 12))),
                ),
            for (final u in pending) SizedBox(width: 168, height: 104, child: _pendingTile(u, small: true)),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ColoredBox(
            color: Colors.black,
            child: main.self ? _ownScreen() : _screenTile(main.name, main.track!, 0),
          ),
        ),
      ),
    ]);
  }

  Widget _ownScreen() => _Placeholder(
        hue: 200,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: colors.accentFill, borderRadius: BorderRadius.circular(20)),
            child: const Center(child: Ic(screenIcon, size: 30, color: Colors.white)),
          ),
          const SizedBox(height: 12),
          Text('Вы показываете экран', style: uiText(16, 700, Colors.white)),
          const SizedBox(height: 12),
          _Press(
            color: colors.no,
            radius: 12,
            onTap: () => engine.setScreen(null),
            // Кнопка по ширине подписи: без IntrinsicWidth выравнивание растягивает её на всю сцену
            child: IntrinsicWidth(child: Container(height: 38, padding: const EdgeInsets.symmetric(horizontal: 20), alignment: Alignment.center, child: Text('Остановить показ', style: uiText(13, 700, Colors.white)))),
          ),
        ]),
      );

  Widget _screenTile(String name, VideoTrack track, double radius) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: Colors.black,
          child: Stack(fit: StackFit.expand, children: [
            VideoTrackRenderer(track, key: ValueKey(track.sid), fit: VideoViewFit.contain, autoCenter: false),
            Positioned(left: 10, bottom: 10, child: _NameChip(colors: colors, name: '$name · экран')),
          ]),
        ),
      );

  Widget _personTile(Participant p, {bool small = false}) {
    final self = p == engine.room?.localParticipant;
    final track = CallEngine.videoOf(p, TrackSource.camera);
    final microphone = p.getTrackPublicationBySource(TrackSource.microphone);
    final guest = RegExp(r'^g\d').hasMatch(p.identity);
    final uid = guest ? 0 : int.tryParse(p.identity.replaceFirst(RegExp(r'^\D+'), '')) ?? 0;
    final name = self ? 'Вы' : (p.name.isEmpty ? 'Участник' : p.name);
    final radius = small ? 12.0 : 16.0;
    return _Tile(
      radius: radius,
      ring: engine.speaking.contains(p.identity) ? colors.accent : null,
      kick: engine.link && engine.owner && !self && RegExp(r'^[gu]\d+$').hasMatch(p.identity) ? () => engine.linkAction('kick', {'key': p.identity}) : null,
      colors: colors,
      child: LayoutBuilder(builder: (context, box) {
        final size = small ? 44.0 : min(box.maxWidth * .4, 110.0);
        final font = small ? 15.0 : min(min(box.maxWidth, box.maxHeight) * .2, 32.0);
        return Stack(fit: StackFit.expand, children: [
          if (track != null)
            _CameraView(track, key: ValueKey(track.sid), mirror: self)
          else
            _Placeholder(hue: hueOf(uid), child: _bigAvatar(name, hueOf(uid), size, font, engine.photoOf(uid))),
          Positioned(
            left: small ? 6 : 10,
            bottom: small ? 6 : 10,
            child: _NameChip(colors: colors, name: name, muted: microphone == null || microphone.muted, self: self, guest: guest && !self, kind: small ? _Chip.strip : _Chip.tile),
          ),
        ]);
      }),
    );
  }

  Widget _pendingTile(Map<String, dynamic> u, {bool small = false}) {
    final name = '${u['name'] ?? ''}', hue = hueOf((u['id'] as num?)?.toInt() ?? 0);
    return Opacity(
      opacity: .78,
      child: _Tile(
        radius: small ? 12 : 16,
        colors: colors,
        child: LayoutBuilder(builder: (context, box) {
          return Stack(fit: StackFit.expand, children: [
            _Placeholder(hue: hue, child: _bigAvatar(name, hue, small ? 44 : min(box.maxWidth * .4, 110), small ? 15 : min(min(box.maxWidth, box.maxHeight) * .2, 32), engine.photoOf((u['id'] as num?)?.toInt() ?? 0))),
            Positioned(left: 10, bottom: 10, child: _NameChip(colors: colors, name: '$name · звоним…', kind: small ? _Chip.strip : _Chip.tile)),
          ]);
        }),
      ),
    );
  }

  // ── Панель управления ──

  /// Телефон: круглые кнопки с подписями.
  Widget _phoneControls() {
    Widget circle(AppIcon icon, String label, VoidCallback onTap, {bool on = false, Color? color, double turn = 0}) => Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            button: true,
            label: label,
            child: _Press(
              color: color ?? (on ? Colors.white : const Color(0x2EFFFFFF)),
              radius: 32,
              brighten: true,
              onTap: onTap,
              child: SizedBox(
                  width: 64, height: 64, child: Center(child: Transform.rotate(angle: turn, child: Ic(icon, size: 27, color: on ? const Color(0xFF1C1C1E) : Colors.white)))),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, style: uiText(12, 500, colors.text, line: 15), textScaler: TextScaler.noScaling),
        ]);
    final add = flag(engine.init?['canAdd']) && engine.phase == 'live';
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, child) in [
          circle(engine.mic ? AppIcon.mic : micOffIcon, 'Микрофон', () => engine.setMicrophone(!engine.mic), on: !engine.mic),
          circle(engine.cam ? AppIcon.video : camOffIcon, 'Камера', () => engine.setCamera(!engine.cam), on: engine.cam),
          _SpeakerButton(colors: colors, video: engine.cam, builder: (on, toggle) => circle(speakerIcon, 'Динамик', toggle, on: on)),
          if (add) circle(addPersonIcon, 'Добавить', engine.askPeople),
          circle(AppIcon.phone, 'Завершить', engine.askEnd, color: const Color(0xFFFF3B30), turn: 135 * pi / 180),
        ].indexed)
          Padding(padding: EdgeInsets.only(left: i == 0 ? 0 : 18), child: child),
      ]),
    );
  }

  Widget _controls() {
    if (isMobile) return _phoneControls();
    Widget button({required AppIcon icon, required VoidCallback onTap, required String tip, Color? background, Color? foreground}) => Tooltip(
          message: tip,
          waitDuration: const Duration(milliseconds: 600),
          child: _Press(
            color: background ?? colors.vbtn,
            hover: background ?? colors.vbtn2,
            radius: 14,
            onTap: onTap,
            child: SizedBox(width: 54, height: 54, child: Center(child: Ic(icon, size: 22, color: foreground ?? Colors.white))),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: colors.vpanel, borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        button(
            icon: engine.mic ? AppIcon.mic : micOffIcon,
            tip: 'Микрофон',
            background: engine.mic ? null : Colors.white,
            foreground: engine.mic ? null : const Color(0xFF1D1B19),
            onTap: () => engine.setMicrophone(!engine.mic)),
        const SizedBox(width: 8),
        button(
            icon: engine.cam ? AppIcon.video : camOffIcon,
            tip: 'Камера',
            background: engine.cam ? null : Colors.white,
            foreground: engine.cam ? null : const Color(0xFF1D1B19),
            onTap: () => engine.setCamera(!engine.cam)),
        // Показ экрана на iOS требует отдельного расширения — его пока нет
        if (!isMobile) ...[
          const SizedBox(width: 8),
          button(icon: screenIcon, tip: 'Показать экран', background: engine.screen ? colors.accentFill : null, onTap: engine.toggleScreen),
        ] else ...[
          const SizedBox(width: 8),
          _SpeakerButton(colors: colors, video: engine.cam, builder: (on, toggle) => button(
              icon: speakerIcon,
              tip: 'Громкая связь',
              background: on ? Colors.white : null,
              foreground: on ? const Color(0xFF1D1B19) : null,
              onTap: toggle)),
        ],
        if (flag(engine.init?['canAdd']) && engine.phase == 'live') ...[
          const SizedBox(width: 8),
          button(icon: addPersonIcon, tip: 'Добавить в звонок', onTap: engine.askPeople),
        ],
        const SizedBox(width: 8),
        _Press(
          color: colors.no,
          radius: 14,
          brighten: true,
          onTap: engine.askEnd,
          child: Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Transform.rotate(angle: 135 * pi / 180, child: Ic(AppIcon.phone, size: isMobile ? 22 : 14, color: Colors.white)),
              if (!isMobile) ...[
                const SizedBox(width: 9),
                Text('Завершить', style: uiText(14, 700, Colors.white)),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Громкая связь: у видеозвонка включена сразу.
class _SpeakerButton extends StatefulWidget {
  const _SpeakerButton({required this.colors, required this.video, required this.builder});

  final CallColors colors;
  final bool video;
  final Widget Function(bool on, VoidCallback toggle) builder;

  @override
  State<_SpeakerButton> createState() => _SpeakerButtonState();
}

class _SpeakerButtonState extends State<_SpeakerButton> {
  late var _on = widget.video;

  @override
  Widget build(BuildContext context) => widget.builder(_on, () {
        setState(() => _on = !_on);
        unawaited(AudioManager.instance.setSpeakerOutputPreferred(_on));
      });
}

/// Кнопка с наведением и лёгким нажатием, как в CSS окон звонка.
class _Press extends StatefulWidget {
  const _Press({required this.child, required this.color, required this.radius, required this.onTap, this.hover, this.brighten = false});

  final Widget child;
  final Color color;
  final Color? hover;
  final double radius;
  final bool brighten;
  final VoidCallback onTap;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  var _over = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final color = !_over ? widget.color : widget.hover ?? (widget.brighten ? Color.lerp(widget.color, Colors.white, .1)! : widget.color);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = _down = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? .95 : 1,
          duration: const Duration(milliseconds: 150),
          child: AnimatedContainer(duration: const Duration(milliseconds: 150), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(widget.radius)), child: widget.child),
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.hue, required this.child});

  final int hue;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(0, -.4), radius: .9, colors: [hsl(hue, .22, .30), hsl(hue, .24, .16)])),
        child: Center(child: child),
      );
}

class _Tile extends StatefulWidget {
  const _Tile({required this.child, required this.radius, required this.colors, this.ring, this.kick});

  final Widget child;
  final double radius;
  final CallColors colors;
  final Color? ring;
  /// Администратор звонка по ссылке исключает участника с плитки.
  final VoidCallback? kick;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  var _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0D1217),
            borderRadius: BorderRadius.circular(widget.radius),
            boxShadow: widget.ring == null ? null : [BoxShadow(color: widget.ring!, spreadRadius: 3)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(widget.radius),
            child: Stack(fit: StackFit.expand, children: [
              widget.child,
              if (widget.kick != null && _over)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Tooltip(
                    message: 'Исключить из звонка',
                    child: _Press(
                      color: widget.colors.vpanel,
                      hover: widget.colors.no,
                      radius: 8,
                      onTap: widget.kick!,
                      child: const SizedBox(width: 28, height: 28, child: Center(child: Ic(AppIcon.close, size: 15, color: Colors.white))),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// Где стоит плашка имени: у собеседника, на своей картинке, на плитке группы или в полосе над экраном.
enum _Chip {
  remote(26, 10, 6, 8, 12),
  pip(22, 9, 5, 7, 11),
  tile(26, 10, 4, 8, 12),
  strip(20, 8, 0, 7, 11);

  const _Chip(this.height, this.padding, this.mutedLeft, this.radius, this.font);
  final double height, padding, mutedLeft, radius, font;
}

class _NameChip extends StatelessWidget {
  const _NameChip({required this.colors, required this.name, this.muted = false, this.self = false, this.guest = false, this.kind = _Chip.remote});

  final CallColors colors;
  final String name;
  final bool muted, self, guest;
  final _Chip kind;

  @override
  Widget build(BuildContext context) {
    final small = kind == _Chip.strip;
    return Container(
      height: kind.height,
      padding: EdgeInsets.only(left: muted ? kind.mutedLeft : kind.padding, right: kind.padding),
      decoration: BoxDecoration(color: self ? colors.accentFill : colors.vpanel, borderRadius: BorderRadius.circular(kind.radius)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (muted)
          Container(
            width: small ? 16 : 18,
            height: small ? 16 : 18,
            margin: const EdgeInsets.only(right: 6),
            decoration: BoxDecoration(color: colors.no, borderRadius: BorderRadius.circular(small ? 5 : 6)),
            child: Center(child: Ic(micOffIcon, size: small ? 10 : 12, color: Colors.white)),
          ),
        Text(name, style: uiText(kind.font, 600, Colors.white)),
        if (guest)
          Container(
            margin: const EdgeInsets.only(left: 10),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: const Color(0x38FFFFFF), borderRadius: BorderRadius.circular(6)),
            child: Text('гость', style: uiText(10.5, 700, Colors.white)),
          ),
      ]),
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip(this.quality, this.colors);

  final String quality;
  final CallColors colors;

  @override
  Widget build(BuildContext context) {
    final (label, bars, color) = switch (quality) {
      'excellent' => ('Отлично', 4, const Color(0xFF4BE08A)),
      'good' => ('Хорошо', 3, const Color(0xFF4BE08A)),
      'poor' => ('Слабая связь', 2, const Color(0xFFF0B13C)),
      _ => ('Связь потеряна', 1, const Color(0xFFEF6A5A)),
    };
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: colors.surf2, borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, h) in const [4.0, 7.0, 10.0, 12.0].indexed) ...[
          if (i > 0) const SizedBox(width: 2),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(width: 3, height: h, decoration: BoxDecoration(color: color.withValues(alpha: i < bars ? 1 : (bars == 3 ? .35 : .3)), borderRadius: BorderRadius.circular(1))),
            ),
          ),
        ],
        const SizedBox(width: 7),
        Text(label, style: uiText(12, 600, colors.text2)),
      ]),
    );
  }
}

/// Звонок по ссылке: кто ждёт входа (только хозяину).
class _Waiting extends StatelessWidget {
  const _Waiting(this.engine, this.colors, this.maxHeight);

  final CallEngine engine;
  final CallColors colors;
  final double maxHeight;

  Widget _button(String text, Color background, Color foreground, VoidCallback onTap) => _Press(
        color: background,
        radius: 10,
        brighten: true,
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), child: Text(text, style: uiText(12.5, 600, foreground), textAlign: TextAlign.center)),
      );

  @override
  Widget build(BuildContext context) => Container(
        width: 310,
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: colors.modalBg, borderRadius: BorderRadius.circular(16), boxShadow: colors.popShadow),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('ОЖИДАЮТ ВХОДА', style: uiText(11, 700, colors.muted, spacing: .44))),
            if (engine.waiting.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: _button('Впустить всех (${engine.waiting.length})', colors.accentFill, Colors.white, () => engine.linkAction('admit', {'guest_id': 'all'})),
              ),
            for (final g in engine.waiting)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(child: Text('${g['name']}', style: uiText(13, 600, colors.text), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  _button('Впустить', colors.accentFill, Colors.white, () => engine.linkAction('admit', {'guest_id': g['id']})),
                  const SizedBox(width: 6),
                  _button('Отклонить', colors.surf2, colors.danger, () => engine.linkAction('reject', {'guest_id': g['id']})),
                ]),
              ),
          ]),
        ),
      );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.colors, required this.width, required this.title, required this.child, required this.onCancel});

  final CallColors colors;
  final double width;
  final String title;
  final Widget child;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onCancel,
        child: ColoredBox(
          color: colors.scrim,
          child: LayoutBuilder(builder: (context, box) {
            return Center(
              child: GestureDetector(
                onTap: () {},
                child: Container(
                  width: min(width, box.maxWidth * .92),
                  constraints: BoxConstraints(maxHeight: box.maxHeight * .86),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: colors.modalBg, borderRadius: BorderRadius.circular(22), boxShadow: colors.popShadow),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.fromLTRB(4, 2, 4, 12), child: Text(title, style: uiText(15, 700, colors.text))),
                    Flexible(child: child),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 14, 4, 2),
                      child: _Press(
                        color: colors.card2,
                        hover: Color.lerp(colors.modalBg, colors.text, .14),
                        radius: 12,
                        onTap: onCancel,
                        child: Container(height: 40, width: 100, alignment: Alignment.center, child: Text('Отмена', style: uiText(13, 600, colors.text))),
                      ),
                    ),
                  ]),
                ),
              ),
            );
          }),
        ),
      );
}

class _ScreenPicker extends StatelessWidget {
  const _ScreenPicker(this.engine, this.colors);

  final CallEngine engine;
  final CallColors colors;

  @override
  Widget build(BuildContext context) {
    final sources = engine.sources!;
    return _Sheet(
      colors: colors,
      width: 760,
      title: 'Что показать?',
      onCancel: engine.cancelPicker,
      child: GridView.builder(
        shrinkWrap: true,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 250, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.34),
        itemCount: sources.length,
        itemBuilder: (context, i) {
          final s = sources[i];
          return _Press(
            color: colors.surf2,
            hover: colors.card2,
            radius: 16,
            onTap: () => engine.setScreen(s.id),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ColoredBox(
                      color: Colors.black,
                      child: s.thumb == null || s.thumb!.isEmpty ? const SizedBox.expand() : Image.memory(s.thumb!, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(s.screen ? 'Экран · ${s.name}' : s.name, style: uiText(12, 600, colors.text), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _PeoplePicker extends StatefulWidget {
  const _PeoplePicker(this.engine, this.colors);

  final CallEngine engine;
  final CallColors colors;

  @override
  State<_PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<_PeoplePicker> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors, engine = widget.engine;
    final inRoom = {for (final p in engine.room?.remoteParticipants.values ?? const <RemoteParticipant>[]) p.identity};
    final q = _query.trim().toLowerCase();
    final items = [
      for (final u in engine.people ?? const <Map<String, dynamic>>[])
        if (!inRoom.contains('u${u['id']}') && (q.isEmpty || '${u['name']}'.toLowerCase().contains(q))) u,
    ].take(80).toList();
    return _Sheet(
      colors: colors,
      width: 380,
      title: 'Добавить в звонок',
      onCancel: engine.closePeople,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 44,
          child: EdgeCaret(child: TextField(
            contextMenuBuilder: inputMenu,
            autofocus: true,
            style: uiText(14, 400, colors.text),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Найти человека',
              hintStyle: uiText(14, 400, colors.muted),
              filled: true,
              fillColor: colors.surf2,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.transparent)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: colors.accent)),
            ),
          )),
        ),
        const SizedBox(height: 10),
        Flexible(
          child: items.isEmpty
              ? Padding(padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8), child: Center(child: Text('Никого не нашли', style: uiText(13, 400, colors.muted))))
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, i) {
                      final u = items[i], name = '${u['name']}', hue = hueOf((u['id'] as num?)?.toInt() ?? 0);
                      return _Press(
                        color: Colors.transparent,
                        hover: colors.hover,
                        radius: 12,
                        onTap: () => engine.addPerson(u),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(children: [
                            Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: hsl(hue, .40, .42)),
                              foregroundDecoration: photoCircle(engine.photoOf((u['id'] as num?)?.toInt() ?? 0)),
                              child: Text(initials(name), style: uiText(13, 600, Colors.white)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: Text(name, style: uiText(14, 600, colors.text), maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ]),
    );
  }
}

/// Своя камера на телефоне: окошко той же формы, что и кадр, переносится пальцем и остаётся в ближайшем углу.
/// [area] — место над кнопками звонка: ниже окошко не опускается.
class SelfView extends StatefulWidget {
  const SelfView({super.key, required this.area, required this.colors, this.track, this.picture});

  final Size area;
  final CallColors colors;
  final VideoTrack? track;

  /// Что показывать вместо камеры (для тестов).
  final Widget? picture;

  @override
  State<SelfView> createState() => _SelfViewState();
}

class _SelfViewState extends State<SelfView> {
  rtc.RTCVideoRenderer? _renderer;
  Future<void>? _ready;
  var _corner = Alignment.bottomRight;
  Offset? _drag;

  @override
  void dispose() {
    final renderer = _renderer;
    if (renderer != null) unawaited(_ready!.then((_) => renderer.dispose()));
    super.dispose();
  }

  /// Левый верхний угол окошка в углу [corner]. Сверху слева — имя собеседника: под ним.
  Offset _at(Alignment corner, Size size) => Offset(
      corner.x < 0 ? 12 : widget.area.width - size.width - 12, corner.y < 0 ? (corner.x < 0 ? 56 : 12) : widget.area.height - size.height - 4);

  @override
  Widget build(BuildContext context) {
    if (widget.track != null && _renderer == null) {
      _renderer = rtc.RTCVideoRenderer();
      _ready = _renderer!.initialize().then((_) {
        if (mounted) setState(() {});
      });
    }
    final renderer = _renderer;
    if (renderer == null) return _view(9 / 16, widget.picture);
    return ValueListenableBuilder(
      valueListenable: renderer,
      // До первого кадра форма неизвестна: телефон чаще держат вертикально
      builder: (context, value, _) => _view(
          value.width > 0 && value.height > 0 ? value.aspectRatio.clamp(9 / 16, 16 / 9) : 9 / 16,
          renderer.textureId == null || widget.track == null
              ? null
              : VideoTrackRenderer(widget.track!,
                  key: ValueKey(widget.track!.sid), cachedRenderer: renderer, autoDisposeRenderer: false, fit: VideoViewFit.cover, mirrorMode: VideoViewMirrorMode.mirror, autoCenter: false)),
    );
  }

  Widget _view(double aspect, Widget? video) {
    // Вертикальный кадр — узкое окошко, горизонтальный (телефон повёрнут) — шире
    final width = aspect < 1 ? min(120.0, widget.area.width * .3) : min(190.0, widget.area.width * .46);
    final size = Size(width, width / aspect);
    final at = _drag ?? _at(_corner, size);
    return AnimatedPositioned(
      duration: _drag == null ? const Duration(milliseconds: 280) : Duration.zero,
      curve: Curves.easeOutCubic,
      left: at.dx,
      top: at.dy,
      width: size.width,
      height: size.height,
      child: GestureDetector(
        onPanStart: (_) => setState(() => _drag = _at(_corner, size)),
        onPanUpdate: (d) => setState(() {
          final next = (_drag ?? at) + d.delta;
          _drag = Offset(next.dx.clamp(0, max(0, widget.area.width - size.width)), next.dy.clamp(0, max(0, widget.area.height - size.height)));
        }),
        onPanEnd: (d) => _drop(size, d.velocity.pixelsPerSecond),
        onPanCancel: () => _drop(size, Offset.zero),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0D1217),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [const BoxShadow(color: Colors.white, spreadRadius: 2), cssShadow(0, 8, 20, const Color(0x59000000))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(fit: StackFit.expand, children: [
              // Проигрыватель своей камеры сам ловит щипок и касание и забрал бы перетаскивание себе
              if (video != null) IgnorePointer(child: video),
              Positioned(left: 8, bottom: 8, child: _NameChip(colors: widget.colors, name: 'Вы', kind: _Chip.pip)),
            ]),
          ),
        ),
      ),
    );
  }

  // Бросок учитывается: окошко уезжает в тот угол, куда его толкнули
  void _drop(Size size, Offset velocity) {
    final end = (_drag ?? _at(_corner, size)) + velocity * .12 + Offset(size.width / 2, size.height / 2);
    setState(() {
      _corner = Alignment(end.dx < widget.area.width / 2 ? -1 : 1, end.dy < widget.area.height / 2 ? -1 : 1);
      _drag = null;
    });
  }
}

/// Как вписать камеру: вертикальная (телефон) в широком окне — целиком, с полями по бокам, иначе она теряла бы
/// верх и низ. В остальном — на всё место, как в клиенте. [aspect] — ширина к высоте, до первого кадра 1.
VideoViewFit cameraFit(double aspect, Size box) => aspect < 1 && box.width > box.height ? VideoViewFit.contain : VideoViewFit.cover;

/// Камера участника звонка. Проигрыватель свой: по нему видно, какой формы приходит кадр.
class _CameraView extends StatefulWidget {
  const _CameraView(this.track, {super.key, this.mirror = false});

  final VideoTrack track;
  final bool mirror;

  @override
  State<_CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<_CameraView> {
  final _renderer = rtc.RTCVideoRenderer();
  late final Future<void> _ready = _renderer.initialize();

  @override
  void dispose() {
    unawaited(_ready.then((_) => _renderer.dispose()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _ready,
        builder: (context, ready) => ready.connectionState != ConnectionState.done
            ? const SizedBox.expand()
            : LayoutBuilder(
                builder: (context, box) => ValueListenableBuilder(
                  valueListenable: _renderer,
                  builder: (context, value, _) => VideoTrackRenderer(
                    widget.track,
                    cachedRenderer: _renderer,
                    autoDisposeRenderer: false,
                    fit: cameraFit(value.aspectRatio, box.biggest),
                    mirrorMode: widget.mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off,
                    autoCenter: false,
                  ),
                ),
              ),
      );
}

/// Фото участника кругом поверх букв; null — фото нет.
BoxDecoration? photoCircle(String? path) =>
    path == null ? null : BoxDecoration(shape: BoxShape.circle, image: DecorationImage(image: FileImage(File(path)), fit: BoxFit.cover));
