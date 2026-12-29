// Пометка сообщения о звонке (messages.call_info): по ней приложения рисуют запись блоком, а не пузырём. Текст сообщения
// остаётся прежним — его показывают старые версии, список чатов, поиск и уведомления
const RESULTS = ['ok', 'cancelled', 'declined', 'missed'];
const MAX = 7 * 86400;

// Только известные поля: пометка приходит и с другого сервера
function clean(x) {
  if (!x || typeof x !== 'object' || !RESULTS.includes(x.result)) return null;
  return { video: !!x.video, group: !!x.group, result: x.result, duration: Math.max(0, Math.min(MAX, Math.floor(Number(x.duration) || 0))) };
}
const parse = text => { try { return clean(JSON.parse(text)); } catch { return null; } };

const fmtDur = s => { const m = Math.floor(s / 60), h = Math.floor(m / 60); return (h ? h + ':' + String(m % 60).padStart(2, '0') : String(m)) + ':' + String(s % 60).padStart(2, '0'); };
// Текст нейтральный, потому что один и тот же для обоих: «Звонок без ответа», «Видеозвонок · 2:14»
function textOf({ video, group, result, duration }) {
  if (result !== 'ok') return { declined: 'Звонок отклонён', missed: 'Звонок без ответа', cancelled: 'Звонок отменён' }[result] || null;
  const kind = group ? (video ? 'Групповой видеозвонок' : 'Групповой аудиозвонок') : (video ? 'Видеозвонок' : 'Аудиозвонок');
  return kind + ' · ' + fmtDur(duration);
}

// Записи прежних версий помечаются один раз по журналу звонков: тот же чат, тот же звонящий, тот же текст и время.
// Обычное сообщение с такими словами под это не подпадает. Чего в журнале уже нет — остаётся пузырём
async function markOld(dal) {
  if (await dal.get("SELECT 1 AS x FROM settings WHERE key = 'call_notes_marked'")) return 0;
  const calls = await dal.all('SELECT chat_id, caller_id, video, started_at, answered, duration, reason, kind FROM call_log WHERE chat_id IS NOT NULL AND caller_id IS NOT NULL ORDER BY started_at');
  let marked = 0;
  for (const c of calls) {
    const group = c.kind !== 'direct';
    const info = clean({ video: !!c.video, group, result: group || c.answered ? 'ok' : c.reason, duration: c.answered ? c.duration : 0 });
    if (!info || (info.result === 'ok' && info.duration < (group ? 3 : 1))) continue;
    const end = c.started_at + (c.duration || 0);   // до ответа ещё шли гудки, в группе — ожидание второго
    const m = await dal.get('SELECT id FROM messages WHERE chat_id = ? AND sender_id = ? AND call_info IS NULL AND iv IS NULL AND text = ? AND sent_at BETWEEN ? AND ? ORDER BY sent_at LIMIT 1',
      c.chat_id, c.caller_id, textOf(info), end - 5, end + (group ? 600 : 120));
    if (!m) continue;
    await dal.run('UPDATE messages SET call_info = ? WHERE id = ?', JSON.stringify(info), m.id);
    marked++;
  }
  await dal.run("INSERT INTO settings (key, value) VALUES ('call_notes_marked', '1')");
  return marked;
}

module.exports = { clean, parse, textOf, markOld };
