// Чтение localStorage прежнего клиента. Образец создан самим Electron: первые значения уже в таблице (.ldb, сжатой),
// изменения поверх них — в журнале (.log).
import 'dart:io';

import 'package:electron_messenger/core/local_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('значения из таблицы и журнала: новое поверх старого, удалённого нет', () {
    final values = readLocalStorage(Directory('test/fixtures/localstorage'));
    expect(values['mod_gif_on'], '1');
    expect(values['accent'], 'amber');
    expect(values['chatPattern'], 'pets');
    expect(values['sidebarHidden'], '1');
    expect(values['added_later'], 'да');
    expect(values['Ключ по-русски'], 'Привет, мир 👋');
    expect(values['chat_folder_filter_7_server'], '12');
    expect(values.containsKey('to_delete'), isFalse);
    expect([for (var i = 0; i < 300; i++) values['big_$i'] == 'повтор $i ' * 40].every((same) => same), isTrue);
  });

  test('нет папки или в ней мусор — пусто, без исключений', () async {
    expect(readLocalStorage(Directory('test/fixtures/нет такой')), isEmpty);
    final dir = await Directory.systemTemp.createTemp('ls');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/000001.ldb').writeAsBytesSync(List.generate(400, (i) => i % 251));
    File('${dir.path}/000002.log').writeAsBytesSync(List.generate(400, (i) => 255 - i % 251));
    expect(readLocalStorage(dir), isEmpty);
  });
}
