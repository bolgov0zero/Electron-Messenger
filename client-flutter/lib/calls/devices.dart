// Выбор устройства звонка: общий для окна разговора и окна проверки.
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

const _native = MethodChannel('app/callwin');

/// Устройство вида [kind] ('audioinput', 'audiooutput', 'videoinput') по выбору из настроек [want] = {id, label}:
/// по идентификатору, а если у этого окна он другой — по названию. null — брать то, что возьмёт библиотека.
///
/// Микрофон и динамик «по умолчанию» на Windows называем сами: без явного выбора библиотека пишет с первого
/// микрофона в списке, а это часто пустой вход. Так же поступаем, если выбранное устройство отключили.
Future<rtc.MediaDeviceInfo?> pickDevice(List<rtc.MediaDeviceInfo> all, String kind, Map? want, {required bool windows}) async {
  final list = all.where((d) => d.kind == kind).toList();
  rtc.MediaDeviceInfo? match(Map? device) => device == null
      ? null
      : list.where((d) => d.deviceId == device['id']).firstOrNull ?? list.where((d) => d.label == device['label']).firstOrNull;
  final chosen = match(want);
  if (chosen != null || !windows || kind == 'videoinput') return chosen;
  try {
    return match(await _native.invokeMapMethod<String, String>('defaultDevice', {'kind': kind}));
  } catch (_) {
    return null;
  }
}
