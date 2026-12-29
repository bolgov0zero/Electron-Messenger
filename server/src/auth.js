const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const dal = require('./dal');

// Секрет: env → settings → генерируем и сохраняем при первом старте.
// Захардкоженный дефолт позволял любому, кто видел исходники, подделать токен админа.
async function getSecret() {
  if (process.env.JWT_SECRET) return process.env.JWT_SECRET;
  const row = await dal.get("SELECT value FROM settings WHERE key = 'jwt_secret'");
  if (row) return row.value;
  const secret = crypto.randomBytes(32).toString('hex');
  await dal.run('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)', 'jwt_secret', secret);
  console.log('[Auth] Сгенерирован новый JWT-секрет (сохранён в settings). Все существующие сессии сброшены.');
  return secret;
}

// Секрет читается из базы асинхронно, поэтому index.js вызывает init() до старта
let SECRET = null;
async function init() { SECRET = await getSecret(); }
const EXPIRES_IN = '60d';

function signToken(payload) {
  return jwt.sign(payload, SECRET, { expiresIn: EXPIRES_IN });
}

function verifyToken(token) {
  return jwt.verify(token, SECRET);
}

// Короткоживущий токен для промежуточного шага 2FA при входе в админ-панель
// (настройка/проверка кода) — НЕ полноценная сессия. purpose обязателен и
// проверяется в resolveUser(), чтобы этот токен нельзя было подсунуть как
// обычный Bearer-токен и обойти 2FA.
function signChallengeToken(userId, purpose) {
  return jwt.sign({ id: userId, purpose }, SECRET, { expiresIn: '10m' });
}

function verifyChallengeToken(token, expectedPurpose) {
  const payload = jwt.verify(token, SECRET);
  if (payload.purpose !== expectedPurpose) throw new Error('Wrong challenge purpose');
  return payload;
}

// Пропуск для картинок GIF, которые идут через сервер: <img> и <video> не умеют слать заголовок входа, поэтому он стоит
// в адресе. Открывает только их (purpose), а чтобы кэш картинок не сбрасывался при каждом входе, неделю не меняется
function signGifTicket(userId) {
  const week = 7 * 86400, iat = Math.floor(Date.now() / 1000 / week) * week;
  return jwt.sign({ id: userId, purpose: 'gif', iat, exp: iat + 2 * week }, SECRET);
}

// Сверяем пользователя с БД на каждый запрос: удалённый пользователь или
// разжалованный админ теряет доступ сразу, а не когда истечёт 7-дневный токен.
// Заодно display_name/is_admin всегда актуальны, а не заморожены в токене.
// Причина отказа нужна клиенту: по временной ошибке связи он не должен
// разлогинивать пользователя, а по отзыву или блокировке — обязан.
class AuthError extends Error {
  constructor(code) { super(code); this.code = code; }
}

async function resolveUser(token) {
  const payload = verifyToken(token);
  // Токен-вызов 2FA (purpose: totp_setup/totp_verify) — не настоящая сессия,
  // иначе его можно было бы подсунуть сюда как Bearer-токен и обойти 2FA целиком
  if (payload.purpose) throw new AuthError('invalid');
  const user = await dal.get('SELECT id, username, display_name, is_admin, is_manager, banned, must_change_password, sessions_valid_from, is_bot, totp_required, pw_version, pw_keep FROM users WHERE id = ?', payload.id);
  if (!user) throw new AuthError(payload.guest ? 'guest_expired' : 'user_not_found');   // гостя по окончании срока удаляют целиком
  // Гость (is_bot = 3): доступ только пока действует его ссылка; о закрытии клиент узнаёт по коду guest_expired
  if (user.is_bot === 3) {
    const g = await dal.get('SELECT chat_id, expires_at, revoked_at, ended_at, device_hash FROM guest_links WHERE guest_user_id = ?', user.id);
    if (!g || g.revoked_at || g.ended_at || g.expires_at <= Math.floor(Date.now() / 1000)) throw new AuthError('guest_expired');
    // Привязку сбросили или ссылку занял другой: токен прежнего устройства не действует (у токенов прежних версий метки нет)
    if (!g.device_hash || (payload.dh && !g.device_hash.startsWith(payload.dh))) throw new AuthError('guest_expired');
    return { ...user, is_admin: false, must_change_password: false, is_guest: true, guest_chat_id: g.chat_id };
  }
  // Токен, выданный боту или человеку другого сервера (раньше им можно было задать пароль и войти), не действует
  if (require('./spaces').noLogin(user.is_bot)) throw new AuthError('user_not_found');
  if (user.banned) throw new AuthError('banned');
  // iat в секундах, как и отметка. Сравнение нестрогое: токен, выданный в ту же
  // секунду, что и отзыв, тоже считаем отозванным — иначе он проскочит
  if (user.sessions_valid_from && payload.iat <= user.sessions_valid_from) throw new AuthError('revoked');
  // Пароль сменили — токены, выданные под старый, закрыты. Исключение — тот, с которым человек сам его сменил (pw_keep).
  // Токены устройств (dk) закрываются вместе с их ключами, см. ниже
  if (!payload.dk && (payload.pv || 0) !== (user.pw_version || 0) && tokenHash(token) !== user.pw_keep) throw new AuthError('revoked');
  // Токен, выданный устройству по его ключу (dk — номер ключа): ключ отозван — токен тоже закрыт (см. devices.js)
  if (payload.dk && !(await require('./devices').alive(payload.dk))) throw new AuthError('revoked');
  return { ...user, is_admin: !!user.is_admin, is_manager: !user.is_admin && !!user.is_manager, is_service: user.is_bot === require('./spaces').SERVICE, must_change_password: !!user.must_change_password, dk: payload.dk || null, mfa: !!payload.mfa, totp_required: !!user.totp_required, pw_version: user.pw_version || 0 };
}

const tokenHash = token => crypto.createHash('sha256').update(String(token)).digest('hex');

// Служебному администратору открыто только то, чем пользуется панель администрирования; всё остальное (чат) закрыто по умолчанию.
// Новый запрос панели вне /api/admin нужно добавить сюда
const PANEL_ROUTES = [
  ['POST', /^\/api\/users$/],
  ['PATCH', /^\/api\/users\/\d+(\/password)?$/],
  ['DELETE', /^\/api\/users\/\d+$/],
  ['POST', /^\/api\/users\/me\/password$/],
  ['DELETE', /^\/api\/chats\/admin\/\d+(\/messages)?$/],
  ['GET', /^\/api\/push\/subscriptions$/],
  ['GET', /^\/api\/users\/avatars\/index$/],
  ['DELETE', /^\/api\/push\/subscriptions\/\d+$/],
  ['POST', /^\/api\/push\/test\/\d+$/],
];
function panelAllowed(req) {
  const path = (req.baseUrl + req.path).replace(/\/+$/, '');
  if (/^\/api\/admin(\/|$)/.test(path)) return true;
  return PANEL_ROUTES.some(([m, re]) => m === req.method && re.test(path));
}

const SERVICE_TEXT = 'Это служебная учётная запись: вход только в панель администрирования';

// Пока пароль по умолчанию не сменён, токен даёт доступ только к смене пароля и обновлению токена
const PASSWORD_CHANGE_ALLOWED = new Set(['/api/auth/refresh', '/api/users/me/password']);

async function authMiddleware(req, res, next) {
  const header = req.headers['authorization'];
  if (!header) return res.status(401).json({ error: 'No token', code: 'no_token' });
  const token = header.replace('Bearer ', '');
  try {
    req.user = await resolveUser(token);
    if (req.user.must_change_password && !PASSWORD_CHANGE_ALLOWED.has(req.baseUrl + req.path)) {
      return res.status(403).json({ error: 'Сначала смените пароль', code: 'must_change_password' });
    }
  } catch (e) {
    // code разделяет «сессия больше не действует» и «срок истёк»: по первому
    // клиент выходит, по второму сначала пробует продлить токен
    const code = e.code || (e.name === 'TokenExpiredError' ? 'expired' : 'invalid');
    return res.status(401).json({ error: e.message, code });
  }
  // Код revoked: клиент чата, в котором ещё осталась сессия такой записи, по нему выходит
  if (req.user.is_service && !panelAllowed(req)) return res.status(401).json({ error: SERVICE_TEXT, code: 'revoked' });
  // Гостю открыт только короткий список запросов (см. guest.js): остальное закрыто по умолчанию
  if (req.user.is_guest && !require('./guest').httpAllowed(req)) return res.status(403).json({ error: 'Недоступно гостю', code: 'guest_forbidden' });
  next();
}

// Если у учётной записи включена двухфакторная защита, админские действия доступны только по токену, выданному
// после кода: иначе вход «как в чат» (без context: 'admin') давал бы полный доступ к API админки по одному паролю
function mfaMissing(req, res) {
  if (!req.user?.totp_required || req.user.mfa) return false;
  res.status(401).json({ error: 'Войдите в админку с кодом подтверждения', code: 'mfa_required' });
  return true;
}

function adminMiddleware(req, res, next) {
  if (!req.user?.is_admin) return res.status(403).json({ error: 'Forbidden' });
  if (mfaMissing(req, res)) return;
  next();
}

// Менеджер — урезанный админ: is_admin у него ложь, чтобы он не получил обход изоляции
// пространств и прочие права админа. Доступ к админке открывает staffMiddleware,
// а что именно ему можно — решает managerGate в routes/admin.js (запрещено всё, чего нет в списке).
function staffMiddleware(req, res, next) {
  if (!req.user?.is_admin && !req.user?.is_manager) return res.status(403).json({ error: 'Forbidden' });
  if (mfaMissing(req, res)) return;
  next();
}

async function wsAuth(token) {
  const user = await resolveUser(token);
  if (!user) throw new Error('User not found');
  if (user.is_service) throw new AuthError('revoked');   // панель администрирования соединением чата не пользуется
  return user;
}

// Токен гостя действует ровно до конца ссылки
function signGuestToken(payload, ttlSec) { return jwt.sign(payload, SECRET, { expiresIn: Math.max(1, Math.floor(ttlSec)) }); }

module.exports = { SERVICE_TEXT, init, signToken, signGuestToken, verifyToken, signChallengeToken, verifyChallengeToken, signGifTicket, authMiddleware, adminMiddleware, staffMiddleware, mfaMissing, resolveUser, tokenHash, wsAuth, AuthError };
