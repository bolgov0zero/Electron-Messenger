'use strict';
// Прежние установщики оставляли в журнале установки пароль PostgreSQL, а сам журнал читал любой пользователь машины.
// При запуске сервера (он работает от root) закрываем журнал и вымарываем пароль.
const fs = require('fs');

const FILE = process.env.ELECTRON_INSTALL_LOG || '/var/log/electron-install.log';

function clean(file = FILE) {
  try {
    fs.chmodSync(file, 0o600);
    const text = fs.readFileSync(file, 'utf8');
    const safe = text.replace(/("password":")(?!\*\*\*")(?:\\.|[^"\\])*"/g, '$1***"');
    if (safe === text) return false;
    fs.writeFileSync(file, safe);
    console.warn(`[Старт] из ${file} убран пароль базы данных. Его могли прочитать другие пользователи этой машины — смените пароль роли PostgreSQL`);
    return true;
  } catch { return false; }   // файла нет или прав не хватает
}

module.exports = { clean };
