import 'dart:convert';
import 'dart:io';

/// Журнал работы (diag.log в папке данных): понятные строки о записях, соединениях и обновлениях, как в client/main.js.
/// Пароли, токены и тексты сообщений сюда не попадают. Дорос до 200 КБ — остаются свежие 150.
class Diag {
  Diag(Directory dir) : _file = File('${dir.path}${Platform.pathSeparator}diag.log') {
    current = this;
  }

  /// Журнал этого запуска; null — в тестах.
  static Diag? current;

  static const _max = 200 * 1024, _keep = 150 * 1024;
  final File _file;

  void call(String message) {
    final now = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    final line = '${two(now.day)}.${two(now.month)}, ${two(now.hour)}:${two(now.minute)}:${two(now.second)}  ${message.length > 400 ? message.substring(0, 400) : message}';
    stdout.writeln(line);
    try {
      if (_file.existsSync() && _file.lengthSync() + line.length > _max) {
        final bytes = _file.readAsBytesSync();
        var tail = bytes.sublist(bytes.length > _keep ? bytes.length - _keep : 0);
        final newline = tail.indexOf(10);
        if (newline >= 0) tail = tail.sublist(newline + 1);
        _file.writeAsBytesSync(tail);
      }
      _file.writeAsStringSync('$line\n', mode: FileMode.append);
    } on FileSystemException {
      // журнал не должен мешать работе
    }
  }

  String read() {
    try {
      return utf8.decode(_file.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return '';
    }
  }
}
