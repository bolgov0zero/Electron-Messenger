import 'dart:math';

/// Адрес сервера: с портом — http и ws, без порта (домен) или с портом 443 — https и wss. Написанное явно «https://»
/// сохраняется: иначе «https://host:8443» уходил бы по http и пароль шёл бы открытым текстом.
class ServerAddress {
  const ServerAddress._(this.value);

  /// «host» или «host:port»; «https://host:port» — когда без этого адрес считался бы незащищённым.
  final String value;

  factory ServerAddress.parse(String input) {
    final text = input.trim();
    final rest = text.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '').replaceFirst(RegExp(r'/+$'), '');
    final https = text.toLowerCase().startsWith('https://');
    return ServerAddress._(https && !_secureByDefault(rest) ? 'https://$rest' : rest);
  }

  static bool _secureByDefault(String host) => !RegExp(r':\d+$').hasMatch(host) || host.endsWith(':443');

  String get _host => value.startsWith('https://') ? value.substring(8) : value;

  bool get isEmpty => value.isEmpty;
  bool get secure => value.startsWith('https://') || _secureByDefault(value);

  Uri api(String path) => Uri.parse('${secure ? 'https' : 'http'}://$_host/api$path');

  /// Файл самого сервера вне /api (картинки карточек ссылок).
  Uri file(String path) => Uri.parse('${secure ? 'https' : 'http'}://$_host$path');

  /// Токен в адресе нужен только прежним серверам: адрес пишется в журналы прокси.
  Uri socket([String? token]) =>
      Uri.parse('${secure ? 'wss' : 'ws'}://$_host/ws?${token == null ? '' : 'token=${Uri.encodeQueryComponent(token)}&'}inst=$_instance');

  /// Метка этого запуска приложения: по ней сервер узнаёт переподключение после обрыва и не завершает звонок.
  static final _instance = [for (var i = 0, r = Random.secure(); i < 12; i++) r.nextInt(36).toRadixString(36)].join();

  @override
  String toString() => value;

  @override
  bool operator ==(Object other) => other is ServerAddress && other.value == value;

  @override
  int get hashCode => value.hashCode;
}
