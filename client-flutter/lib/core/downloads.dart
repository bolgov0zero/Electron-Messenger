// Скачанные файлы: сохраняются в «Загрузки», список помнится и проверяется при запуске (app.js:5879-5946).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Один на приложение: одинаковые вложения разных записей — один файл.
var downloads = Downloads();

class Downloads extends ChangeNotifier {
  Downloads([this.file, this.folder]) {
    try {
      final json = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      for (final e in json.entries) {
        if (File('${e.value}').existsSync()) _done[e.key] = '${e.value}';
      }
    } catch (_) {
      // списка ещё нет
    }
  }

  final File? file;
  /// Куда складывать; null — системная папка «Загрузки».
  final Directory? folder;
  final _done = <String, String>{};
  final _busy = <String>{};

  /// Путь скачанного файла; null — не скачан или уже стёрт.
  String? pathOf(Uri url) {
    final path = _done['$url'];
    if (path == null || File(path).existsSync()) return path;
    _done.remove('$url');
    return null;
  }

  bool busy(Uri url) => _busy.contains('$url');

  static Directory systemFolder() {
    final env = Platform.environment;
    if (Platform.isWindows) return Directory('${env['USERPROFILE']}\\Downloads');
    if (Platform.isLinux) {
      try {
        final r = Process.runSync('xdg-user-dir', ['DOWNLOAD']);
        final path = '${r.stdout}'.trim();
        if (r.exitCode == 0 && path.isNotEmpty && path != env['HOME']) return Directory(path);
      } on ProcessException {
        // утилиты может не быть
      }
    }
    return Directory('${env['HOME']}${Platform.pathSeparator}Downloads');
  }

  /// Имя файла без путей и без того, что не примет файловая система.
  static String safeName(String name) {
    var clean = name.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[<>:"|?*\x00-\x1f]'), '_').trim();
    while (clean.startsWith('.')) {
      clean = clean.substring(1);
    }
    if (clean.length > 180) clean = clean.substring(clean.length - 180);
    return clean.isEmpty ? 'file' : clean;
  }

  static File _free(Directory dir, String name) {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name, ext = dot > 0 ? name.substring(dot) : '';
    var result = File('${dir.path}${Platform.pathSeparator}$name');
    for (var i = 1; result.existsSync(); i++) {
      result = File('${dir.path}${Platform.pathSeparator}$stem ($i)$ext');
    }
    return result;
  }

  /// Сохранить уже полученное содержимое (расшифрованный файл секретного чата).
  Future<String?> save(Uri url, String name, Uint8List bytes) async {
    try {
      final dir = folder ?? systemFolder();
      await dir.create(recursive: true);
      final target = _free(dir, safeName(name));
      await target.writeAsBytes(bytes, flush: true);
      _done['$url'] = target.path;
      _save();
      notifyListeners();
      return target.path;
    } on FileSystemException {
      return null;
    }
  }

  /// Скачать; null — не получилось.
  Future<String?> fetch(Uri url, String name) async {
    final key = '$url';
    if (_busy.contains(key)) return null;
    _busy.add(key);
    notifyListeners();
    final client = http.Client();
    File? part;
    try {
      final response = await client.send(http.Request('GET', url));
      if (response.statusCode != 200) return null;
      final dir = folder ?? systemFolder();
      await dir.create(recursive: true);
      final target = _free(dir, safeName(name));
      part = File('${target.path}.part');
      final sink = part.openWrite();
      try {
        await sink.addStream(response.stream);
      } finally {
        await sink.close();
      }
      await part.rename(target.path);
      _done[key] = target.path;
      _save();
      return target.path;
    } catch (_) {
      try {
        if (part != null && part.existsSync()) part.deleteSync();
      } on FileSystemException {
        // недокачанное останется
      }
      return null;
    } finally {
      client.close();
      _busy.remove(key);
      notifyListeners();
    }
  }

  void _save() {
    try {
      file?.writeAsStringSync(jsonEncode(_done), flush: true);
    } on FileSystemException {
      // список не обязателен
    }
  }
}
