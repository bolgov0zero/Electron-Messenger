import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../platform/diag.dart';
import '../core/calls.dart';
import 'bridge.dart';

/// Окна звонка со стороны главного окна. Окна создаются один раз и дальше прячутся и показываются:
/// так надёжнее, чем каждый раз разрушать отдельный экземпляр Flutter с библиотекой звонков внутри.
class CallHost implements CallSurface {
  CallHost({this.log}) {
    unawaited(toMain.setMethodCallHandler((call) async {
      final data = asMap(call.arguments);
      switch (call.method) {
        case 'ready':
          final ready = data['kind'] == callWindowKind ? _callReady : _incomingReady;
          if (ready != null && !ready.isCompleted) ready.complete();
        case 'state':
          _owner?.onWindowState(data);
          if (data['phase'] == 'closed') _owner = null;
        case 'action':
          final owner = _incomingOwner;
          final action = data['action'];
          _incomingOwner = null;
          if (owner == null) break;
          if (action == 'decline') {
            owner.decline();
          } else {
            unawaited(owner.accept(action == 'accept-video'));
          }
        // Окно звонка просит фото участника: отдаём путь к скачанному файлу
        case 'avatar':
          final id = (data['id'] as num?)?.toInt() ?? 0;
          final path = await _owner?.avatarFile?.call('users', id);
          if (path != null && _owner != null) command({'cmd': 'avatar', 'id': id, 'path': path});
        case 'log':
          log?.call('${data['error'] == true ? 'ОШИБКА · ' : ''}Звонок: ${data['text']}');
        case 'error':
          Diag.current?.error('Окно звонка, ${data['where']}', '${data['error']}', data['stack'], 'Звонок');
      }
      return true;
    }));
  }

  final void Function(String message)? log;
  Calls? _owner, _incomingOwner;
  Completer<void>? _callReady, _incomingReady;
  var _callCreated = false, _incomingCreated = false;
  int? _callPid;

  /// Процесс окна кончился (Windows, Linux): в следующий раз запустится заново.
  void _lost(String kind) {
    if (kind == callWindowKind) {
      _callCreated = false;
      _callPid = null;
      final owner = _owner;
      _owner = null;
      owner?.onWindowState({'phase': 'error', 'error': 'Окно звонка завершилось с ошибкой'});
    } else {
      _incomingCreated = false;
      _incomingOwner = null;
    }
  }

  // Windows не даёт чужому процессу выйти вперёд сам — разрешаем своему окну звонка
  void _allowForeground() {
    if (!Platform.isWindows || _callPid == null) return;
    unawaited(nativeWindow.invokeMethod('allowForeground', {'pid': _callPid}).catchError((Object _) => null));
  }

  Future<bool> _ensure(String kind) async {
    final call = kind == callWindowKind;
    if (call ? _callCreated : _incomingCreated) {
      await (call ? _callReady! : _incomingReady!).future.timeout(const Duration(seconds: 15));
      return true;
    }
    final ready = Completer<void>();
    if (call) {
      _callReady = ready;
      _callCreated = true;
    } else {
      _incomingReady = ready;
      _incomingCreated = true;
    }
    try {
      if (separateProcess) {
        final pid = await startCallProcess(kind, gone: () => _lost(kind), output: Platform.environment['CHAT_SMOKE_SERVER'] == null ? null : stdout.writeln);
        if (call) _callPid = pid;
      } else {
        await WindowController.create(WindowConfiguration(arguments: kind, hiddenAtLaunch: true));
      }
      await ready.future.timeout(const Duration(seconds: 15));
      return true;
    } catch (e) {
      log?.call('ОШИБКА · Звонок: Окно звонка не открылось: $e');
      if (call) {
        _callCreated = false;
      } else {
        _incomingCreated = false;
      }
      return false;
    }
  }

  @override
  Future<bool> open(Calls owner, Map<String, dynamic> init) async {
    if (_owner != null && _owner != owner && _owner!.call != null) return false;
    _owner = owner;
    if (!await _ensure(callWindowKind)) {
      _owner = null;
      return false;
    }
    _allowForeground();
    try {
      await toCall.invokeMethod('open', init);
      return true;
    } catch (e) {
      log?.call('ОШИБКА · Звонок: Окно звонка не приняло звонок: $e');
      _owner = null;
      return false;
    }
  }

  void _send(String method, [Object? arguments]) {
    if (!_callCreated) return;
    _allowForeground();
    unawaited(toCall.invokeMethod(method, arguments).catchError((Object e) {
      log?.call('ОШИБКА · Звонок: Команда окну звонка не дошла: $e');
      return null;
    }));
  }

  @override
  void command(Map<String, dynamic> command) => _send('cmd', command);

  @override
  void close() {
    _owner = null;
    _send('close');
  }

  @override
  Future<void> showIncoming(Calls owner, Map<String, dynamic> info) async {
    _incomingOwner = owner;
    if (!await _ensure(incomingWindowKind) || _incomingOwner != owner) return;
    unawaited(toIncoming.invokeMethod('show', info).catchError((Object e) {
      log?.call('ОШИБКА · Звонок: Окно входящего не показалось: $e');
      return null;
    }));
  }

  @override
  void hideIncoming(Calls owner) {
    if (_incomingOwner != null && _incomingOwner != owner) return;
    _incomingOwner = null;
    if (!_incomingCreated) return;
    unawaited(() async {
      try {
        await _incomingReady?.future;
        if (_incomingOwner == null) await toIncoming.invokeMethod('hide');
      } catch (_) {}
    }());
  }
}
