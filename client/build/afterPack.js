'use strict';
// macOS: сборка не подписывается сертификатом, но с Electron 42 уведомления идут через UNNotification,
// а он отказывает приложению без подписи (UNErrorDomain error 1). Подписываем весь бандл «на месте» (ad-hoc).
const { execFileSync } = require('child_process');
const path = require('path');

exports.default = async function afterPack(context) {
  if (context.electronPlatformName !== 'darwin') return;
  const app = path.join(context.appOutDir, `${context.packager.appInfo.productFilename}.app`);
  execFileSync('codesign', ['--force', '--deep', '--sign', '-', app], { stdio: 'inherit' });
  execFileSync('codesign', ['--verify', '--deep', app], { stdio: 'inherit' });
};
