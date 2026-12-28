# Установщик Windows: сборка, файлы во временной папке, NSIS. Запускать на Windows из client-flutter.
#   installer\windows.ps1 -Version 4.0.0 [-Flutter путь] [-Makensis путь] [-Updater electron-updater.exe] [-Smoke] [-Beta]
# Без -Updater служба обновления собирается из updater\ (сюда кладёт tool/package.sh), нужен Rust
param([Parameter(Mandatory)][string]$Version, [string]$Flutter = 'flutter', [string]$Makensis = 'makensis',
      [string]$Updater = '', [switch]$Smoke, [switch]$Beta)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
$defines = @("--build-name=$Version", "--dart-define=VERSION=$Version", '--dart-define=REPLACES_ELECTRON=true')
if ($Smoke) { $defines += '--dart-define=SMOKE=true' }
if ($Beta) { $defines += '--dart-define=BETA=true' }
& $Flutter build windows --release @defines
if ($LASTEXITCODE -ne 0) { throw 'сборка не удалась' }

# Служба обновления — из исходников (updater/), чтобы в установщик не попала прежняя
if (-not $Updater) {
  $cargo = "$env:USERPROFILE\.cargo\bin\cargo.exe"
  if (-not (Test-Path $cargo)) { throw 'нет Rust: службу обновления собрать нечем (или укажите WIN_UPDATER)' }
  # Из папки службы: настройки сборки (.cargo — библиотека VC++ внутри exe) cargo ищет от текущей папки
  Push-Location updater
  & $cargo build --release --locked
  $built = $LASTEXITCODE
  Pop-Location
  if ($built -ne 0) { throw 'служба обновления не собралась' }
  $Updater = "$PWD\updater\target\release\electron-updater.exe"
}

$stage = 'build\installer\files'
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item 'build\windows\x64\runner\Release\*' $stage -Recurse
# Библиотеки для компоновки в работе приложения не нужны
Remove-Item "$stage\*.lib", "$stage\*.exp", "$stage\*.pdb" -ErrorAction SilentlyContinue
Move-Item "$stage\electron_messenger.exe" "$stage\Electron.exe"
# Библиотеки среды Visual C++ кладутся рядом: на чистой Windows их может не быть
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') { Copy-Item "$env:SystemRoot\System32\$dll" $stage }
New-Item -ItemType Directory -Force "$stage\resources\updater" | Out-Null
Copy-Item $Updater "$stage\resources\updater\electron-updater.exe"
$out = "$PWD\build\installer\Electron-Setup-$Version.exe"
& $Makensis /V2 "/DVERSION=$Version" "/DSRC=$PWD\$stage" "/DOUT=$out" installer\windows.nsi
if ($LASTEXITCODE -ne 0) { throw 'NSIS не собрал установщик' }
"установщик: $out"
