// Проба звонков на локальном сервере (tool/test_server.mjs).
//
// 1. Без участия человека (PROBE_CALL=1): два участника соединяются и передают данные; wss с самоподписанным
//    сертификатом по отпечатку; режим «только через TURN». Микрофон, камера и экран не трогаются.
// 2. Вручную: звонок «Анна → Борис», Борис отвечает в веб-клиенте. Тут нужны разрешения macOS.
// 3. Общий звонок нескольких машин (PROBE_GROUP=1): все входят в одну комнату сервера звонков, минуя чат-сервер.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show DesktopCapturerSource, SourceType, desktopCapturer;
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';

// Ключи LiveKit в режиме --dev, только для локальной пробы
const _devKey = 'devkey', _devSecret = 'secret';
const _plain = 'ws://127.0.0.1:7880', _selfSigned = 'wss://127.0.0.1:7443';

String _token(String identity, [String room = 'probe']) {
  String part(Map<String, Object> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final body = '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({
        'iss': _devKey,
        'sub': identity,
        'nbf': now - 10,
        'exp': now + 600,
        'video': {'roomJoin': true, 'room': room},
      })}';
  final sig = Hmac(sha256, utf8.encode(_devSecret)).convert(utf8.encode(body));
  return '$body.${base64Url.encode(sig.bytes).replaceAll('=', '')}';
}

/// Отпечаток в том же виде, в каком его присылает сервер чата: AA:BB:…
String fingerprint(List<int> der) => sha256.convert(der).bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(':');

/// Как в нынешнем клиенте (main.js, pinCert): чужой сертификат принимается только по отпечатку и только для этого узла.
///
/// Подключать один раз при запуске (main), до первого соединения: dart:io создаёт HTTP-клиент для WebSocket
/// при первом обращении и дальше не пересоздаёт, поэтому поздняя замена HttpOverrides молча не действует.
/// Отпечатки добавляются потом в [pins].
class PinnedCerts extends HttpOverrides {
  final pins = <String, String>{}; // узел → отпечаток

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..badCertificateCallback = (cert, host, port) => pins[host] == fingerprint(cert.der);
}

final certPins = PinnedCerts();

class CallProbe extends StatefulWidget {
  const CallProbe({super.key});

  @override
  State<CallProbe> createState() => _CallProbeState();
}

class _CallProbeState extends State<CallProbe> {
  final _log = <String>[];
  Room? _room;
  EventsListener<RoomEvent>? _events;
  String? _callInfo;
  Timer? _clock;

  void _add(String line) {
    stdout.writeln('PROBE_CALL $line');
    if (mounted) setState(() => _log.add(line));
  }

  @override
  void initState() {
    super.initState();
    if (Platform.environment['PROBE_CALL'] == '1') Future<void>.delayed(const Duration(seconds: 1), _auto);
    if (Platform.environment['PROBE_GROUP'] == '1') {
      Future<void>.delayed(const Duration(seconds: 1), _joinGroup);
      // Часы на экране: по ним видно, что у собеседника идёт живая картинка, а не застывший кадр
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _events?.dispose();
    _room?.dispose();
    super.dispose();
  }

  // ── Общий звонок ──

  void _group(String line) {
    stdout.writeln('PROBE_GROUP $line');
    if (mounted) setState(() => _log.add(line));
  }

  /// Полученное от собеседника видео сохраняется двумя кадрами с промежутком: так видно, что картинка настоящая и идёт.
  Future<void> _saveFrames(VideoTrack track, String name) async {
    final dir = Platform.environment['PROBE_SHOTS_DIR'];
    if (dir == null) return;
    for (var i = 1; i <= 2; i++) {
      await Future<void>.delayed(const Duration(seconds: 6));
      try {
        final frame = await track.mediaStreamTrack.captureFrame().timeout(const Duration(seconds: 10));
        File('$dir${Platform.pathSeparator}${name}_$i.png').writeAsBytesSync(frame.asUint8List());
        _group('кадр $name $i сохранён');
      } catch (e) {
        _group('кадр $name $i не получен: $e');
      }
    }
  }

  Future<void> _joinGroup() async {
    final name = Platform.environment['PROBE_NAME'] ?? Platform.operatingSystem;
    try {
      final room = Room();
      _events = room.createListener()
        ..on<ParticipantConnectedEvent>((e) => _group('в звонке: ${e.participant.identity}'))
        ..on<TrackSubscribedEvent>((e) {
          _group('получаю от ${e.participant.identity}: ${e.publication.source.name}');
          final track = e.track;
          if (track is VideoTrack) _saveFrames(track, '${name}_from_${e.participant.identity}_${e.publication.source.name}');
        })
        ..on<RoomEvent>((e) {
          if (mounted) setState(() {});
        });
      await room.connect(_plain, _token(name, 'group')).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        _room = room;
        _callInfo = 'Общий звонок, вы — $name';
      });
      _group('вошёл в общий звонок как $name; уже в звонке: ${room.remoteParticipants.values.map((p) => p.identity).join(', ')}');
      if (Platform.environment['PROBE_SHARE'] == '1') await _shareFirstScreen(room.localParticipant!);
    } catch (e) {
      _group('не вошёл в общий звонок: $e');
    }
  }

  Future<void> _shareFirstScreen(LocalParticipant p) async {
    try {
      final screens = await desktopCapturer.getSources(types: [SourceType.Screen]);
      _group('источников экрана: ${screens.length}');
      final track = await LocalVideoTrack.createScreenShareTrack(ScreenShareCaptureOptions(sourceId: screens.first.id, maxFrameRate: 15));
      await p.publishVideoTrack(track);
      _group('показываю экран');
    } catch (e) {
      _group('показ экрана не начался: $e');
    }
  }

  // ── Без участия человека ──

  Future<bool> _connectPair(String title, String url, {RTCConfiguration rtc = const RTCConfiguration()}) async {
    final a = Room(), b = Room();
    final received = Completer<String>();
    final listener = b.createListener()..on<DataReceivedEvent>((e) => received.isCompleted ? null : received.complete(utf8.decode(e.data)));
    final watch = Stopwatch()..start();
    try {
      final options = ConnectOptions(rtcConfiguration: rtc);
      await a.connect(url, _token('a'), connectOptions: options).timeout(const Duration(seconds: 15));
      await b.connect(url, _token('b'), connectOptions: options).timeout(const Duration(seconds: 15));
      final connected = watch.elapsedMilliseconds;
      await a.localParticipant!.publishData(utf8.encode('привет'), reliable: true);
      final got = await received.future.timeout(const Duration(seconds: 10));
      _add('$title: соединились двое за $connected мс, данные дошли («$got»)');
      return true;
    } catch (e) {
      // У LiveKit причина лежит внутри его исключения и в toString не попадает
      Object? cause;
      try {
        cause = (e as dynamic).error;
      } on NoSuchMethodError {
        cause = null;
      }
      final text = e is LiveKitException ? e.message : '$e ${cause ?? ''}';
      _add('$title: не соединилось (${text.replaceAll('\n', ' ').replaceAll(RegExp(r'access_token=[^&\s]+'), 'access_token=…')})');
      return false;
    } finally {
      await listener.dispose();
      await a.disconnect();
      await b.disconnect();
      await a.dispose();
      await b.dispose();
    }
  }

  Future<void> _auto() async {
    await _connectPair('ws без шифрования', _plain);
    await _connectPair('wss, самоподписанный, без отпечатка (должно отказать)', _selfSigned);

    final pem = File('${Platform.environment['PROBE_TESTDATA']}/tls/cert.pem').readAsStringSync();
    final der = base64.decode(pem.split('\n').where((l) => !l.startsWith('-')).join());
    certPins.pins['127.0.0.1'] = fingerprint(List.filled(8, 1));
    await _connectPair('wss, чужой отпечаток (должно отказать)', _selfSigned);
    certPins.pins['127.0.0.1'] = fingerprint(der);
    await _connectPair('wss, верный отпечаток', _selfSigned);
    certPins.pins.clear();

    // Без TURN на тестовом сервере соединения быть не должно: значит, прямые пути действительно запрещены
    await _connectPair('только через TURN, а TURN нет (должно отказать)', _plain,
        rtc: const RTCConfiguration(iceTransportPolicy: RTCIceTransportPolicy.relay));
    _add('автопроверка закончена');
  }

  // ── Вручную: настоящий звонок через сервер чата ──

  Future<void> _call() async {
    final file = File('${Platform.environment['PROBE_TESTDATA'] ?? '.testdata'}/accounts.json');
    if (!file.existsSync()) return _add('нет ${file.path}: запустите tool/test_server.mjs и приложение из папки client-flutter');
    final acc = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final base = 'http://${acc['server']}/api';
    var headers = {'Content-Type': 'application/json'};
    Future<dynamic> api(String method, String path, [Object? body]) async {
      final req = http.Request(method, Uri.parse('$base$path'))..headers.addAll(headers);
      if (body != null) req.body = jsonEncode(body);
      final res = await http.Response.fromStream(await req.send());
      return jsonDecode(res.body);
    }

    try {
      final login = await api('POST', '/auth/login', {'username': 'anna', 'password': (acc['users'] as Map)['anna']});
      headers = {...headers, 'Authorization': 'Bearer ${login['token']}'};
      final boris = (await api('GET', '/users') as List).firstWhere((u) => u['username'] == 'boris');
      final chat = await api('POST', '/chats/direct', {'user_id': boris['id']});
      final call = await api('POST', '/calls/start', {'chat_id': chat['id'], 'video': true});
      if (call['url'] == null) return _add('сервер не начал звонок: ${call['error']} (Борис должен быть в веб-клиенте)');

      final room = Room();
      _events = room.createListener()
        ..on<RoomEvent>((e) {
          if (mounted) setState(() {});
        });
      await room.connect(call['url'] as String, call['token'] as String);
      setState(() {
        _room = room;
        _callInfo = 'Звонок Борису: ответьте в веб-клиенте';
      });
      _add('звонок начат');
    } catch (e) {
      _add('ошибка звонка: $e');
    }
  }

  Future<void> _toggle(String what, Future<void> Function(LocalParticipant p) action) async {
    final p = _room?.localParticipant;
    if (p == null) return;
    try {
      await action(p);
      _add('$what: готово');
    } catch (e) {
      _add('$what: $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _shareScreen(LocalParticipant p) async {
    if (p.isScreenShareEnabled()) {
      await p.setScreenShareEnabled(false);
      return;
    }
    final source = await showDialog<DesktopCapturerSource>(context: context, builder: (_) => ScreenSelectDialog());
    if (source == null) return;
    await p.publishVideoTrack(await LocalVideoTrack.createScreenShareTrack(ScreenShareCaptureOptions(sourceId: source.id, maxFrameRate: 15)));
  }

  Future<void> _hangUp() async {
    await _events?.dispose();
    await _room?.disconnect();
    await _room?.dispose();
    setState(() {
      _room = null;
      _events = null;
      _callInfo = null;
    });
  }

  List<Widget> _videos() {
    final room = _room;
    if (room == null) return const [];
    return [
      for (final p in <Participant>[room.localParticipant!, ...room.remoteParticipants.values])
        for (final pub in p.videoTrackPublications)
          if (pub.track case final VideoTrack track when !pub.muted)
            Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${p.identity}: ${pub.isScreenShare ? 'экран' : 'камера'}'),
              SizedBox(width: 400, height: 250, child: VideoTrackRenderer(track)),
            ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = _room?.localParticipant;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (p == null) FilledButton(onPressed: _call, child: const Text('Позвонить Борису')),
        if (p != null) ...[
          FilledButton.tonal(onPressed: () => _toggle('микрофон', (p) => p.setMicrophoneEnabled(!p.isMicrophoneEnabled())), child: Text(p.isMicrophoneEnabled() ? 'Выключить микрофон' : 'Микрофон')),
          FilledButton.tonal(onPressed: () => _toggle('камера', (p) => p.setCameraEnabled(!p.isCameraEnabled())), child: Text(p.isCameraEnabled() ? 'Выключить камеру' : 'Камера')),
          FilledButton.tonal(onPressed: () => _toggle('показ экрана', _shareScreen), child: Text(p.isScreenShareEnabled() ? 'Остановить показ' : 'Показать экран')),
          FilledButton(onPressed: _hangUp, child: const Text('Завершить')),
        ],
      ]),
      if (_callInfo != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_callInfo!)),
      if (_clock != null) Text(DateTime.now().toIso8601String().substring(11, 19), style: const TextStyle(fontSize: 32)),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: _videos()),
      const SizedBox(height: 12),
      for (final l in _log) Text(l),
    ]);
  }
}
