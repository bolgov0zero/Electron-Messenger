const shareFrame = require('./shareframe');
const { app, BrowserWindow, WebContentsView, Tray, Menu, nativeImage, nativeTheme, Notification, ipcMain, net, safeStorage, screen, session, shell } = require('electron');

if (process.platform === 'linux') {
  // Полностью отключаем все подсистемы sandbox: на некоторых конфигурациях
  // (Ubuntu 24.04+, VM/proxmox с ужесточёнными namespace-политиками) без этого
  // renderer-процесс падает с ошибкой "No such process" при доступе к /dev/shm.
  // Приложение подключается только к своему серверу и локальным ресурсам —
  // sandbox-защита от недоверенного веб-контента здесь избыточна.
  app.commandLine.appendSwitch('no-sandbox');
  app.commandLine.appendSwitch('gtk-version', '3');   // значок в трее использует GTK 3, смешивать с GTK 4 нельзя
  app.commandLine.appendSwitch('disable-gpu-sandbox');
  app.commandLine.appendSwitch('disable-setuid-sandbox');
  app.commandLine.appendSwitch('disable-namespace-sandbox');
}
const path = require('path');
const fs = require('fs');
const crypto = require('crypto');
const os = require('os');
const winUpdater = require('./winupdater');
const { pathToFileURL } = require('url');

// ── ВНЕШНИЕ ССЫЛКИ ──
// Ссылки из сообщений открываем в системном браузере. Раньше Electron по умолчанию создавал для них
// маленькое окно приложения: без адресной строки и без запроса о сертификате, поэтому страница с
// самоподписанным сертификатом (внутренние сервисы) оставалась пустым белым окном. Окна самого
// приложения (запись, просмотр вложений) грузят только файлы приложения: на внешний адрес они не уходят.
// Открываем только http и https: другие схемы запускают чужие программы, их не пропускаем.
// Метка: EXTERNAL-LINKS-BEGIN
const isWebUrl = u => { try { const p = new URL(u).protocol; return p === 'http:' || p === 'https:'; } catch { return false; } };
app.on('web-contents-created', (_, wc) => {
  wc.setWindowOpenHandler(({ url }) => {
    if (isWebUrl(url)) shell.openExternal(url).catch(() => {});
    return { action: 'deny' };
  });
  wc.on('will-navigate', (e, url) => {
    if (!isWebUrl(url)) return;
    e.preventDefault();
    shell.openExternal(url).catch(() => {});
  });
});
// Метка: EXTERNAL-LINKS-END

// ── AUTO UPDATE ──
const GITHUB_REPO = 'bolgov0zero/Electron-Messenger';

// Установщик скачивается и ЗАПУСКАЕТСЯ, а адрес приходит из окна приложения.
// Любая инъекция в рендерер иначе означала бы запуск произвольной программы,
// поэтому принимаем только ссылку на релиз своего репозитория по https.
function isTrustedUpdateUrl(url) {
  try {
    const u = new URL(String(url));
    if (u.protocol !== 'https:') return false;
    if (u.hostname !== 'github.com') return false;
    return u.pathname.startsWith(`/${GITHUB_REPO}/releases/download/`);
  } catch { return false; }
}

// Контрольная сумма из поля digest ассета GitHub («sha256:<hex>»), иначе null
function sha256Of(digest) {
  const m = /^sha256:([0-9a-f]{64})$/i.exec(String(digest || ''));
  return m ? m[1].toLowerCase() : null;
}

function sha256File(file) {
  const crypto = require('crypto');
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    fs.createReadStream(file).on('data', d => h.update(d)).on('end', () => resolve(h.digest('hex'))).on('error', reject);
  });
}

function httpsGet(url) {
  return new Promise((resolve, reject) => {
    const req = net.request({ url, redirect: 'follow' });
    req.setHeader('User-Agent', 'Electron');
    let data = '';
    req.on('response', res => {
      res.on('data', c => data += c);
      res.on('end', () => resolve(data));
      res.on('error', reject);
    });
    req.on('error', reject);
    req.end();
  });
}

let _activeUpdateReq = null;
// Адрес и контрольная сумма (SHA-256) последнего найденного обновления: install-update ставит только его
let _pendingUpdate = null;

function downloadFileOnce(url, dest, onProgress) {
  return new Promise((resolve, reject) => {
    const file = fs.createWriteStream(dest);
    const req = net.request({ url, redirect: 'follow' });
    _activeUpdateReq = req;
    req.setHeader('User-Agent', 'Electron');
    let responded = false;
    req.on('response', res => {
      responded = true;
      const total = parseInt(res.headers['content-length'] || '0');
      let received = 0;
      res.on('data', chunk => {
        received += chunk.length;
        file.write(chunk);
        if (total) onProgress?.(Math.round(received / total * 100));
      });
      res.on('end', () => file.end());
      res.on('error', err => { try { file.destroy(); } catch {} reject(err); });
      file.on('finish', resolve);
      file.on('error', err => { try { file.destroy(); } catch {} reject(err); });
    });
    req.on('error', err => { try { file.destroy(); } catch {} reject(err); });
    req.end();
  });
}

// Ретраи для transient-ошибок: GitHub CDN иногда сбрасывает соединение
// (ERR_CONNECTION_RESET, ETIMEDOUT) — раньше это сразу падало в UI.
async function downloadFile(url, dest, onProgress) {
  const maxAttempts = 3;
  let lastErr;
  for (let i = 1; i <= maxAttempts; i++) {
    try {
      onProgress?.(0);
      return await downloadFileOnce(url, dest, onProgress);
    } catch (err) {
      lastErr = err;
      const msg = String(err?.message || err);
      const isTransient = /ECONNRESET|CONNECTION_RESET|ETIMEDOUT|ENETUNREACH|ECONNREFUSED|EAI_AGAIN|socket hang up/i.test(msg);
      if (!isTransient || i === maxAttempts) throw err;
      await new Promise(r => setTimeout(r, 1500 * i));
    }
  }
  throw lastErr;
}

function semverGt(a, b) {
  const n = v => v.split('.').map(Number);
  const [am, an, ap] = n(a), [bm, bn, bp] = n(b);
  return am !== bm ? am > bm : an !== bn ? an > bn : ap > bp;
}

function getAssetPattern() {
  if (process.platform === 'win32') return /\.exe$/i;
  if (process.platform === 'darwin') return /\.dmg$/i;
  return /\.deb$/i;
}

// Запоминает адрес и контрольную сумму установочного файла из последнего релиза GitHub для этой платформы
async function refreshPendingUpdate() {
  const data = JSON.parse(await httpsGet(`https://api.github.com/repos/${GITHUB_REPO}/releases/latest`));
  const asset = data.assets?.find(a => getAssetPattern().test(a.name));
  _pendingUpdate = asset ? { url: asset.browser_download_url, sha256: sha256Of(asset.digest) } : null;
}

ipcMain.handle('check-update', async () => {
  try {
    diag('Обновление: проверяю наличие новой версии');
    const data = JSON.parse(await httpsGet(`https://api.github.com/repos/${GITHUB_REPO}/releases/latest`));
    _pendingUpdate = null;
    if (data.status === '404' || data.message === 'Not Found') return { upToDate: true };
    if (data.message) return { error: data.message };
    const latest = data.tag_name.replace(/^[a-zA-Z]+/, '');
    const current = app.getVersion();
    if (!semverGt(latest, current)) { diag(`Обновление: установлена актуальная версия ${current}`); return { upToDate: true, version: current }; }
    const asset = data.assets?.find(a => getAssetPattern().test(a.name));
    _pendingUpdate = asset ? { url: asset.browser_download_url, sha256: sha256Of(asset.digest) } : null;
    diag(`Обновление: доступна версия ${latest} (установлена ${current})`);
    return { upToDate: false, version: latest, notes: data.body || '', publishedAt: data.published_at || null, downloadUrl: asset?.browser_download_url || null };
  } catch(e) { diag(`ОШИБКА: проверка обновления не удалась (${e.message})`); return { error: e.message }; }
});

ipcMain.handle('install-update', async (e, downloadUrl) => {
  if (!isTrustedUpdateUrl(downloadUrl)) {
    console.error('[Update] Отклонён недоверенный адрес:', downloadUrl);
    return { error: 'Недоверенный адрес обновления' };
  }
  // Ставим только тот файл, адрес и контрольная сумма которого получены от GitHub. При дистанционном обновлении
  // адрес приходит от сервера без предварительной проверки в этом приложении: сверяем его со свежим ответом GitHub
  if (!_pendingUpdate || _pendingUpdate.url !== downloadUrl) {
    try { await refreshPendingUpdate(); }
    catch (err) { diag(`ОШИБКА: проверка обновления не удалась (${err.message})`); return { error: 'Не удалось проверить обновление: ' + err.message }; }
  }
  if (!_pendingUpdate || _pendingUpdate.url !== downloadUrl) {
    console.error('[Update] Адрес не совпадает с найденным обновлением:', downloadUrl);
    return { error: 'Адрес обновления не совпадает с найденным. Проверьте обновление ещё раз' };
  }
  if (!_pendingUpdate.sha256) {
    return { error: 'У релиза нет контрольной суммы, установка остановлена' };
  }
  const expectedSha = _pendingUpdate.sha256;
  // Прерываем предыдущую загрузку, если она ещё идёт
  if (_activeUpdateReq) { try { _activeUpdateReq.abort(); } catch {} _activeUpdateReq = null; }

  // Windows, установка «для всех»: обновляет служба, без запроса UAC. Если у неё не вышло ещё до установки,
  // идём обычным путём
  if (winUpdater.available()) {
    try {
      diag('Обновление: передаю службе обновления');
      await winUpdater.update({
        onProgress: p => broadcastToViews('update-progress', p),
        onInstalling: () => { diag('Обновление: служба начала установку, приложение перезапустится'); broadcastToViews('update-restarting'); },
      });
      return { ok: true };
    } catch (e) {
      diag(`ОШИБКА: служба обновления: ${e.message}`);
      if (e.installing) { broadcastToViews('update-ui-hide'); return { error: e.message }; }
    }
  }

  const ext = process.platform === 'win32' ? '.exe' : process.platform === 'darwin' ? '.dmg' : '.deb';
  const tmpFile = path.join(os.tmpdir(), `electron-update${ext}`);
  try {
    diag('Обновление: начата загрузка установочного файла');
    await downloadFile(downloadUrl, tmpFile, p => broadcastToViews('update-progress', p));
    // Файл запускаем только если его SHA-256 совпадает с суммой релиза
    if ((await sha256File(tmpFile)) !== expectedSha) {
      try { fs.unlinkSync(tmpFile); } catch {}
      throw new Error('Контрольная сумма файла не совпала, установка остановлена');
    }
    diag('Обновление: контрольная сумма совпала');
    diag('Обновление: файл загружен, запускаю установку, приложение перезапустится');

    broadcastToViews('update-restarting');
    // Небольшая пауза чтобы рендерер успел отправить WS-сообщение 'restarting' серверу
    await new Promise(r => setTimeout(r, 300));

    if (process.platform === 'win32') {
      const { spawn } = require('child_process');
      // Антивирус может держать блокировку на только что скачанном файле — повторяем до 5 раз
      let launched = false;
      for (let i = 0; i < 5 && !launched; i++) {
        if (i > 0) await new Promise(r => setTimeout(r, 1000));
        try { spawn(tmpFile, ['/S'], { detached: true, stdio: 'ignore' }).unref(); launched = true; }
        catch (e) { if (e.code !== 'EBUSY' || i === 4) throw e; }
      }
      app.isQuiting = true; app.quit();
    } else if (process.platform === 'linux') {
      // Ставим deb через apt (сам разрешит зависимости и заменит файлы в /opt).
      // pkexec покажет системный диалог PolicyKit с запросом пароля.
      const { spawn } = require('child_process');
      // Абсолютные пути: pkexec ищет apt-get в PATH вызывающего процесса, а после
      // перезапуска этот PATH может быть урезан — отсюда код 127 («команда не найдена»)
      const pkexecBin = fs.existsSync('/usr/bin/pkexec') ? '/usr/bin/pkexec' : 'pkexec';
      const aptBin = fs.existsSync('/usr/bin/apt-get') ? '/usr/bin/apt-get' : 'apt-get';
      const env = { ...process.env, PATH: `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${process.env.PATH || ''}` };
      const proc = spawn(pkexecBin, [aptBin, 'install', '-y', tmpFile], { stdio: ['ignore', 'ignore', 'pipe'], env });
      let stderr = '';
      proc.stderr.on('data', d => { stderr += d; });
      const code = await new Promise((resolve, reject) => {
        proc.on('close', resolve);
        proc.on('error', reject);
      });
      if (code !== 0) {
        console.error(`[Update] pkexec/apt-get завершились с кодом ${code}:`, stderr.trim());
        throw new Error(`Установка отменена или не удалась (код ${code})`);
      }
      app.relaunch({ args: [...process.argv.slice(1), '--after-update'] }); app.isQuiting = true; app.quit();
    } else if (process.platform === 'darwin') {
      const { execSync } = require('child_process');
      const out = execSync(`hdiutil attach "${tmpFile}" -nobrowse`, { encoding: 'utf8' });
      const mountPoint = out.split('\n').reduce((found, line) => {
        const m = line.match(/\t(\/Volumes\/.+)/); return m ? m[1].trim() : found;
      }, null);
      if (!mountPoint) throw new Error('Не удалось смонтировать DMG');
      const appFile = fs.readdirSync(mountPoint).find(f => f.endsWith('.app'));
      if (!appFile) throw new Error('Приложение не найдено в DMG');
      execSync(`ditto "${mountPoint}/${appFile}" "/Applications/${appFile}"`);
      execSync(`xattr -dr com.apple.quarantine "/Applications/${appFile}"`, { stdio: 'ignore' });
      try { execSync(`hdiutil detach "${mountPoint}" -quiet`); } catch {}
      const execPath = `/Applications/${appFile}/Contents/MacOS/${appFile.replace('.app', '')}`;
      app.relaunch({ execPath, args: [...process.argv.slice(1), '--after-update'] }); app.isQuiting = true; app.quit();
    }
    _activeUpdateReq = null;
    return { ok: true };
  } catch(e) { _activeUpdateReq = null; broadcastToViews('update-ui-hide'); diag(`ОШИБКА: обновление не установлено (${e.message})`); return { error: e.message }; }
});

// ── HIGH AVAILABILITY ──
// Config stored in ProgramData — one config per machine, shared across all Windows users.
// Each user mounts their own personal network drive (e.g. U:) so userData resolves
// to their personal roaming storage automatically.
const HA_CONFIG_PATH = process.platform === 'win32' && process.env.PROGRAMDATA
  ? path.join(process.env.PROGRAMDATA, 'Electron', 'ha-config.json')
  : null;

function readHAConfig() {
  if (!HA_CONFIG_PATH) return null;
  try { return JSON.parse(fs.readFileSync(HA_CONFIG_PATH, 'utf8')); } catch { return null; }
}

// Ключи секретных чатов обязаны жить СТРОГО на этой физической машине — если
// их хранить в userData, при включённой HA они разъедутся на сетевой диск и
// станут доступны с любого компьютера под этим пользователем, а это буквально
// ломает модель «новое устройство активируется только с одобрения собеседника»
// (тихая репликация = второе устройство без одобрения). Поэтому путь фиксируем
// ДО переопределения userData ниже и больше не трогаем.
const LOCAL_MACHINE_DIR = app.getPath('userData');

// «Высокая доступность»: на сетевой диск уходит только небольшой переносимый набор (общие настройки и ключ профиля) в папку
// <диск>:\Electron\<пользователь Windows>\. Профиль Chromium (хранилище, кэш) остаётся на самом компьютере: на сетевом диске
// он ломается при работе с двух компьютеров сразу, а токен и пароль на общий диск попадать не должны.
// Раньше на диск уходил весь профиль: при первом запуске новой версии вход из него переносится (см. ha-legacy-* ниже)
const haConfig = readHAConfig();
const haOsUser = () => { try { return os.userInfo().username.replace(/[\\/:*?"<>|]/g, '_') || 'user'; } catch { return 'user'; } };
const HA_ROOT = haConfig?.drive ? haConfig.drive + ':\\Electron' : null;
const HA_DIR = HA_ROOT ? path.join(HA_ROOT, haOsUser()) : null;

let mainWindow = null;

// ── УЧЁТНЫЕ ЗАПИСИ ──
// Каждая запись — отдельный экземпляр клиента (WebContentsView) со своим хранилищем. Все работают
// одновременно: у скрытых живёт своё WebSocket-соединение, поэтому приходят и уведомления, и счётчики.
// Первая запись ('main') живёт в обычном хранилище приложения — действующие входы не теряются;
// добавленные получают собственный раздел persist:acc-<id>.
const ACCOUNTS_FILE = path.join(app.getPath('userData'), 'accounts.json');
let accounts = [];                 // [{ id, partition, meta, unread, pending }]
let activeAccountId = 'main';
let prevActiveAccountId = 'main';  // куда вернуться, если добавление новой записи отменят
const accountViews = new Map();    // id -> WebContentsView
const wcAccount = new Map();       // webContents.id -> id записи

// Журнал работы (userData/diag.log): понятные строки о записях, соединениях и обновлениях.
// Размер ограничен: когда файл дорастает до лимита, самые старые строки отбрасываются, новые остаются.
// Пароли, токены и тексты сообщений сюда не попадают — только события, имена записей и адреса серверов
const DIAG_FILE = path.join(app.getPath('userData'), 'diag.log');
const DIAG_MAX = 200 * 1024, DIAG_KEEP = 150 * 1024;
let diagSize = -1;
function diag(msg) {
  try {
    if (diagSize < 0) diagSize = fs.existsSync(DIAG_FILE) ? fs.statSync(DIAG_FILE).size : 0;
    const t = new Date().toLocaleString('ru-RU', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' });
    const line = `${t}  ${msg}\n`;
    if (diagSize + line.length > DIAG_MAX) {
      // Оставляем свежие строки (начало усечённого куска сдвигаем к началу целой строки)
      const buf = fs.readFileSync(DIAG_FILE);
      let tail = buf.subarray(Math.max(0, buf.length - DIAG_KEEP));
      const nl = tail.indexOf(10);
      if (nl >= 0) tail = tail.subarray(nl + 1);
      fs.writeFileSync(DIAG_FILE, tail);
      diagSize = tail.length;
    }
    fs.appendFileSync(DIAG_FILE, line);
    diagSize += Buffer.byteLength(line);
  } catch {}
}
// Как записать в журнале учётную запись: «Имя (сервер)»
function accLabel(id) {
  const a = accounts.find(x => x.id === id);
  if (a?.meta?.name) return `«${a.meta.name}» (${a.meta.server})`;
  return id === 'main' ? 'первая запись' : `запись ${id}`;
}
ipcMain.on('diag', (e, msg) => diag(`Запись ${accLabel(accountIdOf(e))}: ${String(msg).slice(0, 300)}`));
ipcMain.handle('diag-read', () => { try { return fs.readFileSync(DIAG_FILE, 'utf8'); } catch { return ''; } });

function loadAccounts() {
  try {
    const d = JSON.parse(fs.readFileSync(ACCOUNTS_FILE, 'utf8'));
    accounts = (d.accounts || []).filter(a => a && a.id)
      .map(a => ({ id: a.id, partition: a.partition || null, meta: a.meta || null, unread: 0 }));
    activeAccountId = accounts.some(a => a.id === d.active) ? d.active : accounts[0]?.id;
  } catch {}
  if (!accounts.length) { accounts = [{ id: 'main', partition: null, meta: null, unread: 0 }]; activeAccountId = 'main'; }
  prevActiveAccountId = activeAccountId;
}
function saveAccounts() {
  try {
    const keep = accounts.filter(a => !a.pending);
    const active = accounts.find(a => a.id === activeAccountId && !a.pending) ? activeAccountId : prevActiveAccountId;
    fs.writeFileSync(ACCOUNTS_FILE, JSON.stringify({ accounts: keep.map(({ id, partition, meta }) => ({ id, partition, meta })), active }));
  } catch {}
}
const accountIdOf = e => wcAccount.get(e.sender.id) || 'main';
// Файлы входа и ключей секретных чатов — свои у каждой записи (id чатов на разных серверах совпадают)
const accFile = (file, id) => id === 'main' ? file : file.replace(/\.bin$/, `.${id}.bin`);
const totalUnread = () => accounts.reduce((sum, a) => sum + (a.unread || 0), 0);

function accountsPayload() {
  return { activeId: activeAccountId,
    accounts: accounts.filter(a => !a.pending).map(a => ({ id: a.id, meta: a.meta, unread: a.unread || 0, status: a.status || 'offline' })) };
}
function broadcastAccounts() {
  const base = accountsPayload();
  for (const [id, view] of accountViews) {
    if (view.webContents.isDestroyed()) continue;
    view.webContents.send('accounts-changed', { ...base, selfId: id, active: id === activeAccountId });
  }
}
function broadcastToViews(channel, ...args) {
  for (const view of accountViews.values()) {
    if (!view.webContents.isDestroyed()) view.webContents.send(channel, ...args);
  }
}

function attachInputMenu(wc) {
  // Стандартное меню «Вырезать / Копировать / Вставить» для полей ввода. Electron сам его
  // не показывает, если приложение не создало. Только для редактируемых полей: сообщения
  // и списки чатов открывают свои меню в рендерере
  wc.on('context-menu', (_, params) => {
    if (!params.isEditable) return;
    const flags = params.editFlags;
    Menu.buildFromTemplate([
      // Подписи заданы явно: роли без label берут язык из локали Electron, а она на Windows и
      // macOS оказывается английской даже при русской системе. Действия остаются от ролей
      { role: 'cut', label: 'Вырезать', enabled: flags.canCut },
      { role: 'copy', label: 'Копировать', enabled: flags.canCopy },
      { role: 'paste', label: 'Вставить', enabled: flags.canPaste },
      { type: 'separator' },
      { role: 'selectAll', label: 'Выделить всё', enabled: flags.canSelectAll },
    ]).popup({ window: mainWindow, x: params.x, y: params.y });
  });
}

// ── macOS: скрытая шапка окна ──
// Шапки не видно, интерфейс занимает всё окно. Когда курсор подходит к верхнему краю, сверху выезжает полоса в цвете темы
// (рисует страница, см. initMacTitlebar в app.js) и показывается светофор; когда курсор уходит, через паузу они прячутся.
// Курсор отслеживаем здесь, а не в странице: страница не получает событий мыши, пока окно неактивно.
// Перетаскивание за полосу тоже ведём по положению курсора: области -webkit-app-region перекрываются другими элементами
const TB_NEAR_CLOSED = 12, TB_NEAR_OPEN = 44, TB_HIDE_DELAY = 450;
function setupMacTitlebar(win) {
  let open = false, hideT = null;
  const setOpen = on => {
    if (on === open) return;
    open = on;
    try { win.setWindowButtonVisibility(on); } catch {}
    for (const v of accountViews.values()) { try { v.webContents.send('titlebar-open', on); } catch {} }
  };
  win.setWindowButtonVisibility(false);
  const timer = setInterval(() => {
    if (win.isDestroyed()) { clearInterval(timer); return; }
    if (!win.isVisible() || win.isFullScreen()) return;
    const p = screen.getCursorScreenPoint(), b = win.getBounds();
    const near = p.x >= b.x && p.x <= b.x + b.width && p.y - b.y >= 0 && p.y - b.y <= (open ? TB_NEAR_OPEN : TB_NEAR_CLOSED);
    if (near) { clearTimeout(hideT); hideT = null; setOpen(true); }
    else if (open && !hideT) hideT = setTimeout(() => { hideT = null; setOpen(false); }, TB_HIDE_DELAY);
  }, 80);
  // Полный экран: macOS сама показывает кнопки у верхнего края, наша полоса не нужна; на выходе снова прячем
  win.on('enter-full-screen', () => { clearTimeout(hideT); hideT = null; open = false; for (const v of accountViews.values()) { try { v.webContents.send('titlebar-open', false); } catch {} } });
  win.on('leave-full-screen', () => { open = false; try { win.setWindowButtonVisibility(false); } catch {} });
  win.on('closed', () => clearInterval(timer));
}
let tbDragT = null;
ipcMain.on('tb-drag', (e, on) => {
  clearInterval(tbDragT); tbDragT = null;
  if (!on || process.platform !== 'darwin' || !mainWindow || mainWindow.isDestroyed()) return;
  const p0 = screen.getCursorScreenPoint(), b0 = mainWindow.getBounds();
  tbDragT = setInterval(() => {
    if (!mainWindow || mainWindow.isDestroyed()) { clearInterval(tbDragT); tbDragT = null; return; }
    const p = screen.getCursorScreenPoint();
    mainWindow.setPosition(b0.x + p.x - p0.x, b0.y + p.y - p0.y);
  }, 8);
});
ipcMain.on('tb-zoom', () => {
  if (process.platform !== 'darwin' || !mainWindow || mainWindow.isDestroyed()) return;
  mainWindow.isMaximized() ? mainWindow.unmaximize() : mainWindow.maximize();
});

function createAccountView(acc) {
  const view = new WebContentsView({ webPreferences: {
    preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false,
    partition: acc.partition || undefined,
    // Скрытые экземпляры должны жить как обычные: соединение и таймеры не засыпают
    backgroundThrottling: false,
    additionalArguments: [`--account-id=${acc.id}`],
  } });
  accountViews.set(acc.id, view);
  view.setBackgroundColor(windowBg());
  wcAccount.set(view.webContents.id, acc.id);
  attachInputMenu(view.webContents);
  diag(`Запись ${accLabel(acc.id)}: окно записи создано`);
  view.webContents.on('did-fail-load', (_, code, desc) => diag(`ОШИБКА: у записи ${accLabel(acc.id)} не загрузилась страница (${desc}, код ${code})`));
  view.webContents.on('render-process-gone', (_, d) => diag(`ОШИБКА: окно записи ${accLabel(acc.id)} аварийно завершилось (причина: ${d.reason})`));
  view.webContents.loadFile(path.join(__dirname, 'src', 'index.html'));
  return view;
}

// Все экземпляры прикреплены к окну и одного размера: переключение лишь выводит нужный наверх.
// Снятое с окна представление перестаёт отрисовываться, и после возврата вместо кадра оставался чёрный экран
function fitViews() {
  if (!mainWindow) return;
  const [width, height] = mainWindow.getContentSize();
  for (const view of accountViews.values()) view.setBounds({ x: 0, y: 0, width, height });
}

// «Отошёл» у записи, с которой ушли переключением, через 5 секунд. Таймер здесь, а не в окне скрытой
// записи: Chromium сильно замедляет таймеры страниц, закрытых другими, и статус сменялся с большой задержкой
const AWAY_DELAY_MS = 5000;
const awayTimers = new Map();
function scheduleAway(id) {
  clearTimeout(awayTimers.get(id));
  awayTimers.set(id, setTimeout(() => {
    awayTimers.delete(id);
    const view = accountViews.get(id);
    if (id !== activeAccountId && view && !view.webContents.isDestroyed()) view.webContents.send('presence-away');
  }, AWAY_DELAY_MS));
}

function showAccount(id) {
  const acc = accounts.find(a => a.id === id);
  if (!acc || !mainWindow) return;
  const leaving = activeAccountId;
  if (leaving !== id) diag(`Открыта запись ${accLabel(id)}; запись ${accLabel(leaving)} уйдёт в «Отошёл» через ${AWAY_DELAY_MS / 1000} с`);
  clearTimeout(awayTimers.get(id)); awayTimers.delete(id);
  const view = accountViews.get(id) || createAccountView(acc);
  if (activeAccountId !== id && !accounts.find(a => a.id === activeAccountId)?.pending) prevActiveAccountId = activeAccountId;
  activeAccountId = id;
  mainWindow.contentView.addChildView(view);   // повторное добавление поднимает наверх
  fitViews();
  saveAccounts();
  broadcastAccounts();
  if (leaving !== id && accounts.some(a => a.id === leaving && !a.pending)) scheduleAway(leaving);
  view.webContents.focus();
}

function destroyAccount(id) {
  const acc = accounts.find(a => a.id === id);
  const view = accountViews.get(id);
  if (view) {
    try { mainWindow?.contentView.removeChildView(view); } catch {}
    wcAccount.delete(view.webContents.id);
    accountViews.delete(id);
    try { view.webContents.close({ waitForBeforeUnload: false }); } catch {}
  }
  accounts = accounts.filter(a => a.id !== id);
  for (const f of [SESSION_FILE, SECRET_KEYS_FILE]) { if (id !== 'main') { try { fs.unlinkSync(accFile(f, id)); } catch {} } }
  if (acc?.partition) { try { session.fromPartition(acc.partition).clearStorageData(); } catch {} }
  unreadCount = totalUnread();
  updateTray();
}

// ── Общие настройки приложения ──
// Тема, размер текста, масштаб, акцент, узор и фон переписки — одни на все записи. Хранятся здесь,
// а не в хранилище записи: у каждой записи оно своё. Изменение в одной записи сразу уходит в остальные.
const APP_SETTINGS_FILE = path.join(app.getPath('userData'), 'app-settings.json');
// В режиме HA настройки едут за человеком: основной экземпляр лежит на сетевом диске, копия — рядом с приложением
const HA_SETTINGS_FILE = HA_DIR ? path.join(HA_DIR, 'app-settings.json') : null;
let appSettings = null;
for (const f of [HA_SETTINGS_FILE, HA_ROOT && path.join(HA_ROOT, 'app-settings.json'), APP_SETTINGS_FILE]) {   // второй — старая раскладка, когда на диске лежал весь профиль
  if (!f || appSettings) continue;
  try { appSettings = JSON.parse(fs.readFileSync(f, 'utf8')); } catch {}
}
function cleanAppSettings(d) {
  const out = {};
  if (!d || typeof d !== 'object') return out;
  // Тема: system | light | navy; прежнее «dark» значит «система» (простой тёмной больше нет, тёмная — тёмно-синяя)
  if (d.theme === 'system' || d.theme === 'dark') out.theme = 'system';
  else if (d.theme === 'navy' || d.theme === 'light') out.theme = d.theme;
  if (['small', 'medium', 'large'].includes(d.fontSize)) out.fontSize = d.fontSize;
  const z = Number(d.uiScale); if (Number.isFinite(z) && z >= 50 && z <= 200) out.uiScale = z;
  if (typeof d.accent === 'string' && /^[\w-]{1,24}$/.test(d.accent)) out.accent = d.accent;
  if (typeof d.chatPattern === 'string' && /^[\w-]{0,40}$/.test(d.chatPattern)) out.chatPattern = d.chatPattern;
  if ([1, 2, 3].includes(Number(d.chatPatternLevel))) out.chatPatternLevel = Number(d.chatPatternLevel);
  const sw = Number(d.sidebarW); if (Number.isFinite(sw) && sw >= 66 && sw <= 460) out.sidebarW = Math.round(sw);
  return out;
}
// Windows и Linux: системная шапка окна следует теме клиента: светлая — светлая, тёмно-синяя — тёмная, «система» — как в системе.
// themeSource меняет и значение nativeTheme.shouldUseDarkColors, а значок в трее на Linux должен следовать системной панели,
// поэтому системную тему читаем отдельно (см. systemDark)
let _sysDark = null, _themeSetAt = 0;
function applyTitleTheme() {
  if (process.platform !== 'win32' && process.platform !== 'linux') return;
  const t = appSettings && appSettings.theme;
  if (!t) return;
  if (_sysDark === null) _sysDark = nativeTheme.shouldUseDarkColors;    // до первого переопределения это ещё системное значение
  const want = t === 'light' ? 'light' : t === 'navy' ? 'dark' : 'system';
  if (nativeTheme.themeSource !== want) { _themeSetAt = Date.now(); nativeTheme.themeSource = want; }
  if (want === 'system') _sysDark = nativeTheme.shouldUseDarkColors;
}
function systemDark() {
  if (process.platform === 'darwin' || _sysDark === null || nativeTheme.themeSource === 'system') return nativeTheme.shouldUseDarkColors;
  return _sysDark;
}
// Цвет подложки окон (виден до отрисовки страницы и при изменении размера): токены плоского дизайна B, светлая — #ece9e4, тёмно-синяя — #10161d.
// «Система» (и прежнее «dark») — по системной теме; dark — решение страницы окна звонка, если оно известно
const BG_LIGHT = '#ece9e4', BG_NAVY = '#10161d';
function windowBg(dark) {
  if (typeof dark === 'boolean') return dark ? BG_NAVY : BG_LIGHT;
  const t = appSettings && appSettings.theme;
  if (t === 'light') return BG_LIGHT;
  if (t === 'navy') return BG_NAVY;
  return systemDark() ? BG_NAVY : BG_LIGHT;
}
function refreshWindowBg() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  try { mainWindow.setBackgroundColor(windowBg()); for (const v of accountViews.values()) v.setBackgroundColor(windowBg()); } catch {}
}
applyTitleTheme();
nativeTheme.on('updated', refreshWindowBg);   // системная тема сменилась — подложка окна при теме «Система» следует за ней
ipcMain.handle('app-settings-get', () => appSettings);
ipcMain.on('app-settings-set', (e, patch) => {
  const clean = cleanAppSettings(patch);
  if (!Object.keys(clean).length) return;
  appSettings = { ...(appSettings || {}), ...clean };
  if (clean.theme) { applyTitleTheme(); refreshWindowBg(); }
  try { fs.writeFileSync(APP_SETTINGS_FILE, JSON.stringify(appSettings)); } catch {}
  if (HA_SETTINGS_FILE) { try { fs.mkdirSync(HA_DIR, { recursive: true }); fs.writeFileSync(HA_SETTINGS_FILE, JSON.stringify(appSettings)); } catch {} }
  // Остальным записям — сразу; отправившая уже применила у себя
  for (const [, view] of accountViews) {
    if (view.webContents.isDestroyed() || view.webContents.id === e.sender.id) continue;
    view.webContents.send('app-settings-changed', appSettings);
  }
});

// Новая запись: окно входа в отдельном экземпляре; закрыть его можно — вернёмся к прежней записи
function addAccount() {
  if (HA_DIR) return;   // в режиме HA в клиенте одна учётная запись
  if (accounts.some(a => a.pending)) { showAccount(accounts.find(a => a.pending).id); return; }
  const id = 'a' + Date.now().toString(36);
  accounts.push({ id, partition: `persist:acc-${id}`, meta: null, unread: 0, pending: true });
  showAccount(id);
}
function cancelAddAccount(id) {
  const acc = accounts.find(a => a.id === id);
  if (!acc || !acc.pending) return;
  destroyAccount(id);
  const back = accounts.find(a => a.id === prevActiveAccountId) || accounts.find(a => !a.pending);
  if (back) showAccount(back.id);
}
// Выход из записи, когда есть другая: запись исчезает из бара, сразу открывается оставшаяся
function removeAccount(id) {
  const rest = accounts.filter(a => !a.pending && a.id !== id);
  if (!rest.length) return false;
  destroyAccount(id);
  showAccount((rest.find(a => a.id === prevActiveAccountId) || rest[0]).id);
  return true;
}
let tray = null;
let unreadCount = 0;
let blinkInterval = null;
let blinkState = false;

const _ASSETS = path.join(__dirname, 'src', 'assets');

// Белый квадрат-бейдж с конвертом внутри — рисуется поверх обычной иконки во
// время мигания при новом сообщении. Один и тот же на всех платформах и темах:
// он и так на короткое время нарушает обычный вид, чтобы привлечь внимание
function getBlinkImage() {
  const img = nativeImage.createEmpty();
  img.addRepresentation({ scaleFactor: 1, buffer: fs.readFileSync(path.join(_ASSETS, 'tray-message.png')) });
  img.addRepresentation({ scaleFactor: 2, buffer: fs.readFileSync(path.join(_ASSETS, 'tray-message-2x.png')) });
  return img;
}

// Windows: nativeTheme.shouldUseDarkColors соответствует AppsUseLightTheme, а таскбар
// управляется отдельным ключом SystemUsesLightTheme. При «App light + System dark»
// (частый сценарий) выбиралась чёрная иконка на чёрном таскбаре — не видно.
// Читаем реальный цвет таскбара из реестра и кэшируем результат.
let _winTaskbarDark = null;
function isWindowsTaskbarDark() {
  if (process.platform !== 'win32') return false;
  if (_winTaskbarDark !== null) return _winTaskbarDark;
  try {
    const { execSync } = require('child_process');
    const out = execSync(
      'reg query "HKCU\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize" /v SystemUsesLightTheme',
      { encoding: 'utf8', timeout: 2000, windowsHide: true }
    );
    const m = out.match(/SystemUsesLightTheme\s+REG_DWORD\s+0x([0-9a-f]+)/i);
    _winTaskbarDark = m ? parseInt(m[1], 16) === 0 : true;
  } catch { _winTaskbarDark = true; }
  return _winTaskbarDark;
}

function getNormalImage() {
  if (process.platform === 'darwin') {
    const img = nativeImage.createEmpty();
    img.addRepresentation({ scaleFactor: 1, buffer: fs.readFileSync(path.join(_ASSETS, 'trayTemplate.png')) });
    img.addRepresentation({ scaleFactor: 2, buffer: fs.readFileSync(path.join(_ASSETS, 'trayTemplate-2x.png')) });
    img.setTemplateImage(true);
    return img;
  }
  const dark = process.platform === 'win32' ? isWindowsTaskbarDark() : systemDark();
  const name = dark ? 'tray-white-24.png' : 'tray-dark-24.png';
  return nativeImage.createFromPath(path.join(_ASSETS, name));
}

function startBlink() {
  if (blinkInterval) return;
  blinkInterval = setInterval(() => {
    blinkState = !blinkState;
    try { tray?.setImage(blinkState ? getBlinkImage() : getNormalImage()); } catch {}
  }, 600);
}

function stopBlink() {
  if (blinkInterval) { clearInterval(blinkInterval); blinkInterval = null; }
  try { tray?.setImage(getNormalImage()); } catch {}
}

function updateTray() {
  if (!tray) return;
  const label = unreadCount > 0 ? `Electron (${unreadCount})` : 'Electron';
  tray.setToolTip(label);
  tray.setContextMenu(Menu.buildFromTemplate([
    { label, enabled: false },
    { type: 'separator' },
    { label: 'Открыть', click: () => { mainWindow?.show(); mainWindow?.focus(); } },
    { type: 'separator' },
    { label: 'Выйти', click: () => { app.isQuiting = true; app.quit(); } },
  ]));
  if (unreadCount > 0) startBlink();
  else stopBlink();
  // Кроссплатформенный счётчик: сам делает то же, что app.dock.setBadge на macOS,
  // и то же самое на Linux через Unity/DBus (Ubuntu и совместимые окружения —
  // без такой интеграции в окружении бейдж просто не появится, это его ограничение,
  // не наше). На Windows метод ничего не делает — там счётчик через оверлей ниже
  app.setBadgeCount(unreadCount);
  if (process.platform === 'win32' && mainWindow) {
    mainWindow.setOverlayIcon(getOverlayImage(unreadCount), unreadCount > 0 ? `Непрочитанных: ${unreadCount}` : '');
  }
}

// Оверлей поверх иконки в панели задач Windows — точные числа 1-99, дальше
// «99+» (тройная цифра уже не влезает читаемо на таком маленьком значке)
function getOverlayImage(count) {
  if (count <= 0) return null;
  const name = count > 99 ? 'overlay-more.png' : `overlay-${count}.png`;
  return nativeImage.createFromPath(path.join(_ASSETS, name));
}

const _winBoundsFile = path.join(app.getPath('userData'), 'window-bounds.json');
function _loadWinBounds() {
  try { return JSON.parse(fs.readFileSync(_winBoundsFile, 'utf8')); } catch { return null; }
}
function _saveWinBounds() {
  if (!mainWindow || mainWindow.isMinimized() || mainWindow.isMaximized()) return;
  try { fs.writeFileSync(_winBoundsFile, JSON.stringify(mainWindow.getBounds())); } catch {}
}

function createWindow() {
  const bounds = _loadWinBounds();
  mainWindow = new BrowserWindow({
    width: bounds?.width ?? 1100, height: bounds?.height ?? 720,
    x: bounds?.x, y: bounds?.y,
    // На ноутбуке с масштабом 125–150 % рабочая область меньше 1000×700: окно обязано в неё помещаться
    minWidth: Math.min(1000, screen.getPrimaryDisplay().workAreaSize.width),
    minHeight: Math.min(700, screen.getPrimaryDisplay().workAreaSize.height),
    title: 'Electron',
    // Linux: без скруглённой тёмной подложки — только стрелка, как у значка в трее
    icon: path.join(_ASSETS, process.platform === 'linux' ? 'icon-arrow-512.png' : 'icon-512.png'),
    backgroundColor: windowBg(),
    // macOS: системной шапки не видно, светофор и полоса шапки выезжают у верхнего края (см. setupMacTitlebar)
    ...(process.platform === 'darwin' ? { titleBarStyle: 'hiddenInset', trafficLightPosition: { x: 14, y: 7 } } : {}),
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
    show: false,
  });
  mainWindow.setMenuBarVisibility(false);
  if (process.platform === 'darwin') setupMacTitlebar(mainWindow);
  loadAccounts();
  // Экземпляры всех записей поднимаются сразу: у каждой своё соединение с сервером, иначе невыбранная
  // запись остаётся не в сети, пока на неё не нажмут
  for (const acc of accounts) {
    const view = accountViews.get(acc.id) || createAccountView(acc);
    mainWindow.contentView.addChildView(view);
  }
  showAccount(activeAccountId);
  // Страницы живут в отдельных экземплярах, у самого окна загрузки нет и 'ready-to-show' не приходит —
  // окно показываем, когда загрузилась выбранная запись (запасной срок — 3 секунды). При запуске
  // «скрытым» (автозапуск) окно не показываем
  const startHidden = shouldStartHidden();
  let revealed = false;
  const reveal = () => { if (revealed) return; revealed = true; if (!startHidden) mainWindow.show(); };
  accountViews.get(activeAccountId)?.webContents.once('did-finish-load', reveal);
  setTimeout(reveal, 3000);
  mainWindow.on('resize', () => { _saveWinBounds(); fitViews(); });
  mainWindow.on('move', _saveWinBounds);
  mainWindow.on('close', e => {
    _saveWinBounds();
    if (!app.isQuiting) {
      e.preventDefault();
      if (process.platform === 'win32') mainWindow.minimize();
      else mainWindow.hide();
    }
  });
  mainWindow.on('focus', () => {
    if (unreadCount === 0) stopBlink();
    if (process.platform === 'win32') mainWindow.flashFrame(false);
    accountViews.get(activeAccountId)?.webContents.focus();   // фокус окна сам не переходит в представление
    broadcastToViews('window-focus', true);
  });
  mainWindow.on('blur', () => {
    broadcastToViews('window-focus', false);
  });
}

function createTray() {
  try { tray = new Tray(getNormalImage()); }
  catch { tray = new Tray(nativeImage.createEmpty()); }
  updateTray();
  tray.on('click', () => { mainWindow?.show(); mainWindow?.focus(); });
  tray.on('double-click', () => { mainWindow?.show(); mainWindow?.focus(); });
  // Смена системной темы → обновляем иконку под новый цвет таскбара
  nativeTheme.on('updated', () => {
    _winTaskbarDark = null;
    // Системная тема на Linux поменялась сама (не из-за нашего themeSource): запоминаем новое значение
    if (process.platform === 'linux' && _sysDark !== null && Date.now() - _themeSetAt > 1500) {
      const cur = nativeTheme.themeSource; _themeSetAt = Date.now();
      nativeTheme.themeSource = 'system'; _sysDark = nativeTheme.shouldUseDarkColors; nativeTheme.themeSource = cur;
    }
    try { tray?.setImage(blinkState ? getBlinkImage() : getNormalImage()); } catch {}
  });
}

// IPC
const liveNotifications = new Set();   // держим ссылку, пока на уведомление можно нажать
ipcMain.on('notify', (e, { title, body, chatId }) => {
  if (!Notification.isSupported()) return;
  const accId = accountIdOf(e);
  const n = new Notification({ title, body });
  liveNotifications.add(n);
  if (liveNotifications.size > 50) liveNotifications.delete(liveNotifications.values().next().value);
  n.on('close', () => liveNotifications.delete(n));
  n.on('failed', (_, error) => diag(`ОШИБКА: уведомление не показано (${error})`));
  n.on('click', () => {
    liveNotifications.delete(n);
    mainWindow?.show();
    mainWindow?.focus();
    // Уведомление может прийти от записи, которая сейчас не открыта — переключаемся на неё
    if (accounts.some(a => a.id === accId)) showAccount(accId);
    const view = accountViews.get(accId);
    if (chatId && view && !view.webContents.isDestroyed()) view.webContents.send('open-chat', chatId);
  });
  n.show();
});

// Статус записи (онлайн / отошёл / не в сети) для точки у аватара в баре: каждая запись — отдельное окно, и только оно знает свой статус
ipcMain.on('account-status', (e, status) => {
  const acc = accounts.find(a => a.id === accountIdOf(e));
  if (!acc || acc.status === status) return;
  acc.status = status;
  broadcastAccounts();
});

ipcMain.on('unread', (e, count) => {
  const acc = accounts.find(a => a.id === accountIdOf(e));
  if (acc) acc.unread = count;
  const prev = unreadCount;
  unreadCount = totalUnread();   // трей и бейдж иконки — сумма по всем записям
  updateTray();
  broadcastAccounts();
  if (process.platform === 'win32' && count > prev && mainWindow && !mainWindow.isFocused()) {
    mainWindow.flashFrame(true);
  }
  if (count === 0 && mainWindow) mainWindow.flashFrame(false);
});

// ── Запасная копия сессии ──
// Хранилище движка живёт в профиле приложения и теряется при переустановке с
// очисткой данных или порче профиля. Дублируем вход в отдельный файл и шифруем
// средствами системы: прочитать сможет только тот же пользователь на той же машине.
const SESSION_FILE = path.join(app.getPath('userData'), 'session.bin');

// Файл лежит на самом компьютере и шифруется средствами системы (safeStorage). В режиме HA сессия на сетевой диск
// не уходит: за человеком едет ключ профиля, а токен каждый компьютер получает свой.
ipcMain.handle('session-save', (e, json) => {
  const SESSION_FILE_ = accFile(SESSION_FILE, accountIdOf(e));
  try {
    const data = safeStorage.isEncryptionAvailable()
      ? safeStorage.encryptString(json)
      : Buffer.from(json, 'utf8');
    fs.writeFileSync(SESSION_FILE_, data);
    return true;
  } catch { return false; }
});

ipcMain.handle('session-load', (e) => {
  try {
    const file = accFile(SESSION_FILE, accountIdOf(e));
    if (!fs.existsSync(file)) return null;
    const buf = fs.readFileSync(file);
    if (safeStorage.isEncryptionAvailable()) {
      try { return safeStorage.decryptString(buf); } catch { return null; }
    }
    return buf.toString('utf8');
  } catch { return null; }
});

ipcMain.handle('session-clear', (e) => {
  try { fs.unlinkSync(accFile(SESSION_FILE, accountIdOf(e))); } catch {}
  return true;
});

// ── Секретные чаты (E2E): локальный device_id и ключи чатов ──
// Всегда LOCAL_MACHINE_DIR (не app.getPath('userData') — см. пояснение выше про
// HA), всегда через safeStorage без HA-исключения: этот материал не предназначен
// для переноса на другую машину ни в каком режиме.
const SECRET_DEVICE_FILE = path.join(LOCAL_MACHINE_DIR, 'secret_device.bin');
const SECRET_KEYS_FILE = path.join(LOCAL_MACHINE_DIR, 'secret_keys.bin');

function secretFileWrite(file, str) {
  const data = safeStorage.isEncryptionAvailable() ? safeStorage.encryptString(str) : Buffer.from(str, 'utf8');
  fs.writeFileSync(file, data);
}
function secretFileRead(file) {
  if (!fs.existsSync(file)) return null;
  const buf = fs.readFileSync(file);
  if (safeStorage.isEncryptionAvailable()) { try { return safeStorage.decryptString(buf); } catch { return null; } }
  return buf.toString('utf8');
}

// Стабильный идентификатор этого устройства — генерируется один раз. На нём
// держится вся модель одобрения: сервер и собеседник ссылаются именно на него,
// не на пользователя.
ipcMain.handle('secret-device-id', () => {
  try {
    let id = secretFileRead(SECRET_DEVICE_FILE);
    if (!id) { id = crypto.randomUUID(); secretFileWrite(SECRET_DEVICE_FILE, id); }
    return id;
  } catch { return null; }
});

// ── Ключи устройства и профиль HA ──
// Вход по паролю выдаёт серверу «пару человек + устройство» и ключ для входа без пароля (server/src/devices.js).
// Ключ устройства лежит на самом компьютере, зашифрованный; в режиме HA на сетевом диске лежит ключ профиля, по нему
// новый компьютер регистрирует своё устройство. Пароль и токен нигде не хранятся.
const DEVKEY_FILE = path.join(LOCAL_MACHINE_DIR, 'device_key.bin');
const localDeviceId = () => {
  let id = secretFileRead(SECRET_DEVICE_FILE);
  if (!id) { id = crypto.randomUUID(); secretFileWrite(SECRET_DEVICE_FILE, id); }
  return id;
};
ipcMain.handle('device-info', () => {
  try { return { id: localDeviceId(), name: os.hostname(), os: process.platform, osUser: (() => { try { return os.userInfo().username; } catch { return ''; } })(), ha: !!HA_DIR }; } catch { return null; }
});
ipcMain.handle('devkey-load', (e) => { try { return secretFileRead(accFile(DEVKEY_FILE, accountIdOf(e))); } catch { return null; } });
ipcMain.handle('devkey-save', (e, str) => { try { secretFileWrite(accFile(DEVKEY_FILE, accountIdOf(e)), String(str)); return true; } catch { return false; } });
ipcMain.handle('devkey-clear', (e) => { try { fs.unlinkSync(accFile(DEVKEY_FILE, accountIdOf(e))); } catch {} return true; });

const HA_PROFILE_FILE = HA_DIR ? path.join(HA_DIR, 'profile.json') : null;
const readJsonFile = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
ipcMain.handle('ha-profile-load', () => {
  if (!HA_PROFILE_FILE) return null;
  const d = readJsonFile(HA_PROFILE_FILE);
  if (!d) return null;
  let key = null;   // зашифрованный ключ читается только там, где работает расшифровка системы; иначе вход по паролю
  if (d.key && typeof d.key.data === 'string') {
    if (d.key.enc === 'safe') { try { key = safeStorage.decryptString(Buffer.from(d.key.data, 'base64')); } catch {} }
    else if (d.key.enc === 'plain') key = d.key.data;
  }
  return { server: String(d.server || ''), username: String(d.username || ''), profile_key: key };
});
ipcMain.handle('ha-profile-save', (_, o) => {
  if (!HA_PROFILE_FILE || !o || typeof o !== 'object') return false;
  try {
    const cur = readJsonFile(HA_PROFILE_FILE) || {};
    const next = { v: 1, server: String(o.server ?? cur.server ?? ''), username: String(o.username ?? cur.username ?? ''), key: cur.key || null };
    if (typeof o.profile_key === 'string') {
      next.key = safeStorage.isEncryptionAvailable()
        ? { enc: 'safe', data: safeStorage.encryptString(o.profile_key).toString('base64') }
        : { enc: 'plain', data: o.profile_key };
    }
    fs.mkdirSync(HA_DIR, { recursive: true });
    const tmp = HA_PROFILE_FILE + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify(next));
    fs.renameSync(tmp, HA_PROFILE_FILE);
    return true;
  } catch { return false; }
});
ipcMain.handle('ha-profile-clear', () => { try { if (HA_PROFILE_FILE) fs.unlinkSync(HA_PROFILE_FILE); } catch {} return true; });
// Старая раскладка HA: на диске лежал весь профиль, сессия в session.bin обычным JSON. Читаем её один раз для переноса и после него стираем
// всё, где могли остаться токен и пароль (session.bin, хранилище страницы)
ipcMain.handle('ha-legacy-load', () => {
  if (!HA_ROOT) return null;
  try { return fs.readFileSync(path.join(HA_ROOT, 'session.bin'), 'utf8'); } catch { return null; }
});
ipcMain.handle('ha-legacy-cleanup', () => {
  if (!HA_ROOT) return false;
  for (const n of ['session.bin', 'Local Storage', 'Session Storage']) { try { fs.rmSync(path.join(HA_ROOT, n), { recursive: true, force: true }); } catch {} }
  return true;
});

ipcMain.handle('secret-keys-load', (e) => {
  try { return secretFileRead(accFile(SECRET_KEYS_FILE, accountIdOf(e))); } catch { return null; }
});
ipcMain.handle('secret-keys-save', (e, json) => {
  try { secretFileWrite(accFile(SECRET_KEYS_FILE, accountIdOf(e)), json); return true; } catch { return false; }
});

// ── Учётные записи: общение с клиентом ──
ipcMain.handle('accounts-get', (e) => {
  const id = accountIdOf(e);
  return { ...accountsPayload(), selfId: id, active: id === activeAccountId, pending: !!accounts.find(a => a.id === id)?.pending };
});
ipcMain.on('account-switch', (_, id) => showAccount(id));
// Дистанционное обновление пришло к одной записи, а открыта может быть другая: окно с прогрессом
// показывают все экземпляры, без переключения между записями
ipcMain.on('update-ui-show', (e) => {
  for (const view of accountViews.values()) {
    if (!view.webContents.isDestroyed() && view.webContents.id !== e.sender.id) view.webContents.send('update-ui');
  }
});
ipcMain.on('account-add', () => addAccount());
ipcMain.on('account-cancel-add', (e) => cancelAddAccount(accountIdOf(e)));
// Клиент вошёл: запись перестаёт быть «ожидающей», в бар попадают имя и адрес сервера для аватарки
ipcMain.on('account-logged-in', (e, meta) => {
  const acc = accounts.find(a => a.id === accountIdOf(e));
  if (!acc) return;
  acc.pending = false;
  if (meta && typeof meta === 'object') acc.meta = { server: String(meta.server || ''), userId: meta.userId, name: String(meta.name || ''), tag: meta.tag ?? null, serverName: String(meta.serverName || '').slice(0, 60) };
  saveAccounts();
  broadcastAccounts();
});
// Возвращает true, если запись удалена и открыта другая (тогда окно входа показывать не надо)
ipcMain.handle('account-logout', (e) => removeAccount(accountIdOf(e)));

// ── Адрес сервера из имени установщика (только Windows) ──
// Установщик Electron_s192.168.1.2-3000.exe кладёт рядом с приложением файл
// server.cfg, откуда адрес и берётся при первом запуске. Порт отделяется дефисом:
// двоеточие в именах файлов Windows недопустимо.
ipcMain.handle('get-preset-server', () => {
  if (process.platform !== 'win32') return null;
  try {
    const cfg = path.join(path.dirname(app.getPath('exe')), 'server.cfg');
    if (!fs.existsSync(cfg)) return null;
    const raw = fs.readFileSync(cfg, 'utf8').trim();
    if (!raw) return null;
    // host-port → host:port; без порта оставляем как есть
    const m = raw.match(/^(.+)-(\d{2,5})$/);
    return m ? `${m[1]}:${m[2]}` : raw;
  } catch { return null; }
});

ipcMain.handle('get-platform', () => process.platform);
ipcMain.handle('get-version', () => app.getVersion());
ipcMain.handle('get-hostname', () => os.hostname());
ipcMain.handle('get-os', () => {
  const platform = os.platform();
  let release = os.release();
  if (platform === 'darwin') {
    try { release = require('child_process').execSync('sw_vers -productVersion', { encoding: 'utf8' }).trim(); } catch {}
  }
  let installScope = null;
  if (platform === 'win32') {
    const execPath = process.execPath.toLowerCase();
    const pf  = (process.env['PROGRAMFILES']       || 'c:\\program files').toLowerCase();
    const pf86= (process.env['PROGRAMFILES(X86)']  || 'c:\\program files (x86)').toLowerCase();
    installScope = (execPath.startsWith(pf) || execPath.startsWith(pf86)) ? 'system' : 'profile';
  }
  return { platform, release, installScope };
});

// ── HA IPC ──
// Тип диска отдаём отдельным полем — рендерер сам подбирает иконку и подпись
// в кастомном селекторе, а не готовую строку под системный <select>.
const HA_DRIVE_TYPES = { '2': ['removable', 'Съёмный'], '3': ['local', 'Локальный'], '4': ['network', 'Сетевой'], '5': ['optical', 'Оптический'] };
ipcMain.handle('ha-list-drives', async () => {
  if (process.platform !== 'win32') return [];
  try {
    const { execSync } = require('child_process');
    const out = execSync('wmic logicaldisk get caption,drivetype,volumename', { encoding: 'utf8', timeout: 5000 });
    const lines = out.split('\n').slice(1).map(l => l.trim()).filter(Boolean);
    return lines.map(line => {
      const parts = line.trim().split(/\s+/);
      const caption = parts[0]; // e.g. C:
      const driveType = parts[1]; // 2=removable,3=local,4=network,5=optical
      const volumeName = parts.slice(2).join(' ') || '';
      if (!/^[A-Z]:$/.test(caption)) return null;
      const [type, typeLabel] = HA_DRIVE_TYPES[driveType] || ['other', 'Диск'];
      return { letter: caption[0], volumeName, type, typeLabel };
    }).filter(Boolean);
  } catch { return []; }
});

ipcMain.handle('ha-get-config', () => readHAConfig());

ipcMain.handle('ha-set-config', (_, drive) => {
  if (!HA_CONFIG_PATH || !drive) return false;
  try {
    fs.mkdirSync(path.dirname(HA_CONFIG_PATH), { recursive: true });
    fs.writeFileSync(HA_CONFIG_PATH, JSON.stringify({ drive }), 'utf8');
    app.relaunch();
    app.quit();
    return true;
  } catch (e) { return { error: e.message }; }
});

ipcMain.handle('ha-clear-config', () => {
  if (!HA_CONFIG_PATH) return false;
  try {
    if (fs.existsSync(HA_CONFIG_PATH)) fs.unlinkSync(HA_CONFIG_PATH);
    app.relaunch();
    app.quit();
    return true;
  } catch { return false; }
});

ipcMain.handle('get-autostart', () => {
  return app.getLoginItemSettings({ args: ['--hidden'] }).openAtLogin;
});

ipcMain.handle('set-autostart', (_, enabled) => {
  if (process.platform === 'darwin') {
    app.setLoginItemSettings({ openAtLogin: enabled, openAsHidden: true });
  } else {
    app.setLoginItemSettings({ openAtLogin: enabled, args: enabled ? ['--hidden'] : [] });
  }
});

// Загрузки вложений. Подписка на will-download одна на сессию, каждая загрузка находит свою по адресу:
// отдельный once() на каждый вызов при параллельных загрузках перехватывал чужие файлы
const dlQueues = new WeakMap();   // session -> ожидающие начала загрузки
const dlBusy = new Set();         // пути файлов, которые пишутся прямо сейчас
function downloadQueue(ses) {
  let q = dlQueues.get(ses);
  if (q) return q;
  dlQueues.set(ses, q = []);
  ses.on('will-download', (event, item) => {
    const i = q.findIndex(j => j.url === item.getURLChain()[0]);
    if (i < 0) return;   // не наша (например, ссылка в странице) — обычное поведение
    const job = q.splice(i, 1)[0];
    clearTimeout(job.timer);
    item.setSavePath(job.dest);
    item.once('done', (__, state) => {
      dlBusy.delete(job.dest);
      if (state === 'completed') job.resolve(job.dest);
      else job.reject(new Error('Download failed: ' + state));
    });
  });
  return q;
}
// Одноимённый файл не перезаписываем: «отчёт.pdf», «отчёт (1).pdf»…
function freeDownloadPath(name) {
  const dir = app.getPath('downloads'), ext = path.extname(name), base = name.slice(0, name.length - ext.length);
  let dest = path.join(dir, name);
  for (let n = 1; dlBusy.has(dest) || fs.existsSync(dest); n++) dest = path.join(dir, `${base} (${n})${ext}`);
  return dest;
}

ipcMain.handle('download-file', (e, { url, filename }) => {
  // Имя приходит от отправителя вложения: только последний сегмент, без «..» и служебных символов
  if (!/^https?:\/\//i.test(String(url || ''))) return Promise.reject(new Error('Bad url'));
  const safeName = path.basename(String(filename || '')).replace(/[\x00-\x1f<>:"|?*]/g, '_').replace(/^\.+$/, '') || 'file';
  const href = new URL(url).href;   // так адрес записывает и сам Chromium
  const q = downloadQueue(e.sender.session);
  const dest = freeDownloadPath(safeName);
  dlBusy.add(dest);
  return new Promise((resolve, reject) => {
    const job = { url: href, dest, resolve, reject };
    // Загрузка так и не началась (отказ сервера до ответа) — не держим вызвавшего вечно
    job.timer = setTimeout(() => {
      const i = q.indexOf(job);
      if (i >= 0) q.splice(i, 1);
      dlBusy.delete(dest);
      reject(new Error('Download did not start'));
    }, 30000);
    q.push(job);
    e.sender.downloadURL(href);
  });
});

ipcMain.handle('file-exists', (_, filePath) => fs.existsSync(filePath));

ipcMain.handle('restart-app', () => {
  app.relaunch();
  app.exit(0);
});

ipcMain.handle('open-file', (_, filePath) => {
  const { shell } = require('electron');
  // Открываем только то, что лежит в папке загрузок; исполняемые типы показываем в папке, а не запускаем
  let real, dir;
  try { real = fs.realpathSync(String(filePath || '')); dir = fs.realpathSync(app.getPath('downloads')); } catch { return 'Файл не найден'; }
  if (!real.startsWith(dir + path.sep)) return 'Недопустимый путь';
  if (/\.(exe|bat|cmd|com|msi|scr|ps1|vbs|vbe|wsf|jar|command|sh|app|pkg|dmg|desktop|lnk|appimage)$/i.test(real)) { shell.showItemInFolder(real); return ''; }
  return shell.openPath(real);
});

ipcMain.handle('resize-window', (_, delta) => {
  if (!mainWindow || mainWindow.isMaximized()) return;
  const [w, h] = mainWindow.getSize();
  mainWindow.setSize(Math.max(w + delta, 400), h);
});

// ── LIGHTBOX (просмотр фото/видео) ──
// Отдельное окно без рамки поверх всего, размером точно с монитор — как в Telegram.
// Не обычный <div> внутри окна приложения (тот физически ограничен его размером) и
// не Fullscreen API (разворачивает само окно приложения, что не нужно)
let lightboxWin = null;
function lightboxUrl(payload) {
  const u = pathToFileURL(path.join(__dirname, 'src', 'lightbox.html'));
  u.searchParams.set('url', payload.url || '');
  u.searchParams.set('filename', payload.filename || '');
  u.searchParams.set('type', payload.type || 'image');
  // Несколько фото и видео в чате: лента для листания стрелками
  if (Array.isArray(payload.items) && payload.items.length >= 1) {
    const items = payload.items.slice(0, 150).map(it => ({ url: String(it.url || ''), filename: String(it.filename || ''), type: it.type === 'video' ? 'video' : 'image', mid: Number(it.mid) || 0, senderId: Number(it.senderId) || 0, sender: String(it.sender || '').slice(0, 80), at: Number(it.at) || 0, caption: String(it.caption || '').slice(0, 300), mine: !!it.mine, total: Number(it.total) || 1, thumb: String(it.thumb || '') }));
    u.searchParams.set('items', JSON.stringify(items));
    u.searchParams.set('index', String(Math.max(0, Math.min(items.length - 1, Number(payload.index) || 0))));
  }
  return u.toString();
}
// Из окна просмотра: «Переслать» и «Удалить» — дело главного окна, просмотр при этом закрывается
ipcMain.handle('lightbox-action', (_, a) => {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  mainWindow.webContents.send('lightbox-action', a);
  if (lightboxWin && !lightboxWin.isDestroyed()) lightboxWin.close();
  mainWindow.show(); mainWindow.focus();
});
ipcMain.handle('lightbox-open', (_, payload) => {
  // Каждый раз новое окно, а не переиспользование прежнего (loadURL в то же окно)
  if (lightboxWin && !lightboxWin.isDestroyed()) lightboxWin.close();

  const parentBounds = mainWindow.getBounds();
  const display = screen.getDisplayMatching(parentBounds);
  // На macOS обычное (не полноэкранное) окно не может визуально занимать место под
  // строкой меню, даже если задать y:0 — система сама сдвигает содержимое вниз на
  // её высоту. simple fullscreen это обходит, но переключает скрытие Dock/строки
  // меню на уровне всего приложения — на практике режим не всегда снимался чисто
  // при закрытии, и Dock/меню оставались скрытыми. Поэтому вместо fullscreen на Mac
  // просто подстраиваем окно под workArea — площадь экрана без строки меню и Dock,
  // ту же, что macOS выделил бы окну и так. На Windows/Linux — весь монитор
  const area = process.platform === 'darwin' ? display.workArea : display.bounds;
  const win = new BrowserWindow({
    x: area.x, y: area.y,
    width: area.width, height: area.height,
    frame: false, resizable: false, movable: false,
    skipTaskbar: true, transparent: true, hasShadow: false,
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
    show: false,
  });
  lightboxWin = win;
  win.setMenuBarVisibility(false);
  win.setAlwaysOnTop(true, 'screen-saver');
  win.once('ready-to-show', () => win.show());
  win.on('closed', () => { if (lightboxWin === win) lightboxWin = null; });
  win.loadURL(lightboxUrl(payload));
});

// ── ЗВОНКИ ──
// Звук и видео ведёт отдельное окно call.html (там живёт подключение к LiveKit). Для аудиозвонка оно скрыто,
// для видеозвонка открыто. Окно приложения управляет звонком командами call-cmd, а состояние (микрофон, камера,
// кто в комнате) получает назад через call-state. Владелец звонка — окно записи, которое его начало: при нескольких
// учётных записях ответ идёт именно ему. Звонок один на всё приложение.
let callWin = null, callOwner = null, callInit = null, callLast = null;
const callAlive = () => !!callWin && !callWin.isDestroyed();
const callToOwner = st => {
  callLast = st;
  if (callOwner && !callOwner.isDestroyed()) callOwner.send('call-state', st);
};
// Сервер звонков с самоподписанным сертификатом: администратор принял его по отпечатку, и сервер чата присылает отпечаток
// вместе с адресом. Доверяем только такому совпадению и только для этого адреса; всё остальное проверяется как обычно
const pinnedCerts = new Map();   // имя узла → отпечаток SHA-256 (AA:BB:…)
let certPinSet = false;
const certFpOf = cert => { try { const der = Buffer.from(String(cert.data).replace(/-----[^-]+-----|\s/g, ''), 'base64'); return require('crypto').createHash('sha256').update(der).digest('hex').toUpperCase().match(/../g).join(':'); } catch { return ''; } };
function pinCert(url, fp) {
  try {
    if (!/^wss:/i.test(url) || !/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/i.test(String(fp || ''))) return;
    pinnedCerts.set(new URL(url.replace(/^wss:/i, 'https:')).hostname, String(fp).toUpperCase());
    if (certPinSet) return; certPinSet = true;
    session.defaultSession.setCertificateVerifyProc((req, cb) => { const fp2 = pinnedCerts.get(req.hostname); cb(fp2 && certFpOf(req.certificate) === fp2 ? 0 : -3); });
  } catch {}
}
// macOS спрашивает разрешение на микрофон и камеру один раз; Windows и Linux — без запроса
ipcMain.handle('call-media-access', async (_, kind) => {
  if (process.platform !== 'darwin') return true;
  const { systemPreferences } = require('electron');
  const k = kind === 'camera' ? 'camera' : 'microphone';
  try {
    if (systemPreferences.getMediaAccessStatus(k) === 'granted') return true;
    return await systemPreferences.askForMediaAccess(k);
  } catch { return false; }
});
// Раздел «Звонки» в настройках показывает, есть ли у приложения доступ к микрофону и камере, и по нажатию просит его.
// macOS и Windows знают ответ сами (linux доступ не ограничивает); значения: granted | denied | not-determined | restricted
const mediaState = k => { try { return process.platform === 'linux' ? 'granted' : require('electron').systemPreferences.getMediaAccessStatus(k); } catch { return 'unknown'; } };
// «Запись экрана» — отдельное разрешение macOS (нужно, чтобы показывать свой экран); в Windows и Linux его нет
ipcMain.handle('call-media-status', () => ({ microphone: mediaState('microphone'), camera: mediaState('camera'), screen: process.platform === 'darwin' ? mediaState('screen') : 'granted', platform: process.platform }));
ipcMain.handle('call-media-ask', async (_, kind) => {
  const k = kind === 'camera' ? 'camera' : kind === 'screen' ? 'screen' : 'microphone', { systemPreferences, desktopCapturer } = require('electron');
  let opened = false;
  try {
    let st = mediaState(k);
    // Экран: системный запрос macOS появляется при первой попытке снять экран; если он уже был и разрешения нет, ведём в настройки
    if (k === 'screen' && st !== 'granted' && process.platform === 'darwin') {
      await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: { width: 1, height: 1 } }).catch(() => []);
      await new Promise(r => setTimeout(r, 700)); st = mediaState('screen');
      if (st !== 'granted') { await shell.openExternal('x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'); opened = true; }
      return { status: st, opened };
    }
    if (st === 'not-determined' && process.platform === 'darwin') await systemPreferences.askForMediaAccess(k);
    else if (st !== 'granted') {
      // Системный запрос повторно не появляется: ведём человека туда, где разрешение включается
      const url = process.platform === 'darwin' ? 'x-apple.systempreferences:com.apple.preference.security?Privacy_' + (k === 'camera' ? 'Camera' : 'Microphone')
        : process.platform === 'win32' ? 'ms-settings:privacy-' + (k === 'camera' ? 'webcam' : 'microphone') : '';
      if (url) { await shell.openExternal(url); opened = true; }
    }
  } catch {}
  return { status: mediaState(k), opened };
});
ipcMain.handle('call-open', (e, p) => {
  if (callAlive()) return { error: 'busy' };
  callOwner = e.sender; callLast = null; installDisplayHandler(); pinCert(String(p.url || ''), p.certFp);
  callInit = {
    url: String(p.url || ''), token: String(p.token || ''), video: !!p.video, outgoing: !!p.outgoing, group: !!p.group, canAdd: !!p.canAdd, tcp: !!p.tcp, link: !!p.link, owner: !!p.owner, quality: ['eco', 'normal', 'high', 'max'].includes(p.quality) ? p.quality : 'high',
    waiting: (Array.isArray(p.waiting) ? p.waiting : []).slice(0, 50).map(g => ({ id: Number(g?.id) || 0, name: String(g?.name || '').slice(0, 100) })),
    devices: ['audioin', 'audioout', 'videoin'].reduce((o, k) => { const d = p.devices?.[k]; if (d?.id) o[k] = { id: String(d.id).slice(0, 300), label: String(d.label || '').slice(0, 300) }; return o; }, {}),
    peer: { id: Number(p.peer?.id) || 0, name: String(p.peer?.name || '') },
    theme: { dark: !!p.theme?.dark, accent: String(p.theme?.accent || '') },
    platform: process.platform,
  };
  const win = new BrowserWindow({
    width: 1040, height: 700, minWidth: 560, minHeight: 420, show: false,
    title: callInit.peer.name || 'Звонок',
    backgroundColor: callInit.theme.dark ? '#18202a' : '#fdfcfa',   // окно звонка целиком на цвете панели (--modal-bg)
    ...(process.platform === 'darwin' ? { titleBarStyle: 'hiddenInset', trafficLightPosition: { x: 16, y: 20 } } : { autoHideMenuBar: true }),
    webPreferences: {
      preload: path.join(__dirname, 'callpreload.js'), contextIsolation: true, nodeIntegration: false,
      // Скрытое окно должно жить как обычное: соединение и звук не засыпают
      backgroundThrottling: false, autoplayPolicy: 'no-user-gesture-required',
    },
  });
  callWin = win;
  win.setMenuBarVisibility(false);
  // Закрытие окна видеозвонка не обрывает разговор: камера выключается, окно прячется, звонок остаётся аудио
  win.on('close', ev => { if (!win.__quit && callAlive()) { ev.preventDefault(); win.webContents.send('call-cmd', { cmd: 'window-closed' }); win.hide(); } });
  win.on('closed', () => { if (callWin === win) { shareFrame.stop(); callWin = null; callToOwner({ phase: 'closed' }); callOwner = null; callInit = null; } });
  win.webContents.on('render-process-gone', (_, d) => { diag(`ОШИБКА: окно звонка аварийно завершилось (причина: ${d.reason})`); callToOwner({ phase: 'error', error: 'Окно звонка завершилось с ошибкой' }); });
  win.loadFile(path.join(__dirname, 'src', 'call.html'));
  if (callInit.video || callInit.group) win.once('ready-to-show', () => win.show());
  return { ok: true };
});
// Показ экрана: источник выбирает человек в окне звонка (список с картинками), а на macOS нужно разрешение «Запись экрана»
let screenCb = null, displayHandlerSet = false;
function installDisplayHandler() {
  if (displayHandlerSet) return; displayHandlerSet = true;
  const { desktopCapturer, systemPreferences } = require('electron');
  session.defaultSession.setDisplayMediaRequestHandler(async (request, callback) => {
    if (!callAlive() || request.frame?.processId !== callWin.webContents.mainFrame.processId) return callback({});
    if (process.platform === 'darwin' && systemPreferences.getMediaAccessStatus('screen') !== 'granted') { callWin.webContents.send('call-screen-denied'); return callback({}); }
    try {
      const srcs = await desktopCapturer.getSources({ types: ['screen', 'window'], thumbnailSize: { width: 300, height: 190 }, fetchWindowIcons: false });
      if (screenCb) screenCb({});
      screenCb = callback;
      callWin.webContents.send('call-pick-screen', srcs.map(s => ({ id: s.id, name: s.name, thumb: s.thumbnail.toDataURL(), screen: s.id.startsWith('screen') })));
    } catch { callback({}); }
  });
}
ipcMain.on('call-screen-chosen', (e, id) => {
  if (!callAlive() || e.sender !== callWin.webContents || !screenCb) return;
  const cb = screenCb; screenCb = null;
  if (!id) return cb({});
  require('electron').desktopCapturer.getSources({ types: ['screen', 'window'] }).then(list => { const src = list.find(x => x.id === id); cb(src ? { video: src } : {});
    // Рамка вокруг показываемого экрана или окна и плашка «Остановить» (сами в трансляцию не попадают)
    if (src) { try { shareFrame.start({ source: src, onStop: () => { if (callAlive()) callWin.webContents.send('call-cmd', { cmd: 'screen-stop' }); } }); } catch {} } }).catch(() => cb({}));
});
ipcMain.handle('call-init', e => (callWin && e.sender === callWin.webContents ? callInit : null));
// Окно приложения пережило перезагрузку: звонок идёт, ему нужно вернуть панель управления
ipcMain.handle('call-status', () => (callAlive() ? { open: true, peer: callInit?.peer, video: callInit?.video, last: callLast } : { open: false }));
ipcMain.on('call-cmd', (_, c) => {
  if (!callAlive()) return;
  if (c?.cmd === 'show') { callWin.show(); callWin.focus(); return; }
  if (c?.cmd === 'hide') { callWin.hide(); return; }
  if (c?.cmd === 'close') { callWin.__quit = true; callWin.close(); return; }
  // Разговор двоих стал общим: окно запоминает это и показывает сетку
  if (c?.cmd === 'ungroup') { callInit.group = false; callInit.peer = { id: Number(c.id) || 0, name: String(c.name || '') }; }
  if (c?.cmd === 'group') { callInit.group = true; callInit.peer = { id: 0, name: String(c.name || 'Групповой звонок') }; callWin.setTitle(callInit.peer.name); if (!callWin.isVisible()) callWin.show(); }
  callWin.webContents.send('call-cmd', c);
});
let screenWas = false;
ipcMain.on('call-state', (e, st) => {
  if (!callAlive() || e.sender !== callWin.webContents) return;
  if (st?.window === 'show') { if (!callWin.isVisible()) callWin.show(); return; }
  if (st?.window === 'hide') { callWin.hide(); return; }
  // Рамку снимаем, когда показ экрана реально закончился (а не пока он ещё запускается)
  if (st && typeof st.screen === 'boolean') { if (!st.screen && screenWas) shareFrame.stop(); screenWas = st.screen; }
  callToOwner(st);
});
app.on('before-quit', () => { shareFrame.stop(); if (callAlive()) { callWin.__quit = true; callWin.close(); } });

// Входящий звонок — маленькое окно поверх всех окон в углу экрана: видно, даже если приложение свёрнуто.
// Карточку рисует callin.html, нажатия уходят окну записи, которое её показало (call-incoming-action).
let inWin = null, inOwner = null, inInit = null;
const closeIncoming = () => { if (inWin && !inWin.isDestroyed()) inWin.close(); };
ipcMain.handle('call-incoming-show', (e, p) => {
  closeIncoming();
  inOwner = e.sender;
  inInit = {
    video: !!p.video, camera: process.platform !== 'darwin' || require('electron').systemPreferences.getMediaAccessStatus('camera') === 'granted', name: String(p.name || ''), bg: String(p.bg || ''), timeout: Number(p.timeout) || 45, group: !!p.group, conf: !!p.conf, by: String(p.by || ''), count: Number(p.count) || 0,
    theme: { dark: !!p.theme?.dark, accent: String(p.theme?.accent || '') },
  };
  const W = 372, H = (inInit.video ? (inInit.group ? 221 : 216) : (inInit.group ? 167 : 162)) + (inInit.video && inInit.camera ? 126 : 0);   // с запасом на тень; предпросмотр камеры добавляет высоту
  const area = screen.getDisplayMatching(mainWindow && !mainWindow.isDestroyed() ? mainWindow.getBounds() : screen.getPrimaryDisplay().bounds).workArea;
  const win = new BrowserWindow({
    width: W, height: H, x: area.x + area.width - W - 6, y: area.y + 6,
    frame: false, transparent: true, resizable: false, movable: false, minimizable: false, maximizable: false, fullscreenable: false,
    skipTaskbar: true, hasShadow: false, show: false, focusable: true, alwaysOnTop: true,
    webPreferences: { preload: path.join(__dirname, 'callinpreload.js'), contextIsolation: true, nodeIntegration: false, backgroundThrottling: false },
  });
  inWin = win;
  win.setAlwaysOnTop(true, 'screen-saver');
  win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  win.once('ready-to-show', () => win.showInactive());
  win.on('closed', () => { if (inWin === win) { inWin = null; inInit = null; } });
  win.loadFile(path.join(__dirname, 'src', 'callin.html'));
  return { ok: true };
});
ipcMain.handle('call-incoming-init', e => (inWin && e.sender === inWin.webContents ? inInit : null));
ipcMain.on('call-incoming-hide', () => closeIncoming());
ipcMain.on('call-incoming-action', (e, a) => {
  if (!inWin || e.sender !== inWin.webContents) return;
  if (inOwner && !inOwner.isDestroyed()) inOwner.send('call-incoming-action', a);
  closeIncoming();
});

// Detect if launched at login (should start hidden in tray)
function shouldStartHidden() {
  // После обновления приложение запускает само себя: окно должно быть видно, а не свёрнуто в трей
  if (process.argv.includes('--after-update')) return false;
  if (process.platform === 'darwin') {
    // Скрытый старт только если приложение действительно открыто системой при входе: после самообновления
    // wasOpenedAsHidden бывает истинным без этого, и окно не показывалось. Прежние версии при
    // обновлении флаг --after-update не передают, поэтому опираемся ещё и на wasOpenedAtLogin
    const s = app.getLoginItemSettings();
    return !!(s.wasOpenedAtLogin && s.wasOpenedAsHidden);
  }
  return process.argv.includes('--hidden');
}

if (process.platform === 'win32') app.setAppUserModelId('Electron');

// Одна копия приложения: повторный запуск (клик по иконке / вызов из терминала)
// не создаёт второй процесс, а фокусит уже открытое окно.
// «Открыть в приложении» со страницы звонка по ссылке (/k): адрес electron-messenger://call?u=<адрес страницы>.
// Клиент открывает звонок как сотрудник (разбор ссылки — в announce.js)
const DEEP_PROTO = 'electron-messenger';
let pendingDeepLink = null;
const deepLinkFrom = argv => (argv || []).find(a => typeof a === 'string' && a.startsWith(DEEP_PROTO + '://')) || null;
function handleDeepLink(raw) {
  let target = null;
  try { const u = new URL(raw); if (u.protocol === DEEP_PROTO + ':' && u.hostname === 'call') target = u.searchParams.get('u'); } catch {}
  if (!target) return;
  const view = accountViews.get(activeAccountId);
  if (!mainWindow || !view) { pendingDeepLink = raw; return; }   // приложение ещё запускается: повторим чуть позже
  pendingDeepLink = null;
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.show();
  mainWindow.focus();
  try { view.webContents.send('deeplink-call', target); } catch {}
}
app.on('open-url', (e, url) => { e.preventDefault(); handleDeepLink(url); });   // macOS

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance', (_e, argv) => {
    const d = deepLinkFrom(argv);
    if (d) { handleDeepLink(d); return; }
    if (!mainWindow) return;
    if (mainWindow.isMinimized()) mainWindow.restore();
    mainWindow.show();
    mainWindow.focus();
  });
}

app.whenReady().then(() => {
  // Без системного шифрования (обычно Linux без связки ключей) файлы сессии и ключей пишутся открытым текстом
  if (!safeStorage.isEncryptionAvailable()) diag('ВНИМАНИЕ: системное шифрование недоступно, сессия и ключи секретных чатов сохраняются на диск без шифрования');
  // Регистрация адреса electron-messenger:// в системе (для собранного приложения; из исходников — с путём к скрипту)
  try {
    if (process.defaultApp) { if (process.argv.length >= 2) app.setAsDefaultProtocolClient(DEEP_PROTO, process.execPath, [path.resolve(process.argv[1])]); }
    else app.setAsDefaultProtocolClient(DEEP_PROTO);
  } catch {}
  createWindow();
  // Холодный запуск по ссылке (Windows/Linux передают её в аргументах): ждём, пока откроется окно записи
  const coldLink = deepLinkFrom(process.argv);
  if (coldLink) pendingDeepLink = coldLink;
  if (pendingDeepLink) { let n = 0; const t = setInterval(() => { if (!pendingDeepLink || ++n > 20) { clearInterval(t); return; } handleDeepLink(pendingDeepLink); }, 1000); }
  diag(`Приложение запущено, версия ${app.getVersion()}, учётных записей: ${accounts.length}`);
  createTray();
  if (shouldStartHidden()) {
    // Windows: сворачиваем в taskbar (иконка остаётся), macOS/Linux: скрываем в трей
    if (process.platform === 'win32') mainWindow.minimize();
    else mainWindow.hide();
  }
});

app.on('window-all-closed', e => e.preventDefault());
app.on('activate', () => { mainWindow?.show(); mainWindow?.focus(); });
app.on('before-quit', () => { app.isQuiting = true; });
