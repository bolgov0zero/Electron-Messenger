import 'dart:io';

/// Журнал работы (diag.log в папке данных): понятные строки о связи и входе, без паролей и токенов.
class Diag {
  Diag(Directory dir) : _file = File('${dir.path}${Platform.pathSeparator}diag.log');

  final File _file;

  void call(String message) {
    final line = '${DateTime.now().toIso8601String().substring(0, 19)} $message';
    stdout.writeln(line);
    try {
      if (_file.existsSync() && _file.lengthSync() > 1 << 20) _file.renameSync('${_file.path}.old');
      _file.writeAsStringSync('$line\n', mode: FileMode.append);
    } on FileSystemException {
      // журнал не должен мешать работе
    }
  }
}
