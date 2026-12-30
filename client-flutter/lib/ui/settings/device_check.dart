// Окно «Проверка устройств» (Настройки → Звонки): картинка с камеры, шкала микрофона и проверочный звук в динамик.
// Микрофон идёт тем же путём, что и в звонке (WebRTC с теми же настройками), поэтому шкала показывает ровно то,
// что услышал бы собеседник.
import '../mobile/ios.dart';
import '../../platform/mobile.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' show AudioCaptureOptions, CameraCaptureOptions;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../calls/devices.dart';
import '../../calls/tones.dart' show toneWav;
import '../../core/calls.dart';
import '../design/controls.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import 'kit.dart';

/// Всё, что окно берёт у системы; в тестах подменяется.
abstract class DeviceProbe {
  Future<List<rtc.MediaDeviceInfo>> devices();

  /// Слушать микрофон: [onLevel] получает громкость от 0 до 1. Прежнее прослушивание прекращается.
  Future<void> listen(Map<String, String>? want, {required bool echo, required void Function(double level) onLevel});

  /// Картинка с камеры; null — камера не включилась.
  Future<Widget?> camera(Map<String, String>? want);

  Future<void> play(Map<String, String>? want);

  Future<void> close();
}

Future<void> deviceCheckDialog(BuildContext context, {DeviceProbe? probe}) =>
    showModal<void>(context, (_) => DeviceCheck(probe: probe ?? WebRtcProbe()));

class DeviceCheck extends StatefulWidget {
  const DeviceCheck({super.key, required this.probe});

  final DeviceProbe probe;

  @override
  State<DeviceCheck> createState() => _DeviceCheckState();
}

const _bars = 24;

class _DeviceCheckState extends State<DeviceCheck> {
  var _devices = <rtc.MediaDeviceInfo>[];
  var _loaded = false;
  final _level = ValueNotifier(0.0);
  Widget? _picture;
  var _cameraFailed = false;

  /// Был ли хоть какой-то звук с выбранного микрофона.
  var _heard = false;
  var _silent = false, _micFailed = false;
  Timer? _quiet;

  CallLocal? get _local => Calls.local;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    var devices = <rtc.MediaDeviceInfo>[];
    try {
      devices = await widget.probe.devices();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _loaded = true;
    });
    await _listen();
    await _show();
  }

  Future<void> _listen() async {
    _quiet?.cancel();
    setState(() => _heard = _silent = _micFailed = false);
    // Тишина при шумоподавлении — тоже ноль, поэтому о пустом микрофоне говорим не сразу
    _quiet = Timer(const Duration(seconds: 6), () {
      if (mounted && !_heard) setState(() => _silent = true);
    });
    try {
      await widget.probe.listen(_local?.devices['audioin'], echo: _local?.echo ?? false, onLevel: (level) {
        if (!mounted) return;
        _level.value = level;
        if (level > .02 && !_heard) {
          setState(() {
            _heard = true;
            _silent = false;
          });
        }
      });
    } catch (_) {
      if (mounted) setState(() => _micFailed = true);
    }
  }

  Future<void> _show() async {
    Widget? picture;
    try {
      if (_devices.any((d) => d.kind == 'videoinput')) picture = await widget.probe.camera(_local?.devices['videoin']);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _picture = picture;
      _cameraFailed = picture == null;
    });
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _level.dispose();
    unawaited(widget.probe.close());
    super.dispose();
  }

  Widget _select(String key, String kind, String title, VoidCallback after) {
    final list = _devices.where((d) => d.kind == kind && d.deviceId != 'default' && d.deviceId != 'communications').toList();
    final current = _local?.devices[key]?['id'] ?? '';
    return SettingsSelect<String>(
      key: ValueKey('check-$key'),
      width: 376,
      height: 36,
      value: list.any((d) => d.deviceId == current) ? current : '',
      options: [
        ('По умолчанию', ''),
        for (final (i, d) in list.indexed) (d.label.isEmpty ? '$title ${i + 1}' : d.label, d.deviceId),
      ],
      onChanged: (id) {
        setState(() => _local?.setDevice(key, id, list.where((d) => d.deviceId == id).firstOrNull?.label ?? ''));
        after();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    final noCamera = _loaded && !_devices.any((d) => d.kind == 'videoinput');
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 5),
          child: Text(text, style: uiText(12, 400, t.muted, line: 15), textScaler: TextScaler.noScaling),
        );
    final (note, noteColor) = _micFailed
        ? ('Не удалось включить микрофон. Проверьте доступ и выберите другой', t.danger)
        : _heard
            ? ('Микрофон слышит вас', t.accentInk)
            : _silent
                ? ('С микрофона не идёт звук. Если шкала не двигается, когда вы говорите, выберите другой микрофон или выключите эхоподавление', t.danger)
                : ('Скажите что-нибудь — шкала должна двигаться', t.muted);
    final meter = ValueListenableBuilder(
      valueListenable: _level,
      builder: (context, level, _) {
        // Шкала по громкости в децибелах: от −50 до 0
        final lit = level <= 0 ? 0 : ((20 * log(level) / ln10 + 50) / 50 * _bars).round().clamp(0, _bars);
        return Row(key: const ValueKey('mic-meter'), children: [
          for (var i = 0; i < _bars; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              child: Container(
                key: i < lit ? ValueKey('bar-on-$i') : null,
                height: 14,
                decoration: BoxDecoration(color: i < lit ? t.accent : (isMobile ? t.text.withValues(alpha: .08) : t.surf2), borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ],
        ]);
      },
    );
    final preview = Container(
      height: isMobile ? 240 : 168,
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: isMobile ? t.text.withValues(alpha: .06) : t.surf2, borderRadius: BorderRadius.circular(isMobile ? 26 : 14)),
      child: _picture ??
          Text(
            noCamera ? 'Камера не найдена' : (_cameraFailed ? 'Не удалось включить камеру' : 'Включаем камеру…'),
            style: uiText(13, 400, t.muted, line: 17),
            textScaler: TextScaler.noScaling,
          ),
    );
    // Телефон: лист iOS — крестик, камера, шкала микрофона и проверка звука; устройства выбирает сама система
    if (isMobile) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 52,
            child: NavigationToolbar(
              leading: Center(widthFactor: 1, child: NavButton(AppIcon.close, size: 20, onTap: () => Navigator.of(context).pop())),
              middle: Text('Проверка устройств', style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling),
            ),
          ),
          const SizedBox(height: 10),
          preview,
          const SizedBox(height: 22),
          meter,
          const SizedBox(height: 10),
          Text(note, textAlign: TextAlign.center, style: uiText(15, 400, noteColor, line: 20), textScaler: TextScaler.noScaling),
          const SizedBox(height: 22),
          SettingsButton('Проверить звук', kind: ButtonKind.solid, wide: true, onTap: () => unawaited(widget.probe.play(_local?.devices['audioout']))),
        ]),
      );
    }
    return Container(
      width: 420,
      constraints: BoxConstraints(maxHeight: window.height - 48),
      decoration: modalCard(t),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text('Проверка устройств', style: uiText(16, 700, t.text, line: 21), textScaler: TextScaler.noScaling)),
            Hover(
              onTap: () => Navigator.of(context).pop(),
              builder: (context, hovered) => Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.hover, borderRadius: BorderRadius.circular(12)),
                child: Ic(AppIcon.close, size: 14, color: hovered ? t.text : t.muted),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          preview,
          label('Камера'),
          _select('videoin', 'videoinput', 'Камера', () => unawaited(_show())),
          label('Микрофон'),
          _select('audioin', 'audioinput', 'Микрофон', () => unawaited(_listen())),
          const SizedBox(height: 9),
          meter,
          const SizedBox(height: 7),
          Text(note, style: uiText(12.5, 400, noteColor, line: 17), textScaler: TextScaler.noScaling),
          label('Динамик'),
          _select('audioout', 'audiooutput', 'Динамик', () {}),
          const SizedBox(height: 8),
          SettingsButton('Проверить звук', kind: ButtonKind.soft, wide: true, onTap: () => unawaited(widget.probe.play(_local?.devices['audioout']))),
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerRight, child: SettingsButton('Готово', kind: ButtonKind.solid, onTap: () => Navigator.of(context).pop())),
        ]),
      ),
    );
  }
}

/// Настоящие устройства.
class WebRtcProbe implements DeviceProbe {
  rtc.MediaStream? _mic, _cam;
  rtc.RTCPeerConnection? _from, _to;
  rtc.RTCVideoRenderer? _renderer;
  Timer? _timer;
  Player? _player;
  var _micSerial = 0, _camSerial = 0;
  var _closed = false;

  @override
  Future<List<rtc.MediaDeviceInfo>> devices() => rtc.navigator.mediaDevices.enumerateDevices();

  Future<rtc.MediaDeviceInfo?> _pick(String kind, Map<String, String>? want) async =>
      pickDevice(await devices(), kind, want, windows: Platform.isWindows);

  // Звук с микрофона библиотека берёт, только когда его кому-то отправляют: соединяем две стороны у себя же
  @override
  Future<void> listen(Map<String, String>? want, {required bool echo, required void Function(double level) onLevel}) async {
    final serial = ++_micSerial;
    await _stopMic();
    final device = await _pick('audioinput', want);
    if (serial != _micSerial || _closed) return;
    final options = AudioCaptureOptions(deviceId: device?.deviceId, echoCancellation: echo, noiseSuppression: true, autoGainControl: true);
    final stream = await rtc.navigator.mediaDevices.getUserMedia({'audio': options.toMediaConstraintsMap(), 'video': false});
    if (serial != _micSerial || _closed) return _drop(stream);
    _mic = stream;
    final from = _from = await rtc.createPeerConnection({'iceServers': <Object>[]});
    final to = _to = await rtc.createPeerConnection({'iceServers': <Object>[]});
    // Адреса приходят раньше, чем другая сторона готова их принять
    final early = <(rtc.RTCPeerConnection, rtc.RTCIceCandidate)>[];
    var ready = false;
    void pass(rtc.RTCPeerConnection side, rtc.RTCIceCandidate c) => ready ? unawaited(side.addCandidate(c).catchError((Object _) {})) : early.add((side, c));
    from.onIceCandidate = (c) => pass(to, c);
    to.onIceCandidate = (c) => pass(from, c);
    // Себя не слышим
    to.onTrack = (e) => e.track.enabled = false;
    for (final track in stream.getAudioTracks()) {
      await from.addTrack(track, stream);
    }
    final offer = await from.createOffer();
    await from.setLocalDescription(offer);
    await to.setRemoteDescription(offer);
    final answer = await to.createAnswer();
    await to.setLocalDescription(answer);
    await from.setRemoteDescription(answer);
    ready = true;
    for (final (side, c) in early) {
      unawaited(side.addCandidate(c).catchError((Object _) {}));
    }
    if (serial != _micSerial || _closed) return;
    var asking = false;
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) async {
      if (asking) return;
      asking = true;
      try {
        final reports = await from.getStats();
        final level = reports.where((r) => r.type == 'media-source' && r.values['audioLevel'] != null).firstOrNull?.values['audioLevel'];
        if (serial == _micSerial && !_closed) onLevel((level as num?)?.toDouble() ?? 0);
      } catch (_) {
        // соединение уже закрывается
      }
      asking = false;
    });
  }

  static Future<void> _drop(rtc.MediaStream stream) async {
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
  }

  Future<void> _stopMic() async {
    _timer?.cancel();
    _timer = null;
    final from = _from, to = _to, stream = _mic;
    _from = _to = null;
    _mic = null;
    await from?.close();
    await to?.close();
    if (stream != null) await _drop(stream);
  }

  @override
  Future<Widget?> camera(Map<String, String>? want) async {
    final serial = ++_camSerial;
    await _stopCamera();
    final device = await _pick('videoinput', want);
    if (serial != _camSerial || _closed) return null;
    final stream = await rtc.navigator.mediaDevices.getUserMedia({'audio': false, 'video': CameraCaptureOptions(deviceId: device?.deviceId).toMediaConstraintsMap()});
    if (serial != _camSerial || _closed) {
      await _drop(stream);
      return null;
    }
    _cam = stream;
    final renderer = _renderer = rtc.RTCVideoRenderer();
    await renderer.initialize();
    renderer.srcObject = stream;
    return SizedBox.expand(child: rtc.RTCVideoView(renderer, mirror: true, objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover));
  }

  Future<void> _stopCamera() async {
    final renderer = _renderer, stream = _cam;
    _renderer = null;
    _cam = null;
    if (renderer != null) {
      renderer.srcObject = null;
      await renderer.dispose();
    }
    if (stream != null) await _drop(stream);
  }

  @override
  Future<void> play(Map<String, String>? want) async {
    try {
      final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}em_speaker_check.wav');
      if (!file.existsSync()) file.writeAsBytesSync(toneWav(const [523, 659, 784], const [(0, .25), (.35, .25), (.7, .4)], .12));
      final player = _player ??= Player();
      final device = await _pick('audiooutput', want);
      var target = AudioDevice.auto();
      if (device != null) {
        // У проигрывателя свои имена устройств: ищем по названию
        final list = player.state.audioDevices.length > 1 ? player.state.audioDevices : await player.stream.audioDevices.first.timeout(const Duration(seconds: 2));
        target = list.where((d) => d.description == device.label).firstOrNull ?? target;
      }
      await player.setAudioDevice(target);
      await player.open(Media(file.path));
    } catch (_) {
      // нет звукового устройства — проверять нечего
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _stopMic();
    await _stopCamera();
    await _player?.dispose();
    _player = null;
  }
}
