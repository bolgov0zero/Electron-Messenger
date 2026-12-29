// Вылеты и ошибки в журнале: суть отчёта macOS, файл обработчика Windows, стек ошибки без токенов.
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/platform/crashes.dart';
import 'package:electron_messenger/platform/diag.dart';
import 'package:flutter_test/flutter_test.dart';

String report(String bundle) => '${jsonEncode({'bundleID': bundle, 'app_version': '4.6.0', 'timestamp': '2026-12-29 17:32:49.00 +0400'})}\n${jsonEncode({
      'exception': {'type': 'EXC_CRASH', 'signal': 'SIGABRT'},
      'termination': {'indicator': 'Abort trap: 6'},
      'usedImages': [
        {'name': 'AppKit'},
        {'name': 'Electron'}
      ],
      'lastExceptionBacktrace': [
        {'imageIndex': 0, 'symbol': '-[NSWindow setStyleMask:]'},
        {'imageIndex': 1, 'symbol': 'CallWindowChannel.handleWindow'},
        {'imageIndex': 1, 'imageOffset': 4096},
      ],
    })}';

void main() {
  test('вылеты прошлого запуска попадают в журнал один раз, чужие отчёты — нет', () async {
    final dir = Directory.systemTemp.createTempSync('crash'), reports = Directory.systemTemp.createTempSync('reports');
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(() => reports.deleteSync(recursive: true));
    File('${reports.path}/Electron-1.ips').writeAsStringSync(report(bundleId));
    File('${reports.path}/Other-1.ips').writeAsStringSync(report('com.example.other'));
    File('${reports.path}/broken.ips').writeAsStringSync('не отчёт');
    File('${dir.path}/crash.txt').writeAsStringSync('29.12 17:00:00, код 0xC0000005, libwebrtc.dll+0x1F\r\n');
    final diag = Diag(dir);
    await reportCrashes(dir, diag, reports: reports);
    final text = diag.read();
    expect(text, contains('ВЫЛЕТ 29.12 17:00:00, код 0xC0000005, libwebrtc.dll+0x1F'));
    expect(text, contains('ВЫЛЕТ 2026-12-29 17:32:49, версия 4.6.0: EXC_CRASH SIGABRT Abort trap: 6'));
    expect(text, contains('Electron  CallWindowChannel.handleWindow'));
    expect(text, contains('Electron  0x1000'));
    expect('ВЫЛЕТ'.allMatches(text).length, 2);
    expect(File('${dir.path}/crash.txt').existsSync(), isFalse);

    await reportCrashes(dir, diag, reports: reports);
    expect('ВЫЛЕТ'.allMatches(diag.read()).length, 2);
  });

  test('ошибка пишется со стеком, без токена и не повторяется подряд', () {
    final dir = Directory.systemTemp.createTempSync('diag');
    addTearDown(() => dir.deleteSync(recursive: true));
    final diag = Diag(dir);
    for (var i = 0; i < 3; i++) {
      diag.error('связь', 'не открылся wss://host/ws?token=abc.def-123', '#0 main (file.dart:1)');
    }
    final text = diag.read();
    expect('ОШИБКА · Приложение: Связь'.allMatches(text).length, 1);
    expect(text, contains('token=…'));
    expect(text, isNot(contains('abc.def')));
    expect(text, contains('    #0 main (file.dart:1)'));
  });
}
