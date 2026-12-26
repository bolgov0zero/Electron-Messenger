// Прототип этапа 0 (docs/FLUTTER_MIGRATION_PLAN.md): черновой код для проверок «работает или нет».
// Не основа будущего клиента: его потом выбрасываем.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'core/emoji_font.dart';
import 'probes/call_probe.dart';
import 'probes/composer_probe.dart';
import 'probes/emoji_probe.dart';
import 'probes/feed_probe.dart';
import 'probes/window_probe.dart';

// Служебные переменные окружения для замеров без участия человека:
// PROBE_INDEX — какую пробу открыть, PROBE_T0 — время запуска (мс), PROBE_SHOT — сохранить снимок окна и выйти
final env = Platform.environment;
final _shotKey = GlobalKey();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = certPins; // до первого соединения, см. PinnedCerts
  await loadClientEmoji();
  // Второе окно запускает тот же main: по аргументу понимаем, что рисовать
  final window = await WindowController.fromCurrentEngine();
  if (window.arguments == incomingWindowArgument) {
    runApp(const IncomingCallApp());
    return;
  }
  runApp(RepaintBoundary(key: _shotKey, child: const ProbeApp()));
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    final t0 = int.tryParse(env['PROBE_T0'] ?? '');
    if (t0 != null) stdout.writeln('PROBE_START ${DateTime.now().millisecondsSinceEpoch - t0} мс до первого кадра');
    final shot = env['PROBE_SHOT'];
    if (shot == null) return;
    await Future<void>.delayed(Duration(seconds: int.tryParse(env['PROBE_WAIT'] ?? '') ?? 4));
    final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File(shot).writeAsBytesSync(png!.buffer.asUint8List());
    exit(0);
  });
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  List<String>? get _emojiFallback => clientEmojiLoaded ? emojiFamilies : null;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Electron — прототип',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
            colorSchemeSeed: const Color(0xFF1DA88C), scaffoldBackgroundColor: const Color(0xFFECE9E4), fontFamilyFallback: _emojiFallback),
        darkTheme: ThemeData(
            colorSchemeSeed: const Color(0xFF29D6B8),
            brightness: Brightness.dark,
            scaffoldBackgroundColor: const Color(0xFF10161D),
            fontFamilyFallback: _emojiFallback),
        home: const ProbeHome(),
      );
}

class ProbeHome extends StatefulWidget {
  const ProbeHome({super.key});

  @override
  State<ProbeHome> createState() => _ProbeHomeState();
}

class _ProbeHomeState extends State<ProbeHome> {
  int _index = int.tryParse(env['PROBE_INDEX'] ?? '') ?? 0;

  static const _probes = <(String, IconData, Widget)>[
    ('Поле ввода', Icons.edit_outlined, ComposerProbe()),
    ('Эмодзи', Icons.emoji_emotions_outlined, EmojiProbe()),
    ('Лента', Icons.forum_outlined, FeedProbe()),
    ('Окна', Icons.picture_in_picture_outlined, WindowProbe()),
    ('Звонок', Icons.call_outlined, CallProbe()),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            destinations: [for (final p in _probes) NavigationRailDestination(icon: Icon(p.$2), label: Text(p.$1))],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _probes[_index].$3),
        ]),
      );
}
