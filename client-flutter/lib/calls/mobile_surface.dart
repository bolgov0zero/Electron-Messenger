// Звонок на телефоне: отдельных окон нет, поэтому тот же движок и те же экраны, что в окнах звонка на компьютере,
// живут в этом же приложении — поверх переписки. Сообщения «окно ↔ главное окно» идут напрямую (bridge.dart).
import 'package:flutter/services.dart';
import '../smoke.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:livekit_client/livekit_client.dart' show AudioManager;
import 'package:material_ui/material_ui.dart';

import '../core/calls.dart';
import '../core/flag.dart';
import '../platform/diag.dart';
import '../ui/app.dart' show appNavigator;
import '../ui/design/icons.dart';
import '../ui/design/tokens.dart';
import 'bridge.dart';
import 'call_engine.dart';
import 'call_theme.dart';
import 'call_window.dart';
import 'incoming_window.dart';

enum _Shown { none, full, small }

class MobileCallSurface implements CallSurface {
  MobileCallSurface({this.log}) {
    HttpOverrides.global = _certs;
    unawaited(toMain.setMethodCallHandler(_fromCall));
  }

  final void Function(String message)? log;
  final _certs = PinnedCerts();
  CallEngine? _engine;
  final _engineReady = ValueNotifier<CallEngine?>(null);
  Calls? _owner, _incomingOwner;
  OverlayEntry? _call, _ringing;
  final _shown = ValueNotifier(_Shown.none);
  IncomingController? _incoming;

  Future<dynamic> _fromCall(dynamic call) async {
    final data = asMap(call.arguments);
    switch (call.method) {
      case 'state':
        _owner?.onWindowState(data);
        if (data['phase'] == 'closed') {
          _owner = null;
          _remove();
        }
      case 'action':
        final owner = _incomingOwner;
        final action = data['action'];
        _incomingOwner = null;
        _ringing?.remove();
        _ringing = null;
        if (owner == null) break;
        if (action == 'decline') {
          owner.decline();
        } else {
          unawaited(owner.accept(action == 'accept-video'));
        }
      case 'avatar':
        final id = (data['id'] as num?)?.toInt() ?? 0;
        final path = await _owner?.avatarFile?.call('users', id);
        if (path != null && _owner != null) command({'cmd': 'avatar', 'id': id, 'path': path});
      case 'log':
        log?.call('${data['error'] == true ? 'ОШИБКА · ' : ''}Звонок: ${data['text']}');
      case 'error':
        Diag.current?.error('Звонок, ${data['where']}', '${data['error']}', data['stack'], 'Звонок');
    }
    return true;
  }

  OverlayState? get _overlay => appNavigator.currentState?.overlay;

  @override
  Future<bool> open(Calls owner, Map<String, dynamic> init) async {
    if (_owner != null && _owner != owner && _owner!.call != null) return false;
    final overlay = _overlay;
    if (overlay == null) return false;
    _owner = owner;
    final engine = _engine ??= CallEngine(_certs, media: !(smokeEnabled && Platform.environment['CHAT_SMOKE_NOMEDIA'] == '1'));
    _engineReady.value = engine;
    FocusManager.instance.primaryFocus?.unfocus();
    _shown.value = _Shown.full;
    if (_call == null) overlay.insert(_call = OverlayEntry(builder: _callLayer));
    final video = flag(init['video']);
    // Соединение идёт своим ходом: тот, кто открыл звонок, ждать его не должен
    unawaited(engine.open(init).then((_) => AudioManager.instance.setSpeakerOutputPreferred(video)).catchError((Object e) {
      log?.call('ОШИБКА · Звонок: $e');
    }));
    return true;
  }

  @override
  void command(Map<String, dynamic> command) {
    if (command['cmd'] == 'show') {
      _shown.value = _Shown.full;
      return;
    }
    unawaited(_engine?.command(command));
  }

  void _remove() {
    _shown.value = _Shown.none;
    _call?.remove();
    _call = null;
  }

  @override
  void close() {
    _owner = null;
    _remove();
    unawaited(_engine?.close());
  }

  @override
  void showIncoming(Calls owner, Map<String, dynamic> info) {
    final overlay = _overlay;
    if (overlay == null) return;
    _incomingOwner = owner;
    final controller = _incoming ??= IncomingController();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_ringing == null) overlay.insert(_ringing = OverlayEntry(builder: _incomingLayer));
    unawaited(controller.show(info));
  }

  @override
  void hideIncoming(Calls owner) {
    if (_incomingOwner != null && _incomingOwner != owner) return;
    _incomingOwner = null;
    _ringing?.remove();
    _ringing = null;
    unawaited(_incoming?.hide());
  }

  Widget _callLayer(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_shown, _engine]),
        builder: (context, _) {
          final engine = _engine!;
          final theme = engine.init?['theme'] as Map?;
          // Экран звонка на iPhone всегда тёмный
          final colors = CallColors(true, '${theme?['accent'] ?? ''}');
          if (_shown.value != _Shown.full || engine.init == null) return const SizedBox.shrink();
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Material(
              color: colors.modalBg,
              child: CallView(engine: engine, colors: colors, onMinimize: () => _shown.value = _Shown.small),
            ),
          );
        },
      );

  Widget _incomingLayer(BuildContext context) => ListenableBuilder(
        listenable: _incoming!,
        builder: (context, _) {
          if (_incoming!.info == null) return const SizedBox.shrink();
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Material(type: MaterialType.transparency, child: PhoneIncoming(controller: _incoming!)),
          );
        },
      );
}

/// Высота полосы свёрнутого звонка под часами и на сколько ниже неё тает цвет.
const _barHeight = 40.0, _barFade = 18.0;
/// На сколько сдвигается приложение: чуть больше полосы, чтобы затухание не ложилось на кнопки шапки.
const _barPush = _barHeight + 8;

/// Свёрнутый звонок: полоса под часами, нажатие возвращает. Приложение под ней сдвигается вниз, а не перекрывается —
/// поэтому это обёртка всего приложения, а не слой поверх него.
class CallBarHost extends StatelessWidget {
  const CallBarHost({super.key, required this.surface, required this.child});

  final MobileCallSurface surface;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([surface._shown, surface._engineReady]),
        builder: (context, _) {
          final media = MediaQuery.of(context);
          final engine = surface._engineReady.value;
          final small = surface._shown.value == _Shown.small && engine != null;
          // Дерево одно и то же в обоих состояниях: иначе при сворачивании приложение собиралось бы заново
          return Stack(children: [
            MediaQuery(
              data: small
                  ? media.copyWith(padding: media.padding.copyWith(top: media.padding.top + _barPush), viewPadding: media.viewPadding.copyWith(top: media.viewPadding.top + _barPush))
                  : media,
              child: child,
            ),
            if (small)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: CallBar(engine: engine, onOpen: () => surface._shown.value = _Shown.full),
              ),
          ]);
        },
      );
}

class CallBar extends StatelessWidget {
  const CallBar({super.key, required this.engine, required this.onOpen});

  final CallEngine engine;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: engine,
        builder: (context, _) {
          final name = engine.peerName.isEmpty ? (engine.group ? 'Группа' : 'Звонок') : engine.peerName;
          final top = MediaQuery.paddingOf(context).top;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Material(
              type: MaterialType.transparency,
              child: SizedBox(
                height: top + _barHeight + _barFade,
                child: Stack(children: [
                  // Цвет не обрывается краем, а тает в приложении под полосой
                  Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _BarPaint(top + _barHeight - 12)))),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: top + _barHeight,
                    child: Semantics(
                      button: true,
                      label: 'Вернуться к звонку',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onOpen,
                        child: Padding(
                          padding: EdgeInsets.only(top: top),
                          child: Row(children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => unawaited(engine.setMicrophone(!engine.mic)),
                              child: SizedBox(width: 52, height: _barHeight, child: Center(child: Ic(engine.mic ? AppIcon.mic : micOffIcon, size: 19, color: Colors.white))),
                            ),
                            Expanded(
                              child: Text('$name · ${engine.status}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  textScaler: TextScaler.noScaling,
                                  style: tabular(uiText(14, 700, Colors.white, line: 18))),
                            ),
                            const SizedBox(width: 52, child: Center(child: Ic(AppIcon.phone, size: 18, color: Colors.white))),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      );
}

/// Зелёный фон полосы: слева направо два цвета, а ниже [solid] плавно прозрачнеет.
class _BarPaint extends CustomPainter {
  const _BarPaint(this.solid);

  final double solid;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());
    canvas.drawRect(rect, Paint()..shader = ui.Gradient.linear(rect.centerLeft, rect.centerRight, const [Color(0xFF2AA86A), Color(0xFF2A8FA8)]));
    canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(Offset(0, solid), Offset(0, size.height),
              const [Color(0xFFFFFFFF), Color(0xB8FFFFFF), Color(0x45FFFFFF), Color(0x00FFFFFF)], const [0, .35, .7, 1]));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BarPaint old) => old.solid != solid;
}
