// Переделка видео через ffmpeg (ветка Linux). Нужны ffmpeg с libx265; без них пропускается.
import 'dart:async';
import 'dart:io';

import 'package:electron_messenger/platform/video_prep.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  var ready = false;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('video');
    Future<bool> make(String name, String codec) async {
      try {
        final r = await Process.run('ffmpeg', [
          '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=1280x2160:rate=25:duration=1', '-c:v', codec, '-pix_fmt', 'yuv420p', '${dir.path}/$name',
        ]);
        return r.exitCode == 0;
      } on ProcessException {
        return false;
      }
    }

    ready = await make('hevc.mov', 'libx265') && await make('avc.mp4', 'libx264');
  });
  tearDownAll(() => dir.delete(recursive: true));

  test('HEVC становится H.264 с длинной стороной 1920, остальное не трогается', () async {
    if (!ready) return markTestSkipped('нет ffmpeg с libx265');
    final never = Completer<void>().future;
    final percents = <int>[];
    final output = '${dir.path}/out.mp4';
    expect(await transcodeWithFfmpeg('${dir.path}/hevc.mov', output, progress: percents.add, cancelled: never), isTrue);
    final probe = await Process.run('ffprobe', ['-v', 'error', '-show_entries', 'stream=codec_name,width,height', '-of', 'csv=p=0', output]);
    expect((probe.stdout as String).trim(), 'h264,1138,1920');
    expect(percents.every((p) => p >= 0 && p <= 100), isTrue);
    expect(await transcodeWithFfmpeg('${dir.path}/avc.mp4', '${dir.path}/no.mp4', progress: (_) {}, cancelled: never), isFalse);
  });

  test('отмена и отсутствие ffmpeg — оригинал', () async {
    if (!ready) return markTestSkipped('нет ffmpeg с libx265');
    expect(await transcodeWithFfmpeg('${dir.path}/hevc.mov', '${dir.path}/c.mp4', progress: (_) {}, cancelled: Future<void>.value()), isFalse);
    expect(
        await transcodeWithFfmpeg('${dir.path}/hevc.mov', '${dir.path}/c.mp4',
            progress: (_) {}, cancelled: Completer<void>().future, ffmpeg: 'нет-такой-программы'),
        isFalse);
  });
}
