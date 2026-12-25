// Обновление через службу Windows (client/updater): при установке «для всех» служба ставит новую версию без запроса UAC.
// Клиент только запускает службу и читает ход из её файла состояния: что ставить, служба решает сама.
const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const SERVICE = 'ElectronUpdater';
const DIR = path.join(process.env.ProgramW6432 || process.env.ProgramFiles || 'C:\\Program Files', 'Electron Updater');
const SC = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'sc.exe');
const ALREADY_RUNNING = 1056;

const sleep = ms => new Promise(r => setTimeout(r, ms));

function readText(file) {
  const buf = fs.readFileSync(file);
  const text = buf[0] === 0xFF && buf[1] === 0xFE ? buf.toString('utf16le', 2) : buf.toString('utf8');
  return text.replace(/\0/g, '').trim();
}

function readStatus() {
  try { return JSON.parse(fs.readFileSync(path.join(DIR, 'status.json'), 'utf8')); } catch { return null; }
}

// Служба поставлена именно для этой копии клиента
function available() {
  if (process.platform !== 'win32') return false;
  try {
    const same = p => path.resolve(p).toLowerCase();
    return same(readText(path.join(DIR, 'app-dir.txt'))) === same(path.dirname(process.execPath));
  } catch { return false; }
}

function start() {
  return new Promise((resolve, reject) => {
    execFile(SC, ['start', SERVICE], { windowsHide: true }, err => {
      if (!err) return resolve({ running: false });
      if (err.code === ALREADY_RUNNING) return resolve({ running: true });
      reject(new Error(`служба обновления не запустилась (код ${err.code})`));
    });
  });
}

// Возвращается, когда установка закончена (обычно раньше этого служба закрывает клиент).
// У ошибки, случившейся уже после начала установки, стоит признак installing.
async function update({ onProgress, onInstalling }) {
  const previousRun = readStatus()?.run;
  const { running } = await start();
  let installing = false;
  let changedAt = Date.now();
  let last = '';
  const fail = message => Object.assign(new Error(message), { installing });
  for (;;) {
    await sleep(500);
    const s = readStatus();
    const fresh = s && (running || s.run !== previousRun);
    const mark = fresh ? `${s.state}:${s.percent}` : '';
    if (mark !== last) { last = mark; changedAt = Date.now(); }
    if (Date.now() - changedAt > (fresh ? 10 * 60 * 1000 : 30 * 1000)) throw fail('служба обновления не отвечает');
    if (!fresh) continue;
    if (s.state === 'downloading') onProgress?.(s.percent);
    else if (s.state === 'installing') {
      if (!installing) { installing = true; onInstalling?.(); }
    } else if (s.state === 'done') return;
    else if (s.state === 'uptodate') throw fail('служба считает установленную версию последней');
    else if (s.state === 'error') throw fail(s.error || 'ошибка службы обновления');
  }
}

module.exports = { available, update };
