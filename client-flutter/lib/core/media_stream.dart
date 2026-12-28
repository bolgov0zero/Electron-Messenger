// Видео и голосовые из кэша. Чего на диске ещё нет, качается один раз: проигрыватель берёт его у местного
// посредника (только этот компьютер, по случайному адресу), а тот на ходу пишет файл в кэш.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'media_cache.dart';

/// Один на приложение.
final mediaStreams = MediaStreams(() => media);

/// Насколько вперёд от скачанного можно подождать; дальше (перемотка) кусок берётся прямо с сервера.
const _ahead = 1024 * 1024;

class _Download {
  _Download(this.url, this.file);

  final Uri url;
  final File file;
  final ready = Completer<void>();
  final _more = StreamController<void>.broadcast();
  /// null — сервер не сказал.
  int? length;
  var received = 0;
  var done = false, failed = false;
  String? type;
}

class MediaStreams {
  MediaStreams(this.cache);

  final MediaCache Function() cache;
  HttpServer? _server;
  final _downloads = <String, _Download>{};

  /// Что отдать проигрывателю: путь к файлу, адрес посредника или, если сохранить негде, сам адрес сервера.
  Future<String> playable(Uri url, MediaKind kind) async {
    final store = cache();
    final file = store.cached(url);
    if (file != null) return file.path;
    if (store.dir == null) return '$url';
    try {
      final server = _server ??= await _start();
      var token = _downloads.entries.where((e) => e.value.url == url && !e.value.done && !e.value.failed).firstOrNull?.key;
      if (token == null) {
        await store.dir!.create(recursive: true);
        final random = Random.secure();
        token = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
        // Прежние законченные закачки этого же адреса больше не нужны
        _downloads.removeWhere((_, d) => d.url == url);
        final download = _downloads[token] = _Download(url, File(store.pathFor(url)));
        unawaited(_fetch(download, store, kind));
      }
      return 'http://127.0.0.1:${server.port}/$token';
    } on IOException {
      return '$url';
    }
  }

  // Качаем до конца, даже если проигрыватель уже закрыли: второй раз ролик не понадобится тянуть
  Future<void> _fetch(_Download d, MediaCache store, MediaKind kind) async {
    final started = store.generation;
    final client = store.client();
    IOSink? sink;
    try {
      final response = await client.send(http.Request('GET', d.url)).timeout(store.stall);
      if (response.statusCode != 200) throw HttpException('ответ ${response.statusCode}');
      d
        ..length = response.contentLength
        ..type = response.headers['content-type'];
      sink = d.file.openWrite();
      await sink.flush();
      d.ready.complete();
      await for (final chunk in response.stream.timeout(store.stall)) {
        sink.add(chunk);
        await sink.flush();
        d.received += chunk.length;
        d._more.add(null);
      }
      await sink.close();
      sink = null;
      if (d.length != null && d.received != d.length) throw const HttpException('оборвано');
      d
        ..length = d.received
        ..done = true;
      // Очистили, пока качали, — не оставляем; больше предела — доиграет и уберётся при запуске
      if (!store.adopt(d.url, d.file.path, kind, MediaTier.normal, d.received, started) && started != store.generation) _delete(d.file);
    } catch (_) {
      d.failed = true;
      await sink?.close().catchError((Object _) {});
      _delete(d.file);
    } finally {
      client.close();
      if (!d.ready.isCompleted) d.ready.complete();
      d._more.add(null);
    }
  }

  void _delete(File file) {
    try {
      file.deleteSync();
    } on FileSystemException {
      // уберётся при следующем запуске
    }
  }

  Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_serve(request).catchError((Object _) async {
          // Соединение закрывается в любом случае: иначе проигрыватель ждал бы вечно
          await request.response.close().catchError((Object _) {});
        })));
    return server;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final d = _downloads[request.uri.pathSegments.firstOrNull];
    if (d != null) await d.ready.future;
    if (d == null || d.failed) {
      response.statusCode = d == null ? 404 : 502;
      return response.close();
    }
    if (d.type != null) response.headers.set(HttpHeaders.contentTypeHeader, d.type!);
    final total = d.length;
    var start = 0, end = total == null ? null : total - 1;
    final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (total != null) {
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (range != null) {
        start = int.parse(range.group(1)!);
        if (range.group(2)!.isNotEmpty) end = min(int.parse(range.group(2)!), total - 1);
        if (start >= total) {
          response.statusCode = 416;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
          return response.close();
        }
        response.statusCode = 206;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      }
      response.contentLength = end! - start + 1;
      if (!d.done && start > d.received + _ahead) return _relay(d, response, start, end);
    }
    final RandomAccessFile file;
    try {
      file = await d.file.open();
    } on FileSystemException {
      // Кэш очистили, и файла уже нет: этот запрос отдаёт сам сервер
      return _relay(d, response, start, end);
    }
    try {
      var at = start;
      while (end == null || at <= end) {
        if (at < d.received) {
          await file.setPosition(at);
          final chunk = await file.read(min(64 * 1024, min(d.received, end == null ? d.received : end + 1) - at));
          response.add(chunk);
          at += chunk.length;
          await response.flush();
        } else if (d.done || d.failed) {
          break;
        } else {
          await d._more.stream.first;
        }
      }
      await response.close();
    } finally {
      await file.close();
    }
  }

  // Перемотка далеко вперёд: этот кусок сервер отдаёт напрямую, а файл докачивается своим чередом
  Future<void> _relay(_Download d, HttpResponse response, int start, int? end) async {
    final client = cache().client();
    try {
      final request = http.Request('GET', d.url);
      if (end != null) request.headers[HttpHeaders.rangeHeader] = 'bytes=$start-$end';
      final upstream = await client.send(request).timeout(cache().stall);
      if (upstream.statusCode != (end == null ? 200 : 206)) throw const HttpException('сервер не отдаёт куски');
      await response.addStream(upstream.stream);
      await response.close();
    } finally {
      client.close();
    }
  }
}
