// Снимает эталон с нынешнего клиента, запущенного с --remote-debugging-port=9333 и отдельным --user-data-dir:
//   node tool/design_reference.mjs login .testdata/accounts.json   — войти тестовой записью (только локальный сервер)
//   node tool/design_reference.mjs shot эталон.png light|dark      — снимок W×H (по умолчанию 1100×720) с двойной плотностью
//   node tool/design_reference.mjs eval файл.js light|dark         — выполнить выражение на странице (размеры, стили)
// Затем снимок нового клиента (lib/smoke.dart, CHAT_SMOKE_SHOT) сверяется: tool/design_diff.swift.
import { writeFileSync, readFileSync } from 'node:fs';
const targets = await (await fetch('http://127.0.0.1:9333/json')).json();
const page = targets.find(t => t.type === 'page' && /src\/index\.html/.test(t.url));
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise(ok => { ws.onopen = ok; });
let id = 0;
const send = (method, params) => new Promise(ok => { const my = ++id; ws.addEventListener('message', function f(e) { const m = JSON.parse(e.data); if (m.id === my) { ws.removeEventListener('message', f); ok(m); } }); ws.send(JSON.stringify({ id: my, method, params })); });
const evaluate = async expression => { const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }); return r.result?.result?.value ?? r.result?.exceptionDetails?.exception?.description; };
// Окно всегда 1100×720 при двойной плотности — так же снимается и клиент на Flutter
const prepare = async scheme => {
  await send('Emulation.setDeviceMetricsOverride', { width: Number(process.env.W || 1100), height: Number(process.env.H || 720), deviceScaleFactor: 2, mobile: false });
  await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
  await new Promise(ok => setTimeout(ok, 900));
};
const [action, a, b] = process.argv.slice(2);
if (action === 'shot') {
  await prepare(b || 'light');
  const r = await send('Page.captureScreenshot', { format: 'png' });
  writeFileSync(a, Buffer.from(r.result.data, 'base64'));
} else if (action === 'eval') {
  await prepare(b || 'light');
  console.log(await evaluate(readFileSync(a, 'utf8')));
} else if (action === 'login') {
  const acc = JSON.parse(readFileSync(a, 'utf8'));
  await evaluate(`(async () => { for (const [i, v] of [['l-server','127.0.0.1:3900'],['l-username','anna'],['l-password',${JSON.stringify(acc.users.anna)}]]) { const e = document.getElementById(i); e.value = v; e.dispatchEvent(new Event('input', { bubbles: true })); } document.getElementById('l-btn').click(); await new Promise(r => setTimeout(r, 3500)); })()`);
}
ws.close();
