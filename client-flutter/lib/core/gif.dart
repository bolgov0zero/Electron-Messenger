// GIF из Klipy (модуль «GIF», gif-klipy.js). Обычно запросы и картинки идут прямо с устройства пользователя, а сервер лишь
// отдаёт ключ в списке модулей. При «GIF через сервер» (сети, где Klipy закрыт) то же самое идёт через сервер чата, см. GifRoute.
// В сообщении — только ссылки Klipy и размеры.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'server_address.dart';

/// Адрес API; проверка без человека подставляет свой, чтобы не обращаться к настоящему сервису.
var gifApi = 'https://api.klipy.com/api/v1/';

/// Путь «через сервер»: переключатель в админке. Адреса в сообщениях не меняются — подменяются в момент загрузки.
class GifRoute {
  const GifRoute(this.server, this.token, this.ticket);

  final ServerAddress server;
  /// Вход — для поиска; [ticket] — пропуск в адресе картинки, чтобы она грузилась так же, как обычная.
  final String token, ticket;

  static final _klipy = RegExp(r'(^|\.)klipy\.com$', caseSensitive: false);

  Uri api(String path) => server.api('/gif/klipy/$path');

  /// Откуда качать картинку: адреса Klipy — через сервер, прочие как есть.
  Uri media(Uri url) => url.scheme == 'https' && _klipy.hasMatch(url.host)
      ? server.api('/gif/media').replace(queryParameters: {'t': ticket, 'u': '$url'})
      : url;

  @override
  bool operator ==(Object other) => other is GifRoute && other.server == server && other.token == token && other.ticket == ticket;

  @override
  int get hashCode => Object.hash(server, token, ticket);
}

class GifItem {
  GifItem(this.json);

  final Map<String, dynamic> json;

  String get slug => '${json['slug'] ?? ''}';
  String get title => '${json['title'] ?? ''}';

  Map<String, dynamic> _size(List<String> order) {
    final file = json['file'] as Map? ?? const {};
    for (final size in order) {
      if (file[size] is Map) return (file[size] as Map).cast<String, dynamic>();
    }
    return const {};
  }

  /// Картинка для сетки и её размеры (w, h — 0, если их нет).
  ({String url, int width, int height})? get preview {
    final size = _size(const ['sm', 'md', 'hd']);
    final media = (size['webp'] ?? size['jpg'] ?? size['mp4']) as Map?;
    final url = media?['url'] as String?;
    if (url == null) return null;
    return (url: url, width: (media!['width'] as num?)?.toInt() ?? 0, height: (media['height'] as num?)?.toInt() ?? 0);
  }

  /// Что кладётся в сообщение: ссылки на средний размер и размеры кадра.
  Map<String, dynamic> get attachment {
    final size = _size(const ['md', 'sm', 'hd', 'xs']);
    String url(String type) => ((size[type] as Map?)?['url'] as String?) ?? '';
    final dims = (size['mp4'] ?? size['webp'] ?? size['jpg']) as Map? ?? const {};
    return {
      'gif': {
        'provider': 'klipy',
        'slug': slug,
        'title': title,
        'w': (dims['width'] as num?)?.toInt() ?? 320,
        'h': (dims['height'] as num?)?.toInt() ?? 240,
        'mp4': url('mp4'),
        'webp': url('webp'),
        'jpg': url('jpg'),
      },
    };
  }
}

class GifError implements Exception {
  const GifError(this.message);

  final String message;
}

class GifService {
  GifService(this.key, String user, {this.route, http.Client Function()? client})
      : _client = client ?? http.Client.new,
        customerId = _anonymous(user);

  /// null — напрямую в Klipy.
  final GifRoute? route;

  /// Откуда качать картинку из панели; null — по её собственному адресу.
  Uri? source(String url) {
    final parsed = Uri.tryParse(url);
    return parsed == null ? null : route?.media(parsed);
  }

  final String key;
  /// Постоянный обезличенный идентификатор: имён и номеров пользователя Klipy не получает.
  final String customerId;
  final http.Client Function() _client;

  static const perPage = 24;
  // Ответы запоминаются, чтобы не тратить лимит ключа на повторы
  final _cache = <String, ({List<GifItem> items, bool hasNext})>{};
  List<({String name, String query})>? _categories;

  static String _anonymous(String seed) {
    var h = 2166136261;
    for (final unit in seed.codeUnits) {
      h = ((h ^ unit) * 16777619) & 0xFFFFFFFF;
    }
    return 'c${h.toRadixString(16)}';
  }

  Future<Map> _call(String path, {Map<String, String> query = const {}, Object? body}) async {
    // Через сервер ключ подставляет он сам, вместо него в запросе наш вход
    final via = route;
    final url = via?.api(path) ?? Uri.parse('$gifApi${Uri.encodeComponent(key)}/$path');
    final auth = {if (via != null) 'Authorization': 'Bearer ${via.token}'};
    final client = _client();
    final http.Response response;
    try {
      response = await (body == null
              ? client.get(url.replace(queryParameters: {'customer_id': customerId, 'locale': 'ru', ...query}), headers: auth)
              : client.post(url, headers: {'Content-Type': 'application/json', ...auth}, body: jsonEncode(body)))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      throw const GifError('Нет связи с Klipy');
    } finally {
      client.close();
    }
    final status = response.statusCode;
    if (status == 429) throw const GifError('Лимит запросов Klipy исчерпан');
    if (via != null && status == 502) throw const GifError('Сервер не смог связаться с Klipy');
    if (status == 401 || status == 403 || status == 404) throw const GifError('Klipy не принял ключ');
    if (status < 200 || status >= 300) throw GifError('Klipy вернул ошибку $status');
    try {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    } catch (_) {
      throw const GifError('Klipy вернул непонятный ответ');
    }
  }

  /// Популярное ([query] пустой) или поиск — в том порядке, что отдал Klipy.
  Future<({List<GifItem> items, bool hasNext})> list(String query, int page) async {
    final id = '$query|$page';
    final cached = _cache[id];
    if (cached != null) return cached;
    final json = await _call(query.isEmpty ? 'gifs/trending' : 'gifs/search',
        query: {'page': '$page', 'per_page': '$perPage', 'format_filter': 'mp4,webp,jpg', if (query.isNotEmpty) 'q': query});
    final data = json['data'] is Map ? json['data'] as Map : const {};
    final out = (
      items: [
        for (final item in (data['data'] is List ? data['data'] as List : const []))
          if (item is Map && item['file'] is Map && (item['type'] == null || item['type'] == 'gif')) GifItem(item.cast<String, dynamic>()),
      ],
      hasNext: data['has_next'] == true,
    );
    _cache[id] = out;
    if (_cache.length > 60) _cache.remove(_cache.keys.first);
    return out;
  }

  /// Темы для быстрого выбора; при сбое — пусто.
  Future<List<({String name, String query})>> categories() async {
    final known = _categories;
    if (known != null) return known;
    try {
      final data = (await _call('gifs/categories'))['data'];
      List? pick(Object? v) => v is List && v.isNotEmpty && v.first is Map ? v : null;
      final inner = data is Map ? data['data'] : null;
      final list = pick(data) ?? pick(inner) ?? pick(data is Map ? data['categories'] : null) ?? pick(inner is Map ? inner['categories'] : null) ?? const [];
      return _categories = [
        for (final c in list.cast<Map>())
          (name: '${c['category'] ?? c['name'] ?? c['query'] ?? ''}'.trim(), query: '${c['query'] ?? c['category'] ?? c['name'] ?? ''}'.trim()),
      ].where((c) => c.name.isNotEmpty && c.query.isNotEmpty).take(14).toList();
    } on GifError {
      return const [];
    }
  }

  /// Сообщает Klipy о выбранной GIF (их статистика поиска); сбой не важен.
  void share(String slug, String query) {
    unawaited(_call('gifs/share/${Uri.encodeComponent(slug)}', body: {'customer_id': customerId, 'q': query}).then((_) {}, onError: (Object _) {}));
  }
}
