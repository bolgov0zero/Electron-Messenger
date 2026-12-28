import 'dart:math';

/// Адрес сервера так же, как его понимает нынешний клиент (httpProto/wsProto в app.js):
/// с портом — http и ws, без порта (домен) — https и wss.
class ServerAddress {
  const ServerAddress._(this.value);

  /// «host» или «host:port», без протокола.
  final String value;

  factory ServerAddress.parse(String input) =>
      ServerAddress._(input.trim().replaceFirst(RegExp(r'^https?://', caseSensitive: false), '').replaceFirst(RegExp(r'/+$'), ''));

  bool get isEmpty => value.isEmpty;
  bool get secure => !RegExp(r':\d+$').hasMatch(value);

  Uri api(String path) => Uri.parse('${secure ? 'https' : 'http'}://$value/api$path');

  /// Файл самого сервера вне /api (картинки карточек ссылок).
  Uri file(String path) => Uri.parse('${secure ? 'https' : 'http'}://$value$path');

  Uri socket(String token) => Uri.parse('${secure ? 'wss' : 'ws'}://$value/ws?token=${Uri.encodeQueryComponent(token)}&inst=$_instance');

  /// Метка этого запуска приложения: по ней сервер узнаёт переподключение после обрыва и не завершает звонок.
  static final _instance = [for (var i = 0, r = Random.secure(); i < 12; i++) r.nextInt(36).toRadixString(36)].join();

  @override
  String toString() => value;

  @override
  bool operator ==(Object other) => other is ServerAddress && other.value == value;

  @override
  int get hashCode => value.hashCode;
}
