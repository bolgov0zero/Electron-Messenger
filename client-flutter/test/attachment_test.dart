import 'dart:io';

import 'package:electron_messenger/core/attachment.dart';
import 'package:electron_messenger/core/downloads.dart';
import 'package:electron_messenger/platform/open_url.dart';
import 'package:electron_messenger/ui/attachments.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('превью фото — 720 px, у GIF и чужого пути — миниатюра или оригинал', () {
    Att att(Map<String, dynamic> json) => Att(json);
    expect(att({'url': '/files/1_ab.jpg', 'mime': 'image/jpeg'}).previewPath, '/fp/1_ab.jpg');
    expect(att({'url': '/files/1_ab.gif', 'mime': 'image/gif', 'thumb': '/files/t.jpg'}).previewPath, '/files/t.jpg');
    expect(att({'url': '/files/enc_1.jpg', 'mime': 'image/jpeg'}).previewPath, '/files/enc_1.jpg');
    final album = att({
      'url': '/files/a.jpg',
      'mime': 'image/jpeg',
      'more': [
        {'url': '/files/b.pdf', 'mime': 'application/pdf', 'size': 2000000, 'name': 'b.pdf'}
      ],
    });
    expect(album.all.map((a) => a.isMedia), [true, false]);
    expect(album.all.last.sizeLabel, '1.9 МБ');
  });

  test('имя скачанного файла — без путей и служебных знаков', () {
    expect(Downloads.safeName('../../etc/passwd'), 'passwd');
    expect(Downloads.safeName(r'C:\Windows\a:b?.txt'), 'a_b_.txt');
    expect(Downloads.safeName('..'), 'file');
    expect(Downloads.safeName(''), 'file');
    // Точки и пробелы на конце убираются: иначе Windows превратила бы «x.exe.» в программу
    expect(Downloads.safeName('invoice.exe. . '), 'invoice.exe');
  });

  test('скачивание: в папку, повторное имя — с номером, список переживает перезапуск', () async {
    final dir = await Directory.systemTemp.createTemp('downloads');
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) {
      if (request.uri.path.endsWith('missing')) request.response.statusCode = 404;
      request.response.write('содержимое');
      request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final list = File('${dir.path}/downloads.json');
    final folder = Directory('${dir.path}/out');
    final downloads = Downloads(list, folder);
    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}/$path');

    final first = await downloads.fetch(url('a'), 'отчёт.pdf');
    final second = await downloads.fetch(url('b'), 'отчёт.pdf');
    expect(File(first!).readAsStringSync(), 'содержимое');
    expect(second, endsWith('отчёт (1).pdf'));
    expect(await downloads.fetch(url('missing'), 'x.txt'), isNull);
    expect(folder.listSync().length, 2);

    final again = Downloads(list, folder);
    expect(again.pathOf(url('a')), first);
    File(first).deleteSync();
    expect(again.pathOf(url('a')), isNull);
    expect(Downloads(list, folder).pathOf(url('a')), isNull);
  });

  test('сетка: все плитки внутри ширины 300 и не налезают друг на друга', () {
    for (var n = 2; n <= 10; n++) {
      final rects = gridRects(n);
      expect(rects.length, n);
      for (final (i, a) in rects.indexed) {
        expect(a.right, lessThanOrEqualTo(300.01), reason: '$n');
        for (final b in rects.skip(i + 1)) {
          expect(a.deflate(.01).overlaps(b.deflate(.01)), isFalse, reason: '$n');
        }
      }
    }
  });

  test('волна: 38 столбиков от 2 до 26', () {
    final heights = VoiceMessage.heights(List.generate(48, (i) => i % 32));
    expect(heights.length, 38);
    expect(heights.every((h) => h >= 2 && h <= 26), isTrue);
    expect(VoiceMessage.heights(const []).length, 38);
  });

  test('сразу открываются только безопасные типы', () {
    for (final name in ['фото.JPG', 'отчёт.pdf', 'clip.mp4', 'voice.m4a', 'таблица.xlsx', 'архив.zip', r'C:\Users\a\Downloads\notes.txt']) {
      expect(openableFile(name), isTrue, reason: name);
    }
    for (final name in ['a.exe', 'a.exe.', 'a.exe ', 'a.hta', 'a.js', 'a.jse', 'a.wsh', 'a.url', 'a.reg', 'a.cpl', 'a.scf', 'a.lnk', 'a.html', 'a.svg', 'a.docm', 'a.terminal', 'a.desktop', 'без расширения', '.pdf', 'a.pdf.exe']) {
      expect(openableFile(name), isFalse, reason: name);
    }
  });
}
