import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/uploads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late Uploads uploads;
  final deleted = <Object?>[];
  final complaints = <String>[];
  var reply = 200;
  Completer<void>? hold;

  setUp(() async {
    deleted.clear();
    complaints.clear();
    reply = 200;
    hold = null;
    var count = 0;
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      try {
        final body = await request.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
        if (hold != null) await hold!.future;
        request.response.statusCode = reply;
        final head = latin1.decode(body.take(300).toList());
        request.response.write(jsonEncode(reply == 200
            ? {'url': '/files/${++count}.bin', 'thumb': null, 'mime': head.contains('image/png') ? 'image/png' : 'other', 'size': body.length}
            : {'error': 'Расширение .png не разрешено'}));
        await request.response.close();
      } catch (_) {
        // клиент отменил загрузку
      }
    });
    uploads = Uploads(
      request: (method, path, [body]) async {
        if (method == 'DELETE') deleted.add((body as Map)['url']);
        return const ApiResult(200, {
          'image': {'maxSizeMb': 1, 'extensions': ['png']},
          'video': {'maxSizeMb': 1, 'extensions': ['mp4']},
          'file': {'maxSizeMb': 1, 'extensions': ['pdf']},
        });
      },
      endpoint: (path) => Uri.parse('http://127.0.0.1:${server.port}/api$path'),
      token: () => 'token',
    );
  });

  tearDown(() => server.close(force: true));

  UploadSource source(String name, [int size = 100]) => UploadSource(name, bytes: Uint8List(size));
  Future<void> settle() async {
    for (var i = 0; i < 200 && uploads.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('несколько файлов уходят одним вложением: первый и more', () async {
    await uploads.add([source('a.png'), source('b.pdf')], complaints.add);
    expect(uploads.title, 'Вложений: 2');
    expect(uploads.attachment, isNull, reason: 'ещё грузится');
    await settle();
    final attachment = uploads.attachment!;
    expect(attachment['url'], startsWith('/files/'));
    expect((attachment['more'] as List).length, 1);
    expect(complaints, isEmpty);
  });

  test('размер, расширение и число файлов проверяются до загрузки', () async {
    await uploads.add([source('x.exe'), source('big.png', 2 * 1024 * 1024)], complaints.add);
    expect(uploads.items, isEmpty);
    expect(complaints, ['Расширение .exe не разрешено', 'Файл слишком большой (макс. 1 МБ)']);
    complaints.clear();
    await uploads.add([for (var i = 0; i < 12; i++) source('$i.png')], complaints.add);
    expect(uploads.items.length, maxAttach);
    expect(complaints, ['Можно прикрепить не больше 10 файлов']);
    expect(uploads.title, '10 изображений');
    await settle();
  });

  test('убранный загруженный файл удаляется с сервера, отправленный — остаётся', () async {
    await uploads.add([source('a.png'), source('b.png')], complaints.add);
    await settle();
    final first = uploads.items.first;
    uploads.remove(first.id);
    expect(deleted, [first.data!['url']]);
    uploads.clear(sent: true);
    expect(deleted.length, 1);
    expect(uploads.empty, isTrue);
  });

  test('отмена во время загрузки и отказ сервера', () async {
    hold = Completer<void>();
    await uploads.add([source('a.png')], complaints.add);
    uploads.remove(uploads.items.single.id);
    hold!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(uploads.empty, isTrue);
    expect(complaints, isEmpty);
    expect(deleted, isEmpty);

    hold = null;
    reply = 400;
    await uploads.add([source('a.png')], complaints.add);
    await settle();
    expect(uploads.empty, isTrue);
    expect(complaints, ['Расширение .png не разрешено']);
  });
}
