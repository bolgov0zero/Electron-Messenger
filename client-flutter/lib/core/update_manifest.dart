// Подписанное описание релиза (update.json + update.json.sig): его подписывает GitHub при выпуске
// (scripts/sign-release.mjs), а сервер только передаёт. Приложение верит подписи, а не серверу.
import 'dart:convert';

import 'package:webcrypto/webcrypto.dart';

/// Открытый ключ подписи (SPKI, base64) — тот же, что scripts/update-key.pub; это проверяет тест.
const updatePublicKey =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEvyJzJPu3jpI3bl1eiybMiwhL+NR8'
    'ygx9pgGBB9tQKCCr/rXi1qituDs1ssIbehRJBCitBsKXRRGPQBJQEGbtMQ==';

/// Имя системы в описании релиза и на сервере.
typedef SignedFile = ({String name, int size, String sha256});

class SignedRelease {
  const SignedRelease._(this.version, this.channel, this.files, this.manifest, this.signature);

  final String version, channel;
  final Map<String, SignedFile> files;
  /// Описание и подпись как пришли: их же проверяет служба обновления Windows.
  final String manifest, signature;

  /// Бросает [FormatException], если подпись не наша или в описании не то.
  static Future<SignedRelease> verify(Object? manifest, Object? signature, {String publicKey = updatePublicKey}) async {
    const bad = FormatException('Подпись обновления не прошла проверку');
    if (manifest is! String || signature is! String || manifest.length > 64 * 1024) throw bad;
    final key = await EcdsaPublicKey.importSpkiKey(base64.decode(publicKey), EllipticCurve.p256);
    if (!await key.verifyBytes(base64.decode(signature.trim()), utf8.encode(manifest), Hash.sha256)) throw bad;
    final data = jsonDecode(manifest);
    if (data is! Map || data['product'] != 'electron-desktop') throw bad;
    final version = data['version'], channel = data['channel'], files = data['files'];
    if (version is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) || (channel != 'stable' && channel != 'beta') || files is! Map) throw bad;
    return SignedRelease._(version, channel as String, {
      for (final MapEntry(:key, :value) in files.entries)
        if (value case {'name': final String name, 'size': final int size, 'sha256': final String sha})
          if (RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) '$key': (name: name, size: size, sha256: sha),
    }, manifest, signature.trim());
  }
}
