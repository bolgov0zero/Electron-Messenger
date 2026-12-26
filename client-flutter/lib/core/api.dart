import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'server_address.dart';

/// Ответ сервера. [status] 0 — до сервера не достучались или он ответил не тем (например, страницей прокси).
class ApiResult {
  const ApiResult(this.status, [this.data]);

  final int status;
  final Object? data;

  bool get ok => status >= 200 && status < 300;
  bool get unreachable => status == 0;
  Map<String, dynamic> get map => data is Map<String, dynamic> ? data as Map<String, dynamic> : const {};
  String? get code => map['code'] as String?;
  String? get error => map['error'] as String?;
}

/// Один запрос к серверу чата. Про сессию не знает: что делать с отказом, решает AccountSession.
class ApiClient {
  ApiClient({http.Client? client, this.timeout = const Duration(seconds: 20)}) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  Future<ApiResult> send(ServerAddress server, String method, String path, {Object? body, String? token}) async {
    try {
      final request = http.Request(method, server.api(path));
      request.headers['Content-Type'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      if (body != null) request.body = jsonEncode(body);
      final response = await http.Response.fromStream(await _client.send(request).timeout(timeout)).timeout(timeout);
      return ApiResult(response.statusCode, jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      return const ApiResult(0); // не JSON
    } on TimeoutException {
      return const ApiResult(0);
    } on Exception {
      return const ApiResult(0); // нет связи, отказ в соединении, неверный адрес
    } on ArgumentError {
      return const ApiResult(0); // адрес, из которого не получается ссылка
    }
  }

  void close() => _client.close();
}
