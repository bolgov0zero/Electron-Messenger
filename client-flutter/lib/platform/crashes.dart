// Вылеты. Упавшее приложение само о себе не напишет, поэтому при следующем запуске переписываем в журнал суть из
// отчёта системы: на macOS — из «Диагностических отчётов», на Windows — из crash.txt, который пишет обработчик
// в нативной части (windows/runner/call_window.cpp).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'diag.dart';

const bundleId = 'com.corpchat.electronMessenger';

/// Просит нативную часть писать вылеты в папку данных (Windows).
Future<void> watchCrashes(Directory dir) async {
  if (!Platform.isWindows) return;
  try {
    await const MethodChannel('app/callwin').invokeMethod<void>('crashFile', {'path': '${dir.path}\\crash.txt'});
  } catch (_) {
    // старая нативная часть — вылеты останутся только в журнале Windows
  }
}

/// Короткая суть отчёта macOS (.ips): когда, что за сбой и где. null — это не наше приложение или отчёт не разобран.
String? crashSummary(String report) {
  try {
    final split = report.indexOf('\n');
    final head = jsonDecode(report.substring(0, split)) as Map<String, dynamic>;
    if (head['bundleID'] != bundleId) return null;
    final body = jsonDecode(report.substring(split + 1)) as Map<String, dynamic>;
    final exception = body['exception'] as Map? ?? const {}, end = body['termination'] as Map? ?? const {};
    final images = (body['usedImages'] as List?) ?? const [];
    var frames = (body['lastExceptionBacktrace'] as List?) ?? const [];
    if (frames.isEmpty) {
      final threads = (body['threads'] as List?) ?? const [];
      final at = (body['faultingThread'] as num?)?.toInt() ?? 0;
      if (at < threads.length) frames = ((threads[at] as Map)['frames'] as List?) ?? const [];
    }
    String line(Map f) {
      final i = (f['imageIndex'] as num?)?.toInt() ?? -1;
      final image = i >= 0 && i < images.length ? (images[i] as Map)['name'] ?? '?' : '?';
      final symbol = '${f['symbol'] ?? '0x${((f['imageOffset'] as num?)?.toInt() ?? 0).toRadixString(16)}'}';
      return '    $image  ${symbol.length > 120 ? symbol.substring(0, 120) : symbol}';
    }

    final when = '${head['timestamp'] ?? ''}'.split('.').first;
    return [
      'ВЫЛЕТ $when, версия ${head['app_version'] ?? '?'}: ${exception['type'] ?? '?'} ${exception['signal'] ?? ''} ${end['indicator'] ?? ''}'.trimRight(),
      for (final f in frames.take(14)) line(f as Map),
    ].join('\n');
  } catch (_) {
    return null;
  }
}

/// Пишет в журнал вылеты, случившиеся с прошлого запуска.
Future<void> reportCrashes(Directory dir, Diag diag, {Directory? reports}) async {
  final sep = Platform.pathSeparator;
  try {
    final native = File('${dir.path}${sep}crash.txt');
    if (await native.exists()) {
      for (final line in const LineSplitter().convert(utf8.decode(await native.readAsBytes(), allowMalformed: true))) {
        if (line.trim().isNotEmpty) diag.call('ВЫЛЕТ $line');
      }
      await native.delete();
    }
    final folder = reports ?? (Platform.isMacOS ? Directory('${Platform.environment['HOME']}/Library/Logs/DiagnosticReports') : null);
    if (folder == null || !await folder.exists()) return;
    final stamp = File('${dir.path}${sep}crash-seen');
    // В первый раз смотрим на три дня назад: вылет перед обновлением тоже нужен
    final since = await stamp.exists() ? await stamp.lastModified() : DateTime.now().subtract(const Duration(days: 3));
    final found = <(DateTime, String)>[];
    await for (final file in folder.list()) {
      if (file is! File || !file.path.endsWith('.ips')) continue;
      final changed = await file.lastModified();
      if (!changed.isAfter(since)) continue;
      final summary = crashSummary(utf8.decode(await file.readAsBytes(), allowMalformed: true));
      if (summary != null) found.add((changed, summary));
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, summary) in found.length > 3 ? found.sublist(found.length - 3) : found) {
      diag.crash(summary);
    }
    await stamp.writeAsString('');
  } on FileSystemException {
    // отчёты недоступны — без них
  }
}
