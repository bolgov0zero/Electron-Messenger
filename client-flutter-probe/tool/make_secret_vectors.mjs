// Тестовые примеры шифрования секретных чатов для проверки нового клиента.
// Функции не переписаны, а берутся из client/src/app.js как есть: так примеры совпадают с тем, что делает нынешний клиент.
// Все ключи, коды и тексты здесь выдуманные. Запуск: node client-flutter-probe/tool/make_secret_vectors.mjs
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { webcrypto } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import vm from 'node:vm';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const app = readFileSync(join(root, 'client/src/app.js'), 'utf8');

function cut(from, to) {
  const a = app.indexOf(from), b = app.indexOf(to, a);
  if (a < 0 || b < 0) throw new Error(`В app.js не найден кусок «${from}» … «${to}»: проверьте, не переписаны ли функции`);
  return app.slice(a, b);
}

// Крипто-функции лежат подряд; разбор расшифрованного текста — отдельно, после заглушки
const source = [
  cut('const SC_ECDH', 'async function scEnsureDeviceId'),
  cut('function scImportAesKey', 'async function scSetChatKey'),
  cut('async function scGenerateChatKeyB64', '// Заглушка вместо текста'),
  cut('function scParsePayload', 'const _scInflight'),
].join('\n');

const api = vm.runInNewContext(
  `${source}\n({ scB64, scUnB64, scImportAesKey, scGenerateChatKeyB64, scEncryptText, scDecryptText, scCodeKeys, scGenEphemeral, scDeriveWrapKey, scWrapChatKey, scUnwrapChatKey, scParsePayload, SC_CODE_LEN, SC_ALPHABET })`,
  { crypto: webcrypto, TextEncoder, TextDecoder, btoa, atob, Uint8Array },
);
const { subtle } = webcrypto;
const b64 = api.scB64;

const chatId = 4217;
const code = 'K7M2QX9HDF';
const chatKey = await api.scGenerateChatKeyB64();
const aes = await api.scImportAesKey(chatKey);

const messages = [];
for (const [name, plain] of [
  ['текст', JSON.stringify({ v: 2, t: 'Привет! Проверка шифрования 👍 **жирный**', a: null })],
  ['с вложением', JSON.stringify({ v: 2, t: '', a: { n: 'отчёт за декабрь.pdf', m: 'application/pdf', s: 48213 } })],
  ['старое сообщение без обёртки', 'Просто текст без JSON'],
]) {
  const enc = await api.scEncryptText(aes, plain);
  messages.push({ name, plain, ...enc, parsed: api.scParsePayload(plain) });
}

const fileBytes = new Uint8Array(1024).map((_, i) => (i * 31 + 7) % 256);
const fiv = webcrypto.getRandomValues(new Uint8Array(12));
const file = { plain: b64(fileBytes), fiv: b64(fiv), cipher: b64(await subtle.encrypt({ name: 'AES-GCM', iv: fiv }, aes, fileBytes)) };

const codeKeys = await api.scCodeKeys(chatId, code);

// requester — новое устройство, approver — устройство, выдающее доступ
const requester = await api.scGenEphemeral();
const approver = await api.scGenEphemeral();
const requesterPkcs8 = b64(await subtle.exportKey('pkcs8', requester.privateKey));
const approverPkcs8 = b64(await subtle.exportKey('pkcs8', approver.privateKey));

const grants = [];
for (const [name, secret] of [['код из 10 знаков', codeKeys.secret], ['старый код из 8 знаков', null]]) {
  const wrapKey = await api.scDeriveWrapKey(approver.privateKey, requester.pubB64, secret, chatId);
  const wrapped = await api.scWrapChatKey(wrapKey, chatKey);
  // Проверка самих примеров: новое устройство обязано получить тот же ключ чата
  const back = await api.scUnwrapChatKey(await api.scDeriveWrapKey(requester.privateKey, approver.pubB64, secret, chatId), wrapped);
  if (back !== chatKey) throw new Error(`Пример «${name}» не расшифровался обратно`);
  grants.push({ name, secret: secret ? b64(secret) : null, wrapped });
}

const out = {
  note: 'Сделано tool/make_secret_vectors.mjs из client/src/app.js. Данные выдуманные.',
  chatId, code, codeAlphabet: api.SC_ALPHABET, codeLength: api.SC_CODE_LEN, chatKey,
  messages,
  file,
  codeKeys: { lookup: codeKeys.lookup, secret: b64(codeKeys.secret) },
  ecdh: {
    requester: { pkcs8: requesterPkcs8, spki: requester.pubB64 },
    approver: { pkcs8: approverPkcs8, spki: approver.pubB64 },
  },
  grants,
};

const dir = join(root, 'client-flutter-probe/test/vectors');
mkdirSync(dir, { recursive: true });
writeFileSync(join(dir, 'secret.json'), JSON.stringify(out, null, 2) + '\n');
console.log(`Готово: сообщений ${messages.length}, файл 1, выдач доступа ${grants.length}`);
