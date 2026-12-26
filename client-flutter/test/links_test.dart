// Разбор упоминаний, слов поиска, ссылок и оттенка кожи — без окна и сервера.
import 'package:electron_messenger/core/markup.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/platform/open_url.dart';
import 'package:electron_messenger/ui/emoji_picker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('упоминания: по имени и по логину, длинное имя раньше короткого', () {
    const names = ['Анна', 'Анна Мария', 'pavel'];
    expect([for (final p in splitMentions('@Анна Мария и @pavel, а @Аннушка нет', names)) (p.text, p.name)], [
      ('@Анна Мария', 'Анна Мария'),
      (' и ', null),
      ('@pavel', 'pavel'),
      (', а @Аннушка нет', null),
    ]);
  });

  test('слова поиска подсвечиваются без учёта регистра, одиночные буквы не ищутся', () {
    expect(searchTerms(' Отчёт  в '), ['отчёт']);
    expect(searchTerms('в'), isEmpty);
    expect([for (final p in splitTerms('ОТЧЁТ готов, отчёт', ['отчёт'])) if (p.found) p.text], ['ОТЧЁТ', 'отчёт']);
  });

  test('первая ссылка — не из кода и без знаков в конце', () {
    expect(firstUrl('`http://a.example` и https://b.example/x). Дальше'), 'https://b.example/x');
    expect(firstUrl('```\nhttps://a.example\n```'), isNull);
  });

  test('системе отдаются только веб-адреса', () {
    expect(webUrl('https://example.com/a?b=1'), isNotNull);
    for (final bad in ['file:///etc/passwd', 'javascript:alert(1)', 'ftp://host/x', 'https://', 'просто текст', '-a Calculator']) {
      expect(webUrl(bad), isNull, reason: bad);
    }
  });

  test('оттенок кожи получают только одиночные знаки, к которым он применим', () {
    expect(toned('👋', 2), '👋\u{1F3FC}');
    expect(toned('☝️', 1), '☝\u{1F3FB}');
    expect(toned('🔥', 3), '🔥');
    expect(toned('👨‍💻', 3), '👨‍💻');
    expect(toned('👋', 0), '👋');
  });

  test('непрочитанное упоминание растит свой счётчик', () {
    final chats = [const Chat({'id': 1, 'unread': 0})];
    Map<String, dynamic> message(List<int> mentions) => {'chat_id': 1, 'sender_id': 2, 'mentions': mentions};
    expect(applyMessage(chats, message([7]), 7)!.single.unreadMentions, 1);
    expect(applyMessage(chats, message([8]), 7)!.single.unreadMentions, 0);
  });
}
