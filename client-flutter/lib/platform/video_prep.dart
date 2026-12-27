// Подготовка видео перед загрузкой (video-prep.js): HEVC из .mov/.mp4/.m4v переделывается в MP4 (H.264 + AAC),
// длинная сторона до 1920, чтобы ролик с телефона открывался у всех. При любой неудаче уходит оригинал.
// macOS — AVFoundation, Windows — Media Foundation (runner), Linux — ffmpeg из системы.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../smoke.dart' show smokeEnabled;
import 'app_shell.dart';

const videoPrepLimit = 500 * 1024 * 1024;

/// Проверочной сборке можно переделывать любой кодек: HEVC читает не всякий компьютер.
final _anyCodec = smokeEnabled && Platform.environment['CHAT_SMOKE_VIDEO_ANY'] == '1';

var _next = 0;
final _progress = <int, void Function(int percent)>{};

/// Ход перекодирования от runner (канал app/shell, videoProgress).
void videoProgress(Map<dynamic, dynamic> args) => _progress[args['id']]?.call((args['percent'] as num?)?.toInt() ?? 0);

/// Переделывает [input] в [output]; false — не HEVC, нечем, отменено или не вышло.
Future<bool> transcodeVideo(String input, String output, {required void Function(int percent) progress, required Future<void> cancelled}) async {
  if (Platform.isLinux) return transcodeWithFfmpeg(input, output, progress: progress, cancelled: cancelled);
  final id = ++_next;
  _progress[id] = progress;
  var done = false;
  unawaited(cancelled.then((_) {
    if (!done) unawaited(shellCall('videoCancel', {'id': id}));
  }));
  try {
    return await shellCall<bool>('videoPrep', {'id': id, 'input': input, 'output': output, if (_anyCodec) 'any': true}) ?? false;
  } finally {
    done = true;
    _progress.remove(id);
  }
}

/// То же средствами ffmpeg: в Linux своего перекодировщика в системе нет.
Future<bool> transcodeWithFfmpeg(String input, String output,
    {required void Function(int percent) progress, required Future<void> cancelled, String ffmpeg = 'ffmpeg', String ffprobe = 'ffprobe'}) async {
  try {
    final probe = await Process.run(
        ffprobe, ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=codec_name:format=duration', '-of', 'json', input]);
    if (probe.exitCode != 0) return false;
    final info = jsonDecode(probe.stdout as String) as Map<String, dynamic>;
    final stream = (info['streams'] as List?)?.firstOrNull as Map?;
    if (stream == null || (stream['codec_name'] != 'hevc' && !_anyCodec)) return false;
    final seconds = double.tryParse('${(info['format'] as Map?)?['duration']}') ?? 0;

    final process = await Process.start(ffmpeg, [
      '-y', '-v', 'error', '-nostdin', '-i', input,
      '-map', '0:v:0', '-map', '0:a?',
      '-vf', r"scale=w='if(gt(iw,ih),min(1920,iw),-2)':h='if(gt(iw,ih),-2,min(1920,ih))'",
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '20', '-pix_fmt', 'yuv420p',
      '-c:a', 'aac', '-b:a', '160k', '-movflags', '+faststart', '-progress', 'pipe:1', output,
    ]);
    var done = false;
    unawaited(cancelled.then((_) {
      if (!done) process.kill(ProcessSignal.sigkill);
    }));
    unawaited(process.stderr.drain<void>());
    await for (final line in process.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
      if (seconds <= 0 || !line.startsWith('out_time_us=')) continue;
      final at = int.tryParse(line.substring(12));
      if (at != null) progress((at / (seconds * 10000)).round().clamp(0, 100));
    }
    final code = await process.exitCode;
    done = true;
    return code == 0;
  } on ProcessException {
    return false; // ffmpeg не установлен
  } on FormatException {
    return false;
  }
}

/// Подготовленный файл и временная папка, которую после загрузки надо убрать; null — отправлять оригинал.
Future<({String path, Directory folder})?> prepareVideo(String path,
    {required void Function(int percent) progress, required Future<void> cancelled}) async {
  final lower = path.toLowerCase();
  if (!lower.endsWith('.mov') && !lower.endsWith('.mp4') && !lower.endsWith('.m4v')) return null;
  Directory? folder;
  try {
    if (await File(path).length() > videoPrepLimit) return null;
    folder = await Directory.systemTemp.createTemp('electron-video');
    final output = '${folder.path}${Platform.pathSeparator}video.mp4';
    if (await transcodeVideo(path, output, progress: progress, cancelled: cancelled) &&
        await File(output).exists() &&
        await File(output).length() > 0) {
      return (path: output, folder: folder);
    }
  } on FileSystemException {
    // не прочитать или не записать — уйдёт оригинал
  }
  await folder?.delete(recursive: true).catchError((Object _) => folder!);
  return null;
}
