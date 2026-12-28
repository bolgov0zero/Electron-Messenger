// Смайлы панели и слова для поиска — из файла веб-клиента (server/src/public/chat/emoji-data.js) в assets/emoji.json.
//   node tool/make_emoji_data.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import vm from 'node:vm';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const context = vm.createContext({});
vm.runInContext(readFileSync(join(root, '..', 'server', 'src', 'public', 'chat', 'emoji-data.js'), 'utf8') + ';globalThis.data = { groups: EMOJI_GROUPS, keywords: EMOJI_KEYWORDS };', context);
const { groups, keywords } = context.data;
writeFileSync(join(root, 'assets', 'emoji.json'), JSON.stringify({ groups: groups.map(g => ({ key: g.key, name: g.name, items: g.items })), keywords }));
console.log(`смайлов: ${groups.reduce((n, g) => n + g.items.length, 0)}`);
