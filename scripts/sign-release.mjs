#!/usr/bin/env node
// Подпись релиза приложения: по установщикам из папки пишет update.json и update.json.sig.
// Запускает GitHub (.github/workflows/sign-release.yml):
//   UPDATE_SIGN_KEY=… UPDATE_SIGN_PASSWORD=… node scripts/sign-release.mjs <папка> <тег> <prerelease: true|false> [открытый ключ]
//
// Подписывается весь update.json: версия, канал, имена, размеры и суммы файлов. Поэтому старый установщик
// нельзя выдать за новый, а бету — за стабильную. Его читают сервер (server/src/updates.js), приложение
// (client-flutter/lib/core/update_manifest.dart) и служба Windows (client-flutter/updater/src/manifest.rs).
// Подпись — ECDSA P-256 с SHA-256, 64 байта r‖s в base64.
import { createHash, createPrivateKey, createPublicKey, sign, verify } from 'node:crypto';
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const PRODUCT = 'electron-desktop';
const SYSTEMS = { win32: '.exe', darwin: '.dmg', linux: '.deb' };
const stop = message => { console.error(message); process.exit(1); };

const [dir, tag, prerelease, publicKeyFile] = process.argv.slice(2);
if (!dir || !tag || !['true', 'false'].includes(prerelease)) stop('Нужно: <папка> <тег> <true|false> [открытый ключ]');

// стабильный релиз — тег c4.3.0, бета — pre-release с тегом b4.3.0; остальное не подписываем
const found = /^([cb])(\d+\.\d+\.\d+)$/.exec(tag);
if (!found || (found[1] === 'b') !== (prerelease === 'true')) stop(`Тег ${tag} не похож на релиз приложения`);
const version = found[2], channel = found[1] === 'b' ? 'beta' : 'stable';

const files = {};
for (const [system, suffix] of Object.entries(SYSTEMS)) {
  const names = readdirSync(dir).filter(n => n.toLowerCase().endsWith(suffix));
  if (names.length > 1) stop(`Несколько файлов ${suffix}: ${names.join(', ')}`);
  if (!names.length) continue;
  const name = names[0];
  if (!/^[A-Za-z0-9._-]+$/.test(name) || !name.includes(version)) stop(`Имя файла ${name} не подходит к версии ${version}`);
  const data = readFileSync(join(dir, name));
  files[system] = { name, size: data.length, sha256: createHash('sha256').update(data).digest('hex') };
}
if (!Object.keys(files).length) stop('В релизе нет установщиков');

const { UPDATE_SIGN_KEY: pem, UPDATE_SIGN_PASSWORD: passphrase } = process.env;
if (!pem || !passphrase) stop('Нет ключа подписи: секреты UPDATE_SIGN_KEY и UPDATE_SIGN_PASSWORD');
let key;
try { key = createPrivateKey({ key: pem, passphrase }); } catch { stop('Ключ подписи не открывается'); }

const manifest = Buffer.from(JSON.stringify({ product: PRODUCT, version, channel, files }, null, 1) + '\n');
const signature = sign('sha256', manifest, { key, dsaEncoding: 'ieee-p1363' });

// Подпись проверяется тем ключом, что вшит в приложения: чужой секрет остановит выпуск здесь, а не у людей
if (publicKeyFile) {
  const expected = createPublicKey(readFileSync(publicKeyFile));
  if (!verify('sha256', manifest, { key: expected, dsaEncoding: 'ieee-p1363' }, signature)) stop('Ключ в секретах не тот, что вшит в приложения');
}

writeFileSync(join(dir, 'update.json'), manifest);
writeFileSync(join(dir, 'update.json.sig'), signature.toString('base64') + '\n');
console.log(`Подписана ${version} (${channel}): ${Object.values(files).map(f => f.name).join(', ')}`);
