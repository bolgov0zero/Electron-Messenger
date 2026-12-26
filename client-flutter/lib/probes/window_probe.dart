// Проба второго окна: входящий звонок — маленькое окно поверх всех, не крадущее фокус и не попадающее в показ экрана,
// и передача нажатия обратно в главное окно. Само окно настраивается нативным кодом (macos/Runner/MainFlutterWindow.swift):
// window_manager привязывается к активному окну и для второго окна не годится. Такой же код — в windows/runner и linux/runner.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

const incomingWindowArgument = 'incoming-call';
// Один слушатель (главное окно), вызывать могут другие окна. В режиме по умолчанию канал парный и вызов не проходит
const _actions = WindowMethodChannel('probe/call-actions', mode: ChannelMode.unidirectional);
const _native = MethodChannel('probe/window');

class WindowProbe extends StatefulWidget {
  const WindowProbe({super.key});

  @override
  State<WindowProbe> createState() => _WindowProbeState();
}

class _WindowProbeState extends State<WindowProbe> {
  final _log = <String>[];
  WindowController? _incoming;

  void _add(String line) {
    stdout.writeln('PROBE_WINDOW $line');
    if (mounted) setState(() => _log.add(line));
  }

  @override
  void initState() {
    super.initState();
    _actions.setMethodCallHandler((call) async {
      _add('главное окно получило «${call.arguments}»');
      await _incoming?.hide();
      return true;
    });
    if (Platform.environment['PROBE_WINDOW'] == '1') Future<void>.delayed(const Duration(seconds: 1), _show);
  }

  Future<void> _show() async {
    final watch = Stopwatch()..start();
    _incoming = await WindowController.create(const WindowConfiguration(arguments: incomingWindowArgument));
    _add('окно создано за ${watch.elapsedMilliseconds} мс');
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FilledButton(onPressed: _show, child: const Text('Показать входящий звонок')),
          const SizedBox(height: 16),
          for (final l in _log) Text(l),
        ]),
      );
}

/// Содержимое второго окна: у него свой экземпляр Flutter и своей памяти с главным нет.
class IncomingCallApp extends StatefulWidget {
  const IncomingCallApp({super.key});

  @override
  State<IncomingCallApp> createState() => _IncomingCallAppState();
}

class _IncomingCallAppState extends State<IncomingCallApp> {
  final _shotKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final info = await _native.invokeMapMethod<String, Object?>('asIncomingCall');
      stdout.writeln('PROBE_WINDOW настроено: $info');
      final shot = Platform.environment['PROBE_SUBSHOT'];
      if (shot == null) return;
      await Future<void>.delayed(const Duration(seconds: 1));
      final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await (await boundary.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
      File(shot).writeAsBytesSync(png!.buffer.asUint8List());
      // Нажатие «Принять» без участия человека
      await _act('accept');
    });
  }

  Future<void> _act(String action) => _actions.invokeMethod('action', action);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        key: _shotKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(colorSchemeSeed: const Color(0xFF29D6B8), brightness: Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Row(children: [
                  CircleAvatar(radius: 24, child: Text('БС')),
                  SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Борис', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text('Входящий видеозвонок…'),
                  ]),
                ]),
                const Spacer(),
                Row(children: [
                  Expanded(child: FilledButton.tonal(onPressed: () => _act('decline'), child: const Text('Отклонить'))),
                  const SizedBox(width: 8),
                  Expanded(child: FilledButton(onPressed: () => _act('accept'), child: const Text('Принять'))),
                ]),
              ]),
            ),
          ),
        ),
      );
}
