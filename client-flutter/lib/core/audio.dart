// Проигрывание голосовых: играет одно за раз, скорость и прослушанные помнятся (voice.js).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'media_cache.dart';
import 'media_stream.dart';

/// Один на приложение.
var voicePlayer = VoicePlayer();

class VoicePlayer extends ChangeNotifier {
  VoicePlayer([this.file]) {
    try {
      final json = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      if (speeds.contains(json['speed'])) speed = (json['speed'] as num).toDouble();
      _heard.addAll((json['heard'] as List).cast<String>());
    } catch (_) {
      // настроек ещё нет
    }
  }

  static const speeds = [1.0, 1.5, 2.0];

  final File? file;
  double speed = 1;
  final _heard = <String>[];

  /// Что сейчас загружено в плеер.
  String? current;
  var playing = false;
  var position = Duration.zero;

  Player? _player;
  final _subscriptions = <StreamSubscription<Object?>>[];

  bool heard(String id) => _heard.contains(id);

  void _markHeard(String id) {
    if (id.isEmpty || _heard.contains(id)) return;
    _heard.add(id);
    if (_heard.length > 500) _heard.removeRange(0, _heard.length - 500);
    _save();
  }

  Player _ensure() {
    var player = _player;
    if (player != null) return player;
    player = _player = Player();
    _subscriptions.addAll([
      player.stream.position.listen((p) {
        position = p;
        notifyListeners();
      }),
      player.stream.playing.listen((value) {
        playing = value;
        notifyListeners();
      }),
      player.stream.completed.listen((done) {
        if (!done) return;
        current = null;
        playing = false;
        position = Duration.zero;
        notifyListeners();
      }),
    ]);
    return player;
  }

  /// Играть или поставить на паузу. [id] — номер сообщения, для отметки «прослушано».
  Future<void> toggle(String url, {String id = '', Duration? from}) async {
    final player = _ensure();
    _markHeard(id);
    if (current == url && from == null) {
      await player.playOrPause();
      return;
    }
    if (current != url) {
      current = url;
      position = from ?? Duration.zero;
      notifyListeners();
      final address = Uri.tryParse(url);
      final source = address != null && address.scheme.startsWith('http') ? await mediaStreams.playable(address, MediaKind.audio) : url;
      // Пока готовили, включили другое
      if (current != url) return;
      await player.open(Media(source, start: from), play: true);
    } else {
      await player.seek(from!);
      await player.play();
    }
    await player.setRate(speed);
  }

  void cycleSpeed() {
    speed = speeds[(speeds.indexOf(speed) + 1) % speeds.length];
    unawaited(_player?.setRate(speed));
    _save();
    notifyListeners();
  }

  Future<void> stop() async {
    current = null;
    playing = false;
    position = Duration.zero;
    notifyListeners();
    await _player?.stop();
  }

  void _save() {
    try {
      file?.writeAsStringSync(jsonEncode({'speed': speed, 'heard': _heard}), flush: true);
    } on FileSystemException {
      // не обязательно
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    unawaited(_player?.dispose());
    super.dispose();
  }
}
