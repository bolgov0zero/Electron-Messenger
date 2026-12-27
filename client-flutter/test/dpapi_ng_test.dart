import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/platform/dpapi_ng.dart';
import 'package:flutter_test/flutter_test.dart';

// Настоящий Windows. Правило LOCAL=user проверяет сами вызовы без домена; SID открывается только в домене.
void main() {
  group('DPAPI-NG', () {
    test('зашифрованное открывается обратно', () {
      final sealed = ngProtect(utf8.encode('ключ профиля'), 'LOCAL=user');
      expect(sealed.length, greaterThan(20));
      expect(utf8.decode(ngUnprotect(sealed)), 'ключ профиля');
    });

    test('на SID пользователя: в домене открывается, вне домена — понятный отказ', () {
      final sid = currentUserSid();
      expect(sid, startsWith('S-1-'));
      try {
        expect(utf8.decode(ngUnprotect(ngProtect(utf8.encode('k'), 'SID=$sid'))), 'k');
        stdout.writeln('DPAPI-NG на SID работает: компьютер в домене');
      } on StateError catch (e) {
        stdout.writeln('DPAPI-NG на SID: ${e.message}');
      }
    });

    test('мусор не расшифровывается', () => expect(() => ngUnprotect(utf8.encode('мусор мусор мусор')), throwsStateError));
  }, skip: Platform.isWindows ? false : 'только Windows');
}
