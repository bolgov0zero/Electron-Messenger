// Уборка после перехода с клиента на Electron: от него остаётся только то, чем он входил.
// Папка данных чистится после удачного переноса. На macOS обновление копирует новый клиент поверх прежнего,
// поэтому из пакета приложения убирается и всё, чего нет в списке его файлов. На Windows и Linux файлы
// прежней программы убирают сами установщики.
import 'dart:io';

/// Вход, ключи и номер устройства; «Local State» — ключ, которым эти файлы открываются на Windows.
bool keptFromElectron(String name) =>
    name == 'accounts.json' || name == 'Local State' || RegExp(r'^(session|device_key|secret_device|secret_keys)(\.[\w-]+)?\.bin(\.moved)?$').hasMatch(name);

String _name(FileSystemEntity entity) => entity.path.substring(entity.parent.path.length + 1);

/// Удалить из папки прежнего клиента всё, кроме входа. true — лишнего не осталось.
Future<bool> cleanElectronData(Directory dir, {void Function(String message)? log}) async {
  if (!await dir.exists()) return true;
  var clean = true, removed = 0;
  try {
    for (final entity in await dir.list(followLinks: false).toList()) {
      if (keptFromElectron(_name(entity))) continue;
      try {
        await entity.delete(recursive: true);
        removed++;
      } on FileSystemException catch (e) {
        // Занят ещё не закрывшимся прежним клиентом — уберём при следующем запуске
        clean = false;
        log?.call('Перенос: Уборка — ${_name(entity)} не удалён: ${e.message}');
      }
    }
  } on FileSystemException catch (e) {
    log?.call('Перенос: Уборка — папка прежнего клиента не прочитана: ${e.message}');
    return false;
  }
  if (removed > 0) log?.call('Перенос: Уборка — из папки прежнего клиента удалено: $removed');
  return clean;
}

/// Список файлов пакета macOS относительно Contents; его кладёт installer/macos.sh.
const bundleList = 'Resources/bundle.lst';

/// Убрать из Contents всё, чего нет в списке. Без списка, в котором есть [executable], не трогается ничего.
Future<int> cleanBundle(Directory contents, {required String executable, void Function(String message)? log}) async {
  final Set<String> own;
  try {
    own = (await File('${contents.path}/$bundleList').readAsLines()).where((line) => line.isNotEmpty).toSet();
  } on FileSystemException {
    return 0;
  }
  if (!own.contains(executable)) return 0;
  // Каталоги, в которых лежат свои файлы, не трогаются
  final folders = <String>{};
  for (final path in own) {
    for (var at = path.indexOf('/'); at >= 0; at = path.indexOf('/', at + 1)) {
      folders.add(path.substring(0, at));
    }
  }
  var removed = 0;
  Future<void> walk(Directory folder) async {
    for (final entity in await folder.list(followLinks: false).toList()) {
      final path = entity.path.substring(contents.path.length + 1);
      // Подпись появляется после составления списка
      if (own.contains(path) || path.split('/').contains('_CodeSignature') || path == 'CodeResources') continue;
      if (entity is Directory && folders.contains(path)) {
        await walk(entity);
        continue;
      }
      try {
        await entity.delete(recursive: true);
        removed++;
      } on FileSystemException catch (e) {
        log?.call('Перенос: Уборка — $path не удалён: ${e.message}');
      }
    }
  }

  try {
    await walk(contents);
  } on FileSystemException catch (e) {
    log?.call('Перенос: Уборка пакета приложения не прошла: ${e.message}');
  }
  if (removed > 0) log?.call('Перенос: Уборка — из приложения удалены остатки прежнего клиента: $removed');
  return removed;
}
