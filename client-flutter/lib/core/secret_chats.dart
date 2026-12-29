// Секретные чаты одной учётной записи: ключи на этом компьютере, расшифровка, подключение новых устройств.
// Поведение и формат файла ключей — как в client/src/app.js (scLoadKeys, scRedeem, scApproveRequest, scPollPending).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:webcrypto/webcrypto.dart';

import 'api.dart';
import 'flag.dart';
import 'secret_crypto.dart';
import 'secret_store.dart';

typedef SecretRequest = Future<ApiResult> Function(String method, String path, [Object? body]);

/// Что было зашифровано в сообщении: текст и сведения о файле {n: имя, m: тип, s: размер}.
class SecretPayload {
  const SecretPayload(this.text, [this.file]);

  final String text;
  final Map<String, dynamic>? file;

  /// Старые сообщения без обёртки — голый текст.
  factory SecretPayload.parse(String plain) {
    try {
      final o = jsonDecode(plain);
      if (o is Map && o['v'] == 2) return SecretPayload(o['t'] as String? ?? '', (o['a'] as Map?)?.cast<String, dynamic>());
    } on FormatException {
      // не JSON
    }
    return SecretPayload(plain);
  }

  String encode() => jsonEncode({'v': 2, 't': text, 'a': file});

  /// Влезает ли в сообщение: сервер обрезает шифротекст до 8192 знаков base64, и обрезанное уже не расшифровать.
  /// Это 6144 байта, из них 16 — метка подлинности.
  bool get fits => utf8.encode(encode()).length <= 6144 - 16;
}

/// Код, выданный этим устройством и ещё не введённый собеседником.
class SecretGrant {
  SecretGrant(this.code, this.lookup, this.secret);

  final String code, lookup;
  final Uint8List secret;
}

/// Собеседник ввёл код: это устройство ждёт подтверждения.
class SecretRedeemed {
  const SecretRedeemed({required this.chatId, required this.requestId, required this.publicKey, this.label, this.platform, this.ip});

  final int chatId, requestId;
  final String publicKey;
  final String? label, platform, ip;
}

class _Access {
  _Access(this.requestId, this.privateKey, this.pkcs8, this.secret, this.expiresAt);

  final int requestId, expiresAt;
  final EcdhPrivateKey privateKey;
  final String pkcs8;
  final Uint8List? secret;
  Timer? timer;
  var busy = false;
}

class SecretChats extends ChangeNotifier {
  SecretChats({
    required this.store,
    required this.request,
    required this.deviceId,
    required this.deviceLabel,
    required this.notice,
    this.token,
    this.onGranted,
    this.pollEvery = const Duration(seconds: 4),
    this.log,
  });

  final SecretStore store;
  final SecretRequest request;
  /// Зашифрованные файлы сервер отдаёт только участникам чата, поэтому нужен вход.
  final String? Function()? token;
  final Future<String> Function() deviceId;
  final String deviceLabel;
  final void Function(String text) notice;
  /// Это устройство только что получило ключ чата.
  final void Function(int chatId)? onGranted;
  final Duration pollEvery;
  final void Function(String message)? log;

  /// Сервер пускает подтверждать устройства только настольное приложение и узнаёт его по этому слову.
  static const _platform = 'electron';

  var _keys = <int, String>{};
  var _hidden = <int>{};
  final _access = <int, _Access>{};
  final grants = <int, SecretGrant>{};
  // Расшифрованное — только в памяти: по шифротексту (у каждого сообщения свой вектор) и по номеру сообщения
  final _plain = <String, SecretPayload>{};
  final _byId = <int, SecretPayload>{};
  final _bad = <String>{};
  final _busy = <String>{};
  final _files = <String, Future<Uint8List?>>{};
  final _sizes = <String, int>{};

  String? _name;
  Future<void>? _loading;
  Future<void> _saving = Future<void>.value();
  var _blank = true;
  var _epoch = 0;
  var _disposed = false;

  /// Ключи читаются раз за вход.
  Future<void> open(int userId) {
    final name = 'secret_keys_$userId';
    if (_name != name) {
      close();
      _name = name;
    }
    return _loading ??= _load();
  }

  Future<void> _load() async {
    final epoch = _epoch;
    final saved = _decode(await store.read(_name!));
    if (epoch != _epoch) return;
    _blank = saved == null;
    if (saved == null) return;
    _merge(saved);
    final pending = saved['pending'];
    if (pending is Map) {
      for (final e in pending.entries) {
        final p = e.value;
        final chatId = int.tryParse('${e.key}');
        if (chatId == null || p is! Map || (p['expiresAt'] as num? ?? 0) < DateTime.now().millisecondsSinceEpoch) continue;
        try {
          final pkcs8 = p['pkcs8'] as String;
          final secret = p['secret'] is String ? base64Decode(p['secret'] as String) : null;
          final access = _Access((p['requestId'] as num).toInt(), await importSecretPrivate(pkcs8), pkcs8, secret, (p['expiresAt'] as num).toInt());
          if (epoch != _epoch) return;
          _watch(chatId, access);
        } catch (e) {
          log?.call('ОШИБКА · Секретные чаты: Незавершённый запрос доступа не читается: $e');
        }
      }
    }
    _changed();
  }

  Map<String, dynamic>? _decode(String? json) {
    if (json == null) return null;
    try {
      final value = jsonDecode(json);
      return value is Map<String, dynamic> ? value : null;
    } on FormatException {
      return null;
    }
  }

  void _merge(Map<String, dynamic> saved) {
    final keys = saved['keys'];
    if (keys is Map) {
      for (final e in keys.entries) {
        final id = int.tryParse('${e.key}');
        if (id != null && e.value is String) _keys.putIfAbsent(id, () => e.value as String);
      }
    }
    final hidden = saved['hidden'];
    if (hidden is List) _hidden.addAll(hidden.whereType<num>().map((n) => n.toInt()));
  }

  Future<void> _persist() {
    final name = _name;
    if (name == null) return Future<void>.value();
    return _saving = _saving.then((_) async {
      // Файл при запуске не прочитался (ключ системы был недоступен) — не затираем то, что в нём лежит
      if (_blank) {
        final again = _decode(await store.read(name));
        if (again != null) _merge(again);
        _blank = false;
      }
      await store.write(
          name,
          jsonEncode({
            'keys': {for (final e in _keys.entries) '${e.key}': e.value},
            'hidden': [..._hidden],
            'pending': {
              for (final e in _access.entries)
                '${e.key}': {
                  if (e.value.secret != null) 'secret': base64Encode(e.value.secret!),
                  'requestId': e.value.requestId,
                  'pkcs8': e.value.pkcs8,
                  'expiresAt': e.value.expiresAt,
                },
            },
          }));
    }).catchError((Object e) => log?.call('ОШИБКА · Секретные чаты: Не удалось сохранить ключи: $e'));
  }

  bool unlocked(int chatId) => _keys.containsKey(chatId);
  bool waiting(int chatId) => _access.containsKey(chatId);
  /// Удалён на этом компьютере: не показывается, пока не придёт новое сообщение.
  bool hidden(int chatId) => _hidden.contains(chatId);

  void reveal(int chatId) {
    if (!_hidden.remove(chatId)) return;
    unawaited(_persist());
    _changed();
  }

  // ── Расшифровка и шифрование ──

  /// Расшифрованное, если уже готово; иначе расшифровка запускается и по окончании придёт уведомление.
  SecretPayload? peek(int chatId, {required String cipher, required String? iv, int? id}) {
    final ready = _plain[cipher];
    if (ready != null) {
      if (id != null && id > 0) _byId[id] = ready;
      return ready;
    }
    final key = _keys[chatId];
    if (key == null || iv == null || cipher.isEmpty || _bad.contains(cipher) || !_busy.add(cipher)) return null;
    final epoch = _epoch;
    unawaited(decryptSecretText(key, cipher, iv).then((plain) {
      _busy.remove(cipher);
      if (epoch != _epoch || !_keys.containsKey(chatId)) return;
      if (plain == null) {
        _bad.add(cipher);
        return;
      }
      final payload = _plain[cipher] = SecretPayload.parse(plain);
      if (id != null && id > 0) _byId[id] = payload;
      _changed();
    }));
    return null;
  }

  SecretPayload? byId(int id) => _byId[id];

  /// Зашифровать перед отправкой; null — у этого устройства нет ключа.
  Future<({String text, String iv})?> seal(int chatId, SecretPayload payload) async {
    final key = _keys[chatId];
    if (key == null) return null;
    final sealed = await encryptSecretText(key, payload.encode());
    _plain[sealed.text] = payload;
    return sealed;
  }

  Future<({Uint8List data, String fiv})?> sealFile(int chatId, Uint8List bytes) async {
    final key = _keys[chatId];
    return key == null ? null : encryptSecretFile(key, bytes);
  }

  Future<Uint8List?> openFile(int chatId, Uint8List bytes, String fiv) async {
    final key = _keys[chatId];
    return key == null ? null : decryptSecretFile(key, bytes, fiv);
  }

  /// Сколько расшифрованного держать в памяти; на диск оно не пишется.
  static const filesInMemory = 128 * 1024 * 1024;

  /// Скачать и расшифровать вложение; расшифрованное остаётся в памяти, пока не вытеснят более свежие.
  Future<Uint8List?> attachment(int chatId, Uri url, String fiv) {
    final key = '$url';
    final kept = _files.remove(key);
    if (kept != null) return _files[key] = kept; // в конец очереди: открыт только что
    return _files[key] = _fetch(chatId, url, fiv).then((bytes) {
      if (bytes == null) {
        _files.remove(key);
      } else {
        keep(key, bytes.length);
      }
      return bytes;
    });
  }

  /// Учесть размер расшифрованного и выбросить самое давнее сверх предела.
  @visibleForTesting
  void keep(String key, int length) {
    _sizes[key] = length;
    var total = _sizes.entries.where((e) => _files.containsKey(e.key)).fold(0, (n, e) => n + e.value);
    for (final old in [..._files.keys]) {
      if (total <= filesInMemory) break;
      if (old == key || !_sizes.containsKey(old)) continue;
      _files.remove(old);
      total -= _sizes.remove(old)!;
    }
  }

  Future<Uint8List?> _fetch(int chatId, Uri url, String fiv) async {
    try {
      final response = await http.get(url, headers: {'Authorization': 'Bearer ${token?.call() ?? ''}'}).timeout(const Duration(seconds: 60));
      return response.statusCode == 200 ? await openFile(chatId, response.bodyBytes, fiv) : null;
    } catch (e) {
      log?.call('ОШИБКА · Секретные чаты: Вложение не загрузилось: $e');
      return null;
    }
  }

  // ── Создание и удаление ──

  Future<({int? chatId, String? error})> create(int userId) async {
    await _loading;
    final device = await deviceId();
    final r = await request('POST', '/chats/secret', {'user_id': userId, 'device_id': device, 'device_label': deviceLabel, 'platform': _platform});
    final id = (r.map['id'] as num?)?.toInt();
    if (id == null) return (chatId: null, error: r.error ?? 'Не удалось создать секретный чат');
    _hidden.remove(id);
    if (flag(r.map['created'])) {
      _keys[id] = newSecretKey();
      await _persist();
      // Ключ должен лежать на диске: иначе после перезапуска чат останется без него навсегда
      final saved = _decode(await store.read(_name!));
      if ((saved?['keys'] as Map?)?['$id'] != _keys[id]) {
        _keys.remove(id);
        await request('DELETE', '/chats/$id?device_id=${Uri.encodeQueryComponent(device)}');
        return (chatId: null, error: 'Не удалось сохранить ключ — чат не создан');
      }
    }
    _changed();
    return (chatId: id, error: null);
  }

  /// «Удалить чат на этом устройстве»: ключ стирается, вернуть доступ можно только через собеседника.
  Future<void> forget(int chatId) async {
    final device = await deviceId();
    await request('DELETE', '/chats/$chatId?device_id=${Uri.encodeQueryComponent(device)}');
    _keys.remove(chatId);
    _stop(chatId);
    grants.remove(chatId);
    _plain.clear();
    _byId.clear();
    _files.clear();
    _sizes.clear();
    _hidden.add(chatId);
    await _persist();
    _changed();
  }

  // ── Подключение устройств ──

  /// Устройство с ключом придумывает код для собеседника. Возвращает текст ошибки или null.
  Future<String?> grant(int chatId) async {
    final code = newSecretCode();
    final keys = await secretCodeKeys(chatId, code);
    final r = await request('POST', '/secret/$chatId/grants', {'device_id': await deviceId(), 'platform': _platform, 'code_lookup': keys.lookup});
    // Ответ без v: 2 — сервер старый и придумал код сам; такой код не показываем
    if (r.map['v'] != 2) return r.error ?? (r.map['code'] != null ? 'Обновите сервер: он не поддерживает защищённую выдачу доступа' : 'Не удалось создать код');
    grants[chatId] = SecretGrant(code, keys.lookup, keys.secret);
    notifyListeners();
    return null;
  }

  /// Ввести код, названный собеседником. Возвращает текст ошибки или null.
  Future<String?> redeem(int chatId, String input) async {
    final code = input.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (code.isEmpty) return null;
    final ephemeral = await secretEphemeral();
    final keys = code.length == secretCodeLength ? await secretCodeKeys(chatId, code) : null; // код нового образца сам не уходит
    final r = await request('POST', '/secret/$chatId/grants/redeem', {
      if (keys != null) 'code_lookup': keys.lookup else 'code': code,
      'device_id': await deviceId(),
      'device_label': deviceLabel,
      'platform': _platform,
      'ephemeral_pubkey': ephemeral.publicKey,
    });
    final requestId = (r.map['request_id'] as num?)?.toInt();
    if (requestId == null) return r.error ?? 'Не удалось расшифровать чат';
    _stop(chatId);
    _watch(chatId, _Access(requestId, ephemeral.privateKey, await exportSecretPrivate(ephemeral.privateKey), keys?.secret, DateTime.now().millisecondsSinceEpoch + 600000));
    await _persist();
    _changed();
    return null;
  }

  void _watch(int chatId, _Access access) {
    _access[chatId] = access;
    access.timer = Timer.periodic(pollEvery, (_) => unawaited(poll(chatId)));
  }

  void _stop(int chatId) => _access.remove(chatId)?.timer?.cancel();

  Future<void> cancelRequest(int chatId) async {
    _stop(chatId);
    await _persist();
    _changed();
  }

  /// Подтвердил ли собеседник. Зовётся по таймеру и по событию secret_key_ready.
  Future<void> poll(int chatId) async {
    final access = _access[chatId];
    if (access == null || access.busy) return;
    access.busy = true;
    final epoch = _epoch;
    final r = await request('GET', '/secret/$chatId/requests/${access.requestId}');
    access.busy = false;
    if (epoch != _epoch || _access[chatId] != access || r.map['status'] != 'approved') return;
    access.timer?.cancel();
    try {
      final wrap = await secretWrapKey(access.privateKey, r.map['approver_ephemeral_pubkey'] as String, access.secret, chatId);
      _keys[chatId] = await unwrapSecretKey(wrap, r.map['wrapped_secret'] as String);
      _access.remove(chatId);
      _bad.clear();
      await _persist();
      await request('POST', '/secret/$chatId/requests/${access.requestId}/complete');
      notice('Секретный чат расшифрован на этом устройстве');
      onGranted?.call(chatId);
    } catch (e) {
      log?.call('ОШИБКА · Секретные чаты: Не удалось расшифровать ключ чата: $e');
      _access.remove(chatId);
      await _persist();
      notice('Не удалось расшифровать ключ — введите код заново');
    }
    _changed();
  }

  /// Передать ключ чата устройству собеседника. Возвращает текст ошибки или null.
  Future<String?> approve(SecretRedeemed redeemed) async {
    final chatKey = _keys[redeemed.chatId];
    if (chatKey == null) return 'Чат не расшифрован на этом устройстве';
    final grant = grants[redeemed.chatId];
    if (grant == null) return 'Код устарел — создайте новый';
    final ephemeral = await secretEphemeral();
    final wrap = await secretWrapKey(ephemeral.privateKey, redeemed.publicKey, grant.secret, redeemed.chatId);
    final r = await request('POST', '/secret/${redeemed.chatId}/requests/${redeemed.requestId}/approve', {
      'code_lookup': grant.lookup,
      'approver_device_id': await deviceId(),
      'approver_ephemeral_pubkey': ephemeral.publicKey,
      'wrapped_secret': await wrapSecretKey(wrap, chatKey),
      'platform': _platform,
    });
    grants.remove(redeemed.chatId);
    return flag(r.map['ok']) ? null : r.error ?? 'Не удалось подтвердить устройство';
  }

  Future<({List<Map<String, dynamic>> rows, String? error})> devices(int chatId) async {
    final r = await request('GET', '/secret/$chatId/devices');
    final data = r.data;
    if (data is! List) return (rows: const <Map<String, dynamic>>[], error: r.error ?? 'Не удалось загрузить устройства');
    return (rows: data.cast<Map<String, dynamic>>(), error: null);
  }

  /// События сервера. Возвращает запрос на подтверждение, если его нужно показать.
  SecretRedeemed? onEvent(Map<String, dynamic> event) {
    final chatId = (event['chat_id'] as num?)?.toInt();
    if (chatId == null) return null;
    if (event['type'] == 'secret_key_ready') unawaited(poll(chatId));
    if (event['type'] != 'secret_grant_redeemed') return null;
    if (!grants.containsKey(chatId)) {
      notice('Собеседник ввёл код, но он создан в другом сеансе — создайте новый');
      return null;
    }
    return SecretRedeemed(
      chatId: chatId,
      requestId: (event['request_id'] as num).toInt(),
      publicKey: event['ephemeral_pubkey'] as String,
      label: event['device_label'] as String?,
      platform: event['platform'] as String?,
      ip: event['ip'] as String?,
    );
  }

  /// Выход: из памяти уходит всё, файл ключей остаётся — как у нынешнего клиента.
  void close() {
    _epoch++;
    for (final a in _access.values) {
      a.timer?.cancel();
    }
    _access.clear();
    grants.clear();
    _keys = {};
    _hidden = {};
    _plain.clear();
    _byId.clear();
    _files.clear();
    _sizes.clear();
    _bad.clear();
    _busy.clear();
    _name = null;
    _loading = null;
    _blank = true;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    close();
    super.dispose();
  }
}
