// Звонок на телефоне: отдельных окон нет, поэтому тот же движок и те же экраны, что в окнах звонка на компьютере,
// живут в этом же приложении — поверх переписки. Сообщения «окно ↔ главное окно» идут напрямую (bridge.dart).
import 'package:flutter/services.dart';
import '../smoke.dart';
import 'dart:async';
import 'dart:io';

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
          if (_shown.value == _Shown.small) return _pill(context, engine, colors);
          if (_shown.value == _Shown.none || engine.init == null) return const SizedBox.shrink();
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Material(
              color: colors.modalBg,
              child: SafeArea(child: CallView(engine: engine, colors: colors, onMinimize: () => _shown.value = _Shown.small)),
            ),
          );
        },
      );

  /// Свёрнутый звонок: плашка сверху, нажатие возвращает.
  Widget _pill(BuildContext context, CallEngine engine, CallColors colors) => Positioned(
        top: MediaQuery.paddingOf(context).top + 2,
        left: 0,
        right: 0,
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: GestureDetector(
              onTap: () => _shown.value = _Shown.full,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: colors.accentFill, borderRadius: BorderRadius.circular(99), boxShadow: colors.popShadow),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Ic(AppIcon.phone, size: 14, color: Colors.white),
                  const SizedBox(width: 8),
                  Text('Вернуться к звонку · ${engine.status}', style: tabular(uiText(12.5, 700, Colors.white, line: 16)), textScaler: TextScaler.noScaling),
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _incomingLayer(BuildContext context) => ListenableBuilder(
        listenable: _incoming!,
        builder: (context, _) {
          final info = _incoming!.info;
          if (info == null) return const SizedBox.shrink();
          final theme = info['theme'] as Map?;
          final colors = CallColors(flag(theme?['dark']), '${theme?['accent'] ?? ''}');
          return Material(
            type: MaterialType.transparency,
            child: Stack(children: [
              Positioned.fill(child: ColoredBox(color: colors.scrim)),
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: IncomingCard(controller: _incoming!, colors: colors)),
                  ),
                ),
              ),
            ]),
          );
        },
      );
}
