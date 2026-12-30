import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
// Только так можно подменить создание соединения («через TCP») без своей копии библиотеки
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/src/core/engine.dart' show Engine;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import '../core/flag.dart';
import 'bridge.dart';
import 'call_theme.dart';
import 'devices.dart';

// Разговор — перенос client/src/call.js: комната LiveKit, микрофон, камера, показ экрана, участники.
// Живёт в окне звонка и от виджетов не зависит: окно аудиозвонка скрыто и кадров не рисует.

/// «Через TCP»: только TURN по TLS (и TCP) без прямых путей. Если у сервера такого TURN нет — соединяемся как обычно.
Map<String, dynamic> tcpOnly(Map<String, dynamic> config) {
  final servers = config['iceServers'];
  if (servers is! List) return config;
  final kept = <Map<String, dynamic>>[];
  for (final s in servers) {
    if (s is! Map) continue;
    final raw = s['urls'] ?? s['url'];
    final urls = [for (final u in raw is List ? raw : [raw]) if (u is String && RegExp(r'^turns:|transport=tcp', caseSensitive: false).hasMatch(u)) u];
    final more = [
      for (final u in urls)
        if (RegExp(r'^turns:([^:/?]+):443(\?.*)?$', caseSensitive: false).firstMatch(u) case final m?) 'turns:${m[1]}:5349${m[2] ?? '?transport=tcp'}',
    ];
    if (urls.isNotEmpty) kept.add({...Map<String, dynamic>.from(s), 'urls': [...urls, ...more]});
  }
  return kept.isEmpty ? config : {...config, 'iceTransportPolicy': 'relay', 'iceServers': kept};
}

/// Показ экрана: 2,5 Мбит/с и 15 кадров.
const screenEncoding = VideoEncoding(maxBitrate: 2500000, maxFramerate: 15);

class ScreenSource {
  const ScreenSource(this.id, this.name, this.screen, this.thumb);
  final String id, name;
  final bool screen;
  final Uint8List? thumb;
}

class CallEngine extends ChangeNotifier {
  CallEngine(this.certs, {this.media = true});

  final PinnedCerts certs;
  /// false — проверка без человека: микрофон и камеру не трогаем (без запросов разрешений).
  final bool media;

  Map<String, dynamic>? init;
  Room? room;
  EventsListener<RoomEvent>? _events;
  var _generation = 0;
  Timer? _clock;

  var phase = 'connecting';
  var mic = true, cam = false, screen = false;
  var remoteCam = false, remoteMic = true, remoteScreen = false;
  var quality = '';
  var since = 0;
  var note = '';
  /// Кто сейчас говорит: identity.
  var speaking = <String>{};
  var pending = <Map<String, dynamic>>[];
  /// Звонок по ссылке: кто ждёт входа.
  var waiting = <Map<String, dynamic>>[];
  /// Окно выбора: что показать (null — закрыто).
  List<ScreenSource>? sources;
  /// Что транслируется сейчас (для рамки и плашки).
  ScreenSource? shared;
  /// Окно «Добавить в звонок» (null — закрыто).
  List<Map<String, dynamic>>? people;
  String? screenPick;

  bool get group => flag(init?['group']);
  bool get link => flag(init?['link']);
  bool get owner => flag(init?['owner']);
  String get peerName => (init?['peer'] as Map?)?['name'] as String? ?? '';
  int get peerId => ((init?['peer'] as Map?)?['id'] as num?)?.toInt() ?? 0;

  List<Participant> get participants => room == null ? const [] : [?room!.localParticipant, ...room!.remoteParticipants.values];

  /// Подпись под именем.
  String get status {
    if (phase == 'live' && since > 0) {
      final s = (DateTime.now().millisecondsSinceEpoch - since) ~/ 1000, m = s ~/ 60, h = m ~/ 60;
      return '${h > 0 ? '$h:${'${m % 60}'.padLeft(2, '0')}' : '$m'}:${'${s % 60}'.padLeft(2, '0')}';
    }
    return switch (phase) {
      'waiting' => flag(init?['outgoing']) ? 'Вызов…' : 'Подключение…',
      'reconnecting' => 'Восстановление связи…',
      _ => 'Соединение…',
    };
  }

  Map<String, dynamic> get _state => {
        'phase': phase,
        'mic': mic,
        'cam': cam,
        'screen': screen,
        'since': since,
      };

  void _send([Map<String, dynamic> extra = const {}]) {
    unawaited(toMain.invokeMethod('state', {..._state, ...extra}).catchError((Object _) => null));
  }

  /// Строка в общий журнал; раздел «Звонок» и отметку ошибки ставит главное окно (calls/host.dart).
  void _log(String text, {bool error = false}) => unawaited(toMain.invokeMethod('log', {'text': text, 'error': error}).catchError((Object _) => null));

  void _update() {
    notifyListeners();
    _send();
  }

  void _window(String method, [Map<String, dynamic>? arguments]) {
    unawaited(nativeWindow.invokeMethod(method, arguments).catchError((Object e) => null));
  }

  void showWindow({bool activate = true}) => _window('show', {'activate': activate});

  void _setNote(String text) {
    note = text;
    notifyListeners();
  }

  void _fail(String message, [String kind = 'error']) {
    _setNote(message);
    _log(kind == 'dropped' ? 'Обрыв: $message' : 'Сбой: $message', error: kind != 'warn');
    _send({'phase': kind, 'error': message});
  }

  void _setPhase(String next, [Map<String, dynamic> extra = const {}]) {
    if (next != phase) _log('Этап: $next');
    phase = next;
    if (next == 'live' && since == 0) {
      since = DateTime.now().millisecondsSinceEpoch;
      _clock?.cancel();
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
    }
    notifyListeners();
    _send({'phase': next, ...extra});
  }

  // ── Разрешения ──

  Future<bool> _access(String kind) async {
    // Показ экрана без человека нельзя проверить только на Mac: там на него отдельное разрешение
    if (!media && (kind != 'screen' || Platform.isMacOS)) return false;
    try {
      return await nativeWindow.invokeMethod<bool>('mediaAccess', {'kind': kind}) ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// Выбранное в настройках устройство (или основное, где это нужно: devices.dart).
  Future<String?> _device(String key, String kind) async {
    final want = (init?['devices'] as Map?)?[key] as Map?;
    if (want == null && !Platform.isWindows) return null;
    try {
      final list = await rtc.navigator.mediaDevices.enumerateDevices();
      final found = await pickDevice(list, kind, want, windows: Platform.isWindows);
      if (key == 'audioin') _log('Микрофон: ${found?.label ?? 'не определён'} из ${list.where((d) => d.kind == kind).length}');
      return found?.deviceId;
    } catch (e) {
      _log('Устройство $kind не выбрано: $e', error: true);
      return null;
    }
  }

  // Дважды за начало разговора пишем в журнал, идёт ли звук с микрофона и уходит ли он: по этому видно,
  // где он пропадает, когда собеседник «никого не слышит»
  void _watchMic(Room room, int generation) {
    for (final seconds in const [6, 20]) {
      unawaited(Future<void>.delayed(Duration(seconds: seconds), () async {
        if (generation != _generation) return;
        final track = room.localParticipant?.getTrackPublicationBySource(TrackSource.microphone)?.track;
        if (track == null) return _log('Микрофон, $seconds с: дорожки нет');
        try {
          final reports = await track.sender?.getStats() ?? const [];
          Object value(String type, String key) => reports.where((r) => r.type == type && r.values[key] != null).firstOrNull?.values[key] ?? '—';
          _log('Микрофон, $seconds с: ${track.muted ? 'выключен' : 'включён'}, уровень ${value('media-source', 'audioLevel')}, '
              'энергия ${value('media-source', 'totalAudioEnergy')}, отправлено ${value('outbound-rtp', 'bytesSent')} байт');
        } catch (e) {
          _log('Микрофон, $seconds с: статистика недоступна: $e');
        }
      }));
    }
  }

  // Показ экрана иногда уходит мутным: пишем в журнал, какой кадр и с какой скоростью идёт и что его держит
  void _watchScreen(LocalVideoTrack track, int generation) {
    var bytes = 0, at = DateTime.now();
    for (final seconds in const [3, 8, 20, 60]) {
      unawaited(Future<void>.delayed(Duration(seconds: seconds), () async {
        if (generation != _generation || !screen) return;
        try {
          final reports = await track.sender?.getStats() ?? const [];
          Map? sent, path;
          for (final r in reports) {
            if (r.type == 'outbound-rtp' && r.values['bytesSent'] != null) sent = r.values;
            if (r.type == 'candidate-pair' && r.values['availableOutgoingBitrate'] != null) path = r.values;
          }
          if (sent == null) return _log('Показ экрана, $seconds с: отправка не идёт');
          final now = DateTime.now(), total = (sent['bytesSent'] as num).toInt();
          final rate = (total - bytes) * 8 ~/ max(1, now.difference(at).inMilliseconds);
          bytes = total;
          at = now;
          final room = (path?['availableOutgoingBitrate'] as num?)?.toInt();
          _log('Показ экрана, $seconds с: ${sent['frameWidth'] ?? '?'}×${sent['frameHeight'] ?? '?'}, ${sent['framesPerSecond'] ?? 0} кадр/с, '
              '$rate кбит/с${room == null ? '' : ' из ${room ~/ 1000} доступных'}, ограничивает: ${sent['qualityLimitationReason'] ?? '?'}');
        } catch (e) {
          _log('Показ экрана, $seconds с: статистика недоступна: $e');
        }
      }));
    }
  }

  final _photos = <int, String>{};
  final _asked = <int>{};

  /// Файл с фото человека; null — фото нет или его ещё не принесли. Первый вопрос о человеке уходит главному окну.
  String? photoOf(int userId) {
    if (userId <= 0) return null;
    if (_asked.add(userId)) scheduleMicrotask(() => toMain.invokeMethod('avatar', {'id': userId}).catchError((Object _) => null));
    return _photos[userId];
  }

  /// Переключатель «Эхоподавление» из настроек.
  bool get _echo => init?['echo'] == true;

  // ── Начало ──

  Future<void> open(Map<String, dynamic> next) async {
    await _close();
    final generation = ++_generation;
    init = next;
    _photos.clear();
    _asked.clear();
    phase = 'connecting';
    mic = true;
    cam = screen = remoteCam = remoteScreen = false;
    remoteMic = true;
    quality = '';
    since = 0;
    note = '';
    speaking = {};
    pending = [];
    waiting = [for (final g in (next['waiting'] as List?) ?? const []) Map<String, dynamic>.from(g as Map)];
    sources = null;
    people = null;
    screenPick = null;
    _update();

    final video = flag(next['video']);
    _window('setup', {
      'kind': callWindowKind,
      'title': peerName.isEmpty ? 'Звонок' : peerName,
      'dark': (next['theme'] as Map?)?['dark'] == true,
    });
    if (video || group) showWindow();

    final url = '${next['url']}';
    certs.pin(url, '${next['certFp'] ?? ''}');
    // Ступень качества видео: ширина, высота, кадры, битрейт
    final quality_ = switch (next['quality']) {
      'eco' => (640, 360, 15, 400000),
      'normal' => (960, 540, 24, 1200000),
      'max' => (1920, 1080, 30, 5000000),
      _ => (1280, 720, 30, 3000000),
    };
    final options = RoomOptions(
      // В звонке двоих без слоёв качества: собеседник всегда получает полную картинку; слои нужны только в группе
      adaptiveStream: group,
      dynacast: true,
      defaultAudioCaptureOptions: AudioCaptureOptions(echoCancellation: _echo, noiseSuppression: true, autoGainControl: true),
      defaultCameraCaptureOptions: CameraCaptureOptions(
        params: VideoParameters(dimensions: VideoDimensions(quality_.$1, quality_.$2), encoding: VideoEncoding(maxBitrate: quality_.$4, maxFramerate: quality_.$3)),
      ),
      defaultAudioPublishOptions: const AudioPublishOptions(encoding: AudioEncoding(maxBitrate: 40000)),
      defaultVideoPublishOptions: VideoPublishOptions(
        simulcast: group,
        videoEncoding: group && next['quality'] == 'high' ? null : VideoEncoding(maxBitrate: quality_.$4, maxFramerate: quality_.$3),
        // Как в клиенте (значение его библиотеки по умолчанию): без этого библиотека под Flutter не задаёт потоку
        // экрана ничего, и картинка начинается мелкой и мутной
        screenShareEncoding: screenEncoding,
      ),
    );
    final tcp = flag(next['tcp']);
    final room = Room(
      roomOptions: options,
      engine: Engine(
        connectOptions: const ConnectOptions(),
        roomOptions: options,
        peerConnectionCreate: (configuration, [constraints = const {}]) => rtc.createPeerConnection(tcp ? tcpOnly(configuration) : configuration, constraints),
      ),
    );
    this.room = room;
    try {
      // Нет микрофона или доступа к нему — не повод бросать звонок: человек подключается слушателем
      final micOk = await _access('microphone');
      if (generation != _generation) return;
      _listen(room, generation);
      await room.connect(url, '${next['token']}').timeout(const Duration(seconds: 30));
      if (generation != _generation) return;
      mic = false;
      if (micOk) {
        try {
          final id = await _device('audioin', 'audioinput');
          if (_echo) _log('Эхоподавление включено в настройках');
          await room.localParticipant!.setMicrophoneEnabled(true,
              audioCaptureOptions: id == null ? null : AudioCaptureOptions(deviceId: id, echoCancellation: _echo, noiseSuppression: true, autoGainControl: true));
          mic = true;
          _watchMic(room, generation);
        } catch (e) {
          _log('Микрофон не включился: $e', error: true);
          note = 'Микрофон не найден: вы только слушаете';
        }
      } else {
        note = 'Нет доступа к микрофону: вы только слушаете. Разрешите его в настройках системы, чтобы говорить';
      }
      if (generation != _generation) return;
      final output = await _device('audioout', 'audiooutput');
      if (output != null) {
        try {
          await rtc.Helper.selectAudioOutput(output);
        } catch (e) {
          _log('Динамик не выбран: $e', error: true);
        }
      }
      if (generation != _generation) return;
      if (group || room.remoteParticipants.isNotEmpty) {
        _setPhase('live');
        _remote();
      } else {
        _setPhase('waiting');
      }
      // Камеры нет — видеозвонок идёт с выключенной: аватарка вместо картинки, показ экрана доступен
      if (video) {
        if (await _hasCamera()) {
          await setCamera(true);
        } else {
          _log('Камеры нет: звонок с выключенной камерой');
        }
      }
    } catch (e) {
      if (generation != _generation) return;
      _log('Не соединились: $e', error: true);
      _fail('Не удалось подключиться к серверу звонков');
    }
  }

  void _listen(Room room, int generation) {
    final events = _events = room.createListener();
    bool alive() => generation == _generation;
    events
      ..on<ParticipantConnectedEvent>((_) {
        if (!alive()) return;
        _setPhase('live');
        _remote();
      })
      ..on<ParticipantDisconnectedEvent>((_) {
        if (!alive()) return;
        if (group) {
          notifyListeners();
          return;
        }
        _setPhase('live', {'phase': 'peer_left'});
      })
      ..on<RoomReconnectingEvent>((_) => alive() ? _setPhase('reconnecting') : null)
      ..on<RoomReconnectedEvent>((_) => alive() ? _setPhase(room.remoteParticipants.isNotEmpty || group ? 'live' : 'waiting') : null)
      ..on<RoomDisconnectedEvent>((_) => alive() ? _fail('Соединение разорвано', 'dropped') : null)
      ..on<ActiveSpeakersChangedEvent>((e) {
        if (!alive()) return;
        speaking = {for (final p in e.speakers) p.identity};
        notifyListeners();
      })
      ..on<ParticipantConnectionQualityUpdatedEvent>((e) {
        if (!alive() || e.participant == room.localParticipant) return;
        quality = e.connectionQuality == ConnectionQuality.unknown ? '' : e.connectionQuality.name;
        notifyListeners();
      })
      ..on<LocalTrackUnpublishedEvent>((e) {
        if (!alive() || e.publication.source != TrackSource.screenShareVideo) return;
        screen = false;
        _update();
      })
      ..on<TrackSubscribedEvent>((_) => alive() ? _remote() : null)
      ..on<TrackUnsubscribedEvent>((_) => alive() ? _remote() : null)
      ..on<TrackUnpublishedEvent>((_) => alive() ? _remote() : null)
      ..on<TrackMutedEvent>((_) => alive() ? _remote() : null)
      ..on<TrackUnmutedEvent>((_) => alive() ? _remote() : null);
  }

  static VideoTrack? videoOf(Participant p, TrackSource source) {
    final pub = p.getTrackPublicationBySource(source);
    if (pub == null || pub.muted) return null;
    return pub.track as VideoTrack?;
  }

  void _remote() {
    final room = this.room;
    if (room == null) return;
    var videoSeen = false;
    if (!group && room.remoteParticipants.isNotEmpty) {
      final p = room.remoteParticipants.values.first;
      final microphone = p.getTrackPublicationBySource(TrackSource.microphone);
      remoteMic = microphone != null && !microphone.muted;
      remoteScreen = videoOf(p, TrackSource.screenShareVideo) != null;
      remoteCam = remoteScreen || videoOf(p, TrackSource.camera) != null;
      videoSeen = remoteCam;
    } else {
      videoSeen = room.remoteParticipants.values.any((p) => videoOf(p, TrackSource.screenShareVideo) != null || videoOf(p, TrackSource.camera) != null);
    }
    if (videoSeen) showWindow(activate: false);
    notifyListeners();
  }

  // ── Кнопки ──

  Future<void> setMicrophone(bool on) async {
    final local = room?.localParticipant;
    if (local == null) return;
    try {
      if (on && !await _access('microphone')) throw const FileSystemException('нет доступа');
      final id = on ? await _device('audioin', 'audioinput') : null;
      await local.setMicrophoneEnabled(on,
          audioCaptureOptions: id == null ? null : AudioCaptureOptions(deviceId: id, echoCancellation: _echo, noiseSuppression: true, autoGainControl: true));
      mic = on;
    } catch (e) {
      _log('Микрофон не переключён: $e', error: true);
      _fail(on ? 'Нет доступа к микрофону. Разрешите его в настройках системы' : 'Не удалось выключить микрофон', 'warn');
    }
    _update();
  }

  Future<bool> _hasCamera() async {
    try {
      return (await rtc.navigator.mediaDevices.enumerateDevices()).any((d) => d.kind == 'videoinput');
    } catch (_) {
      return true; // спросить не вышло — пробуем включить
    }
  }

  LocalVideoTrack? get _ownCamera {
    final local = room?.localParticipant;
    final track = local == null ? null : videoOf(local, TrackSource.camera);
    return track is LocalVideoTrack ? track : null;
  }

  /// Телефон: включена задняя камера — своё изображение с неё не зеркалится.
  bool get rearCamera {
    final options = _ownCamera?.currentOptions;
    return options is CameraCaptureOptions && options.cameraPosition == CameraPosition.back;
  }

  /// Телефон: переключить переднюю камеру на заднюю и обратно.
  Future<void> flipCamera() async {
    final track = _ownCamera;
    if (track == null || !cam) return;
    try {
      await track.setCameraPosition(rearCamera ? CameraPosition.front : CameraPosition.back);
    } catch (e) {
      _log('Камера не переключена на другую: $e', error: true);
      _fail('Не удалось переключить камеру', 'warn');
    }
    _update();
  }

  Future<void> setCamera(bool on) async {
    final local = room?.localParticipant;
    if (local == null) return;
    if (on && !await _hasCamera()) {
      cam = false;
      _setNote('Камера не найдена');
      _update();
      return;
    }
    try {
      if (on && !await _access('camera')) throw const FileSystemException('нет доступа');
      final id = on ? await _device('videoin', 'videoinput') : null;
      final base = room!.roomOptions.defaultCameraCaptureOptions;
      await local.setCameraEnabled(on, cameraCaptureOptions: id == null ? null : CameraCaptureOptions(deviceId: id, params: base.params));
      cam = on;
      if (on) showWindow();
    } catch (e) {
      cam = false;
      _log('Камера не переключена: $e', error: true);
      _fail(on ? 'Нет доступа к камере. Разрешите её в настройках системы или проверьте, что она подключена' : 'Не удалось выключить камеру', 'warn');
    }
    _update();
  }

  /// Кнопка показа экрана: включить — сначала выбрать что, выключить — сразу.
  Future<void> toggleScreen() async {
    if (screen) return setScreen(null);
    if (room == null) return;
    if (!await _access('screen')) {
      _setNote('Нет разрешения на запись экрана. Включите его в настройках системы: Конфиденциальность → Запись экрана');
      return;
    }
    try {
      // В сеансе Wayland библиотека захвата падает на перечислении окон — там предлагаются только экраны
      final wayland = Platform.isLinux && Platform.environment['XDG_SESSION_TYPE'] == 'wayland';
      // Windows и Linux присылают картинки событиями, запрос только заставляет их снять. На macOS события
      // несут пустой снимок библиотеки и затёрли бы наш
      if (!Platform.isMacOS) _thumbs ??= rtc.desktopCapturer.onThumbnailChanged.stream.listen((s) => setThumb(s.id, s.thumbnail));
      final list = await rtc.desktopCapturer.getSources(types: [rtc.SourceType.Screen, if (!wayland) rtc.SourceType.Window], thumbnailSize: rtc.ThumbnailSize(300, 190));
      sources = [for (final s in list) ScreenSource(s.id, s.name, s.type == rtc.SourceType.Screen, s.thumbnail)];
      notifyListeners();
      // Библиотека отдаёт список без картинок — на всех трёх системах
      unawaited(loadThumbs(sources!, _thumbnail));
    } catch (e) {
      _log('Список экранов не получен: $e', error: true);
      _setNote('Не удалось показать экран');
    }
  }

  static Future<Uint8List?> _thumbnail(ScreenSource source) async {
    // На macOS 14 и новее снимаем сами (MainFlutterWindow.swift): библиотечный снимок там пустой
    if (Platform.isMacOS) {
      final own = await nativeWindow.invokeMethod<Uint8List>('sourceThumbnail', {'id': source.id, 'screen': source.screen});
      if (own != null) return own;
    }
    final data = await rtc.WebRTC.invokeMethod<Object, void>('getDesktopSourceThumbnail', {
      'sourceId': source.id,
      'thumbnailSize': {'width': 300, 'height': 190},
    });
    return data is Uint8List ? data : null;
  }

  StreamSubscription<rtc.DesktopCapturerSource>? _thumbs;

  /// Картинка окна в открытом списке; пустую не ставим.
  @visibleForTesting
  void setThumb(String id, Uint8List? data) {
    final list = sources;
    final i = list?.indexWhere((s) => s.id == id) ?? -1;
    if (i < 0 || data == null || data.isEmpty) return;
    list![i] = ScreenSource(list[i].id, list[i].name, list[i].screen, data);
    notifyListeners();
  }

  /// Картинки окон по одной: список уже на экране, они появляются по мере готовности.
  @visibleForTesting
  Future<void> loadThumbs(List<ScreenSource> list, Future<Uint8List?> Function(ScreenSource source) capture) async {
    for (var i = 0; i < list.length; i++) {
      if (!identical(sources, list)) return; // уже выбрали или закрыли
      try {
        final data = await capture(list[i]);
        if (identical(sources, list)) setThumb(list[i].id, data);
      } catch (e) {
        _log('Картинка окна не получена: $e', error: true);
      }
    }
  }

  void cancelPicker() {
    sources = null;
    notifyListeners();
  }

  /// [sourceId] == null — прекратить показ.
  Future<void> setScreen(String? sourceId) async {
    final source = sources?.where((s) => s.id == sourceId).firstOrNull;
    sources = null;
    final local = room?.localParticipant;
    if (local == null) return;
    try {
      if (sourceId == null) {
        await local.setScreenShareEnabled(false);
        screen = false;
      } else {
        final track = await LocalVideoTrack.createScreenShareTrack(ScreenShareCaptureOptions(sourceId: sourceId, maxFrameRate: 15));
        await local.publishVideoTrack(track);
        shared = source;
        screen = true;
        _log('Показ экрана: ${source?.screen ?? true ? 'весь экран' : 'окно'}');
        _watchScreen(track, _generation);
      }
      note = '';
    } catch (e) {
      screen = false;
      _log('Показ экрана не включён: $e', error: true);
      note = 'Не удалось показать экран';
    }
    _update();
  }

  void pickScreen(String id) {
    screenPick = id;
    notifyListeners();
  }

  void askEnd() => _send({'phase': 'end_request'});
  void askPeople() => _send({'phase': 'add_request'});

  void addPerson(Map<String, dynamic> person) {
    people = null;
    notifyListeners();
    _send({'phase': 'add_pick', 'id': person['id'], 'name': person['name']});
  }

  void closePeople() {
    people = null;
    notifyListeners();
  }

  void linkAction(String path, Map<String, dynamic> body) => _send({'phase': 'link_act', 'path': path, 'body': body});

  // ── Команды главного окна ──

  Future<void> command(Map<String, dynamic> c) async {
    switch (c['cmd']) {
      case 'avatar':
        _photos[(c['id'] as num?)?.toInt() ?? 0] = '${c['path']}';
        notifyListeners();
      case 'mic':
        await setMicrophone(c['on'] is bool ? c['on'] as bool : !mic);
      case 'cam':
        await setCamera(c['on'] is bool ? c['on'] as bool : !cam);
      case 'show':
        showWindow();
      case 'note':
        _setNote('${c['text'] ?? ''}');
      case 'linkadm':
        waiting = [for (final g in (c['waiting'] as List?) ?? const []) Map<String, dynamic>.from(g as Map)];
        notifyListeners();
      case 'ungroup':
        init = {...?init, 'group': false, 'peer': {'id': c['id'] ?? 0, 'name': c['name'] ?? ''}};
        pending = [];
        _window('title', {'text': peerName.isEmpty ? 'Звонок' : peerName});
        _remote();
      case 'group':
        init = {...?init, 'group': true, 'peer': {'id': 0, 'name': c['name'] ?? 'Групповой звонок'}};
        _window('title', {'text': peerName});
        showWindow(activate: false);
        _setPhase('live');
      case 'pending':
        pending = [for (final p in (c['list'] as List?) ?? const []) Map<String, dynamic>.from(p as Map)];
        notifyListeners();
      case 'pick':
        people = [for (final p in (c['list'] as List?) ?? const []) Map<String, dynamic>.from(p as Map)];
        notifyListeners();
    }
  }

  /// Крестик окна: разговор не обрывается — камера и показ выключаются, окно прячется.
  Future<void> windowClosed() async {
    if (init == null) return;
    _window('hide');
    if (cam) await setCamera(false);
  }

  Future<void> _close() async {
    _generation++;
    _clock?.cancel();
    _clock = null;
    unawaited(_thumbs?.cancel());
    _thumbs = null;
    final events = _events, old = room;
    _events = null;
    room = null;
    if (events != null) await events.dispose();
    if (old != null) {
      try {
        await old.disconnect();
        await old.dispose();
      } catch (e) {
        _log('Отключение прошло с ошибкой: $e', error: true);
      }
    }
  }

  /// Звонок кончился: отключаемся и прячем окно.
  Future<void> close() async {
    _window('hide');
    init = null;
    phase = 'connecting';
    since = 0;
    note = '';
    sources = null;
    people = null;
    waiting = [];
    pending = [];
    cam = screen = false;
    notifyListeners();
    await _close();
    notifyListeners();
  }
}
