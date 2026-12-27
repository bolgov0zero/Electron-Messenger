import 'dart:io';

import 'package:electron_messenger/core/electron_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  final sep = Platform.pathSeparator;
  File file(String path) => File('${root.path}$sep${path.replaceAll('/', sep)}')
    ..createSync(recursive: true)
    ..writeAsStringSync('x');
  bool exists(String path) => FileSystemEntity.typeSync('${root.path}$sep${path.replaceAll('/', sep)}', followLinks: false) != FileSystemEntityType.notFound;

  setUp(() async => root = await Directory.systemTemp.createTemp('cleanup'));
  tearDown(() => root.delete(recursive: true));

  test('в папке прежнего клиента остаётся только вход', () async {
    const kept = [
      'accounts.json', 'Local State', 'session.bin', 'session.amw0fvy86.bin', 'device_key.bin.moved',
      'device_key.amw0fvy86.bin.moved', 'secret_device.bin', 'secret_keys.bin', 'secret_keys.x1.bin',
    ];
    const gone = ['Cache/data_0', 'Local Storage/leveldb/1.log', 'Partitions/acc-1/Cookies', 'diag.log', 'app-settings.json', 'window-bounds.json', 'Preferences', 'session.bin.tmp'];
    for (final path in [...kept, ...gone]) {
      file(path);
    }
    expect(await cleanElectronData(root), isTrue);
    expect([for (final path in kept) if (!exists(path)) path], isEmpty);
    expect([for (final path in gone) if (exists(path)) path], isEmpty);
    expect(exists('Cache'), isFalse);
    expect(await cleanElectronData(Directory('${root.path}$sepнет')), isTrue);
  });

  test('из пакета приложения уходит всё, чего нет в списке файлов', () async {
    const own = ['Info.plist', 'MacOS/Electron', 'Frameworks/App.framework/Versions/A/App', 'Resources/bundle.lst'];
    for (final path in own) {
      file(path);
    }
    File('${root.path}/Resources/bundle.lst').writeAsStringSync(own.join('\n'));
    const old = ['Frameworks/Electron Framework.framework/Versions/A/Electron Framework', 'Frameworks/Electron Helper.app/Contents/MacOS/Electron Helper', 'Resources/app.asar', 'Resources/ru.lproj/locale.pak'];
    for (final path in old) {
      file(path);
    }
    file('_CodeSignature/CodeResources');
    final outside = await Directory.systemTemp.createTemp('outside');
    addTearDown(() => outside.delete(recursive: true));
    File('${outside.path}/keep').writeAsStringSync('x');
    Link('${root.path}/Resources/link').createSync(outside.path);

    expect(await cleanBundle(root, executable: 'MacOS/Electron'), greaterThan(0));
    expect([for (final path in own) if (!exists(path)) path], isEmpty);
    expect([for (final path in old) if (exists(path)) path], isEmpty);
    expect(exists('Frameworks/Electron Helper.app'), isFalse);
    expect(exists('_CodeSignature/CodeResources'), isTrue);
    expect((exists('Resources/link'), File('${outside.path}/keep').existsSync()), (false, true));
  }, skip: Platform.isWindows ? 'пакет есть только на macOS' : false);

  test('без списка или без своего исполняемого файла пакет не трогается', () async {
    file('Resources/app.asar');
    expect(await cleanBundle(root, executable: 'MacOS/Electron'), 0);
    file('Resources/bundle.lst').writeAsStringSync('Info.plist');
    expect(await cleanBundle(root, executable: 'MacOS/Electron'), 0);
    expect(exists('Resources/app.asar'), isTrue);
  });
}
