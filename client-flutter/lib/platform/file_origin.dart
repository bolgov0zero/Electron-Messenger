// Пометка «файл из интернета», как у браузера: по ней система предупреждает перед запуском, а Office открывает документ
// в защищённом просмотре. В Linux такой пометки нет.
import 'dart:io';

Future<void> markDownloaded(String path) async {
  try {
    if (Platform.isWindows) {
      // Поток NTFS Zone.Identifier: 3 — зона «Интернет». На FAT потоков нет — тогда без пометки
      await File('$path:Zone.Identifier').writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n', flush: true);
    } else if (Platform.isMacOS) {
      final time = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toRadixString(16);
      await Process.run('/usr/bin/xattr', ['-w', 'com.apple.quarantine', '0081;$time;Electron;', path]);
    }
  } on Object {
    // пометка не обязательна для самого скачивания
  }
}
