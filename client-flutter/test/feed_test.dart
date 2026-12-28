// Разметка сообщений, подписи в ленте, серии и очередь отправки — без сервера и окна.
import 'dart:io';

import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/markup.dart';
import 'package:electron_messenger/core/outbox.dart';
import 'package:flutter_test/flutter_test.dart';

List<Run> runs(String text) => parseMessage(text).single.runs;

Message message({int id = 1, int sender = 1, int at = 1000, String? username}) =>
    Message({'id': id, 'sender_id': sender, 'sent_at': at, 'sender_username': username});

void main() {
  group('разметка', () {
    test('жирный, курсив, секрет и код', () {
      final r = runs('а **б** __в__ ||г|| `**д**`');
      expect([for (final x in r.where((x) => x.bold)) x.text], ['б']);
      expect([for (final x in r.where((x) => x.italic)) x.text], ['в']);
      expect([for (final x in r.where((x) => x.secret)) x.text], ['г']);
      // Внутри кода разметка не действует
      expect([for (final x in r.where((x) => x.code)) x.text], ['**д**']);
    });

    test('подчёркивания внутри слова — не курсив', () {
      expect(runs('имя__файла__тут').single.italic, isFalse);
    });

    test('блок кода отделяется от текста', () {
      final blocks = parseMessage('до\n```\nx = 1\n```\nпосле');
      expect([for (final b in blocks) b.code ?? b.runs.map((r) => r.text).join()], ['до', 'x = 1', 'после']);
    });

    test('ссылка без знаков препинания в конце', () {
      final link = runs('см. https://example.org/a_(b)). Дальше').singleWhere((r) => r.link != null);
      expect(link.link, 'https://example.org/a_(b)');
      expect(trimUrl('https://example.org/x!'), 'https://example.org/x');
    });

    test('только эмодзи', () {
      expect(isEmojiOnly('👍'), isTrue);
      expect(isEmojiOnly('👨‍👩‍👧 ❤️'), isTrue);
      expect(isEmojiOnly('1️⃣'), isTrue);
      expect(isEmojiOnly('123'), isFalse);
      expect(isEmojiOnly('да 👍'), isFalse);
    });

    test('пустые строки в начале и пробелы в конце не показываются', () {
      expect(cleanText('\n  \nтекст  \n\n'), 'текст');
      expect(cleanText('\u200b\u2800'), '');
    });
  });

  test('подписи даты, «был в сети», печати и участников', () {
    final now = DateTime(2026, 3, 1, 12, 0);
    expect(dayLabel(DateTime(2026, 3, 1, 1), now: now), 'Сегодня');
    expect(dayLabel(DateTime(2026, 2, 28, 23), now: now), 'Вчера');
    expect(dayLabel(DateTime(2026, 2, 3), now: now), '3 февраля');
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch ~/ 1000;
    expect(lastSeenText(null, now: now), 'Был в сети');
    expect(lastSeenText(ago(const Duration(minutes: 5)), now: now), 'Был в сети 5 мин. назад');
    expect(lastSeenText(ago(const Duration(hours: 30)), now: now), 'Был в сети вчера в 06:00');
    expect(typingLabel(['Анна'], withName: false), 'печатает…');
    expect(typingLabel(['Анна', 'Борис', 'Вера'], withName: true), 'Анна и ещё 2 печатают…');
    expect([1, 2, 5, 11, 21, 22].map(membersLabel).toList(),
        ['1 участник', '2 участника', '5 участников', '11 участников', '21 участник', '22 участника']);
  });

  test('серия — один автор не дальше минуты', () {
    expect(message(at: 1059).follows(message()), isTrue);
    expect(message(at: 1060).follows(message()), isFalse);
    expect(message(sender: 2).follows(message()), isFalse);
    expect(message(username: '__system__').follows(message()), isFalse);
    expect(message().follows(null), isFalse);
  });

  group('очередь отправки', () {
    late Directory dir;
    late File file;
    final sent = <Map<String, dynamic>>[];
    var online = true;

    Outbox make({Duration failAfter = const Duration(seconds: 20)}) => Outbox(
          send: (p) {
            if (online) sent.add(p);
            return online;
          },
          file: file,
          failAfter: failAfter,
        );

    setUp(() {
      dir = Directory.systemTemp.createTempSync('outbox');
      file = File('${dir.path}/outbox.json');
      sent.clear();
      online = true;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('без связи — «не отправлено»; связь вернулась — уходит с тем же client_id', () {
      online = false;
      final box = make()..add(5, 'привет');
      final item = box.forChat(5).single;
      expect(item.state, SendState.failed);
      online = true;
      box.retryAll();
      expect(item.state, SendState.sending);
      expect(sent.single['client_id'], item.clientId);
      box.remove(item.clientId);
      expect(box.forChat(5), isEmpty);
    });

    test('сервер молчит — через срок «не отправлено»', () async {
      final box = make(failAfter: const Duration(milliseconds: 20))..add(1, 'x');
      expect(box.forChat(1).single.state, SendState.sending);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(box.forChat(1).single.state, SendState.failed);
    });

    test('переживает перезапуск; отклонённое остаётся неотправленным и само не уходит', () {
      make()
        ..add(1, 'первое')
        ..add(2, 'второе');
      final next = Outbox(send: (_) => false, file: null)..restore(file);
      expect([for (final p in next.forChat(1)) (p.text, p.state)], [('первое', SendState.failed)]);
      next.reject(1);
      expect(next.forChat(1), hasLength(1));
      final live = make()..add(3, 'третье');
      live.reject(3);
      expect([for (final p in live.forChat(3)) (p.text, p.state, p.rejected)], [('третье', SendState.failed, true)]);
      sent.clear();
      live.retryAll();
      expect(sent.where((p) => p['chat_id'] == 3), isEmpty);
      live.retry(live.forChat(3).single.clientId);
      expect(sent.where((p) => p['chat_id'] == 3), hasLength(1));
      // отказ называет сообщение: соседнее не трогаем
      live.add(3, 'четвёртое');
      live.reject(3, live.forChat(3).last.clientId);
      expect([for (final p in live.forChat(3)) p.state], [SendState.sending, SendState.failed]);
    });

    test('просьба подождать: задержанные уходят повторно сами и по порядку', () async {
      final box = make()
        ..add(1, 'раз')
        ..add(1, 'два');
      final items = box.forChat(1);
      sent.clear();
      // ответ на первое пришёл с большим сроком, чем на второе: порядок всё равно прежний
      box.postpone(items[0].clientId, const Duration(milliseconds: 60));
      box.postpone(items[1].clientId, const Duration(milliseconds: 30));
      expect(sent, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect([for (final p in sent) p['text']], ['раз', 'два']);
      expect(items[0].state, SendState.sending);
      box.clear();
    });
  });
}
