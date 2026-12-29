import 'dart:convert';
import 'dart:io';

import '../core/calls.dart';
import '../core/flag.dart';

/// Выбор устройств и «идти по UDP» на этом компьютере (в нынешнем клиенте — cl_dev_* и cl_udp в localStorage).
class FileCallLocal implements CallLocal {
  FileCallLocal(this.file) {
    try {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      _udp = flag(json['udp']);
      _echo = json['echo'] != false;
      for (final e in (json['devices'] as Map? ?? const {}).entries) {
        if (e.value is Map) _devices['${e.key}'] = {'id': '${e.value['id']}', 'label': '${e.value['label']}'};
      }
    } catch (_) {
      // файла нет или он испорчен — настройки по умолчанию
    }
  }

  final File file;
  var _udp = false, _echo = true;
  final _devices = <String, Map<String, String>>{};

  @override
  bool get udp => _udp;

  @override
  set udp(bool value) {
    _udp = value;
    _save();
  }

  @override
  bool get echo => _echo;

  @override
  set echo(bool value) {
    _echo = value;
    _save();
  }

  @override
  Map<String, Map<String, String>> get devices => _devices;

  @override
  void setDevice(String kind, String? id, String label) {
    if (id == null || id.isEmpty) {
      _devices.remove(kind);
    } else {
      _devices[kind] = {'id': id, 'label': label};
    }
    _save();
  }

  void _save() {
    try {
      file.writeAsStringSync(jsonEncode({'udp': _udp, 'echo': _echo, 'devices': _devices}));
    } on FileSystemException {
      // не записалось — выбор не переживёт перезапуск
    }
  }
}
