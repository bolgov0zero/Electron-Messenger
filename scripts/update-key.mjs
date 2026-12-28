#!/usr/bin/env node
// Ключ подписи обновлений приложения (ECDSA P-256). Запускается один раз, человеком, в своём терминале:
//   node scripts/update-key.mjs
// Спрашивает пароль, создаёт ключ, сохраняет зашифрованную копию в ~/Electron-update-key/,
// кладёт ключ и пароль в секреты GitHub (UPDATE_SIGN_KEY, UPDATE_SIGN_PASSWORD) и пишет открытый ключ
// в scripts/update-key.pub. Секретная часть не печатается и на диск открытой не попадает.
// Повторный запуск ничего не заменяет: прежний ключ уже может быть вшит в выпущенные приложения.
//
// Проверка без GitHub: DRY_RUN=1 UPDATE_KEY_DIR=<папка> UPDATE_KEY_PASSWORD=<пробный> node scripts/update-key.mjs
import { execFileSync } from 'node:child_process';
import { createPrivateKey, createPublicKey, generateKeyPairSync, sign, verify } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = 'bolgov0zero/Electron-Messenger';
const DRY = process.env.DRY_RUN === '1';
const DIR = (DRY && process.env.UPDATE_KEY_DIR) || join(homedir(), 'Electron-update-key');
const COPY = join(DIR, 'update-signing-key.pem');
const PUB = DRY ? join(DIR, 'update-key.pub') : join(dirname(fileURLToPath(import.meta.url)), 'update-key.pub');
const MIN = 10;

const stop = message => { console.error(`\n${message}`); process.exit(1); };

function secretNames() {
  if (DRY) return [];
  try {
    return JSON.parse(execFileSync('gh', ['secret', 'list', '--repo', REPO, '--json', 'name'], { encoding: 'utf8' })).map(s => s.name);
  } catch {
    return stop('Не получилось прочитать секреты репозитория. Проверьте вход: gh auth status');
  }
}

// Значение уходит в gh через стандартный ввод: в аргументах его увидели бы другие программы
function setSecret(name, value) {
  if (DRY) return console.log(`  (проба) секрет ${name} не отправлялся`);
  execFileSync('gh', ['secret', 'set', name, '--repo', REPO], { input: value, stdio: ['pipe', 'inherit', 'inherit'] });
}

// Ввод без отображения на экране
function ask(prompt) {
  if (DRY && process.env.UPDATE_KEY_PASSWORD) return Promise.resolve(process.env.UPDATE_KEY_PASSWORD);
  if (!process.stdin.isTTY) stop('Запустите скрипт в обычном терминале: пароль вводится с клавиатуры.');
  return new Promise(resolve => {
    process.stdout.write(prompt);
    process.stdin.setRawMode(true);
    process.stdin.setEncoding('utf8');
    process.stdin.resume();
    let value = '';
    const onData = chunk => {
      for (const ch of chunk) {
        if (ch === '\u0003') { process.stdout.write('\n'); process.exit(130); }
        if (ch === '\r' || ch === '\n') {
          process.stdin.off('data', onData);
          process.stdin.setRawMode(false);
          process.stdin.pause();
          process.stdout.write('\n');
          return resolve(value);
        }
        if (ch === '\u007f' || ch === '\b') value = value.slice(0, -1);
        else if (ch >= ' ') value += ch;
      }
    };
    process.stdin.on('data', onData);
  });
}

async function main() {
  const onGitHub = secretNames().includes('UPDATE_SIGN_KEY');
  if (onGitHub && existsSync(PUB)) stop(`Ключ уже создан: он в секретах GitHub, открытая часть — ${PUB}. Ничего не меняю.`);
  if (onGitHub && !existsSync(COPY)) stop('В секретах GitHub уже есть ключ подписи, а копии на этом компьютере нет. Заменять его не буду.');

  let pem, password;
  if (existsSync(COPY)) {
    // прошлый запуск сохранил копию, но не довёл дело до конца
    console.log(`Нашёл сохранённый ключ ${COPY}, отправляю его.`);
    pem = readFileSync(COPY, 'utf8');
    password = await ask('Пароль этого ключа: ');
    try { createPrivateKey({ key: pem, passphrase: password }); } catch { stop('Пароль не подошёл.'); }
  } else {
    console.log(`Придумайте пароль для ключа, не короче ${MIN} знаков, и запишите его в менеджер паролей.`);
    console.log('При вводе он не отображается.\n');
    password = await ask('Пароль: ');
    if (password.length < MIN) stop(`Пароль короче ${MIN} знаков.`);
    if (password !== await ask('Ещё раз: ')) stop('Пароли не совпали.');
    pem = generateKeyPairSync('ec', {
      namedCurve: 'prime256v1',
      publicKeyEncoding: { type: 'spki', format: 'pem' },
      privateKeyEncoding: { type: 'pkcs8', format: 'pem', cipher: 'aes-256-cbc', passphrase: password },
    }).privateKey;
    mkdirSync(DIR, { recursive: true, mode: 0o700 });
    // копия — раньше отправки: если GitHub не ответит, ключ не потеряется; wx — чужой файл не затираем
    writeFileSync(COPY, pem, { mode: 0o600, flag: 'wx' });
  }

  const privateKey = createPrivateKey({ key: pem, passphrase: password });
  const publicKey = createPublicKey(privateKey);
  const probe = Buffer.from('electron-update');
  if (!verify('sha256', probe, publicKey, sign('sha256', probe, privateKey))) stop('Ключ не прошёл самопроверку.');

  setSecret('UPDATE_SIGN_PASSWORD', password);
  setSecret('UPDATE_SIGN_KEY', pem);
  writeFileSync(PUB, publicKey.export({ type: 'spki', format: 'pem' }));

  console.log('\nГотово.');
  console.log(`  Ваша копия ключа:  ${COPY}`);
  console.log(`  Открытая часть:    ${PUB}`);
  console.log('Сохраните копию ключа и пароль ещё где-нибудь вне этого компьютера.');
}

main().catch(e => stop(`Не получилось: ${e.message.split('\n')[0]}`));
