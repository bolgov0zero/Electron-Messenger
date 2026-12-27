// Звонки без окон и без сети: сигналы сервера и сообщения окна разговора меняют состояние так же, как calls.js.
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/calls.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

class Surface implements CallSurface {
  final log = <String>[];
  Map<String, dynamic>? init, card;

  @override
  Future<bool> open(Calls owner, Map<String, dynamic> value) async {
    init = value;
    log.add('open');
    return true;
  }

  @override
  void command(Map<String, dynamic> value) => log.add('cmd ${value['cmd']}');

  @override
  void close() => log.add('close');

  @override
  void showIncoming(Calls owner, Map<String, dynamic> info) {
    card = info;
    log.add('incoming');
  }

  @override
  void hideIncoming(Calls owner) => log.add('hide');
}

void main() {
  final requests = <String>[];
  final notices = <String>[];
  late Surface surface;
  late Calls calls;

  setUp(() {
    requests.clear();
    notices.clear();
    surface = Surface();
    Calls.surface = surface;
    calls = Calls(
      request: (method, path, [body]) async {
        requests.add('$method $path');
        if (path == '/calls/config') {
          return const ApiResult(200, {'enabled': true, 'prefs': {'enabled': true, 'audio': true, 'video': true, 'fed': true}});
        }
        if (path == '/calls/start' || path.endsWith('/accept')) {
          return const ApiResult(200, {'call_id': 7, 'url': 'wss://calls.example', 'token': 'k', 'peer': {'id': 4, 'name': 'Борис'}});
        }
        if (path == '/calls/group/join') return const ApiResult(200, {'call_id': 9, 'url': 'ws://calls.example', 'token': 'k'});
        return const ApiResult(200, {});
      },
      notice: notices.add,
      chatById: (id) => id == 2 ? const Chat({'id': 2, 'type': 'direct', 'name': 'Борис'}) : null,
      people: () => [
        {'id': 4, 'username': 'boris', 'display_name': 'Борис'},
      ],
      myId: () => 3,
    );
  });

  tearDown(() {
    calls.dispose();
    Calls.surface = null;
  });

  test('свой звонок: вызов, разговор, конец', () async {
    await calls.load();
    await calls.start(2, true);
    expect(calls.call!.phase, 'ringing');
    expect(surface.init!['canAdd'], true);
    expect(surface.init!['tcp'], true);
    calls.onEvent({'type': 'call_accepted', 'call_id': 7});
    calls.onWindowState({'phase': 'live', 'mic': true, 'cam': false, 'since': 1000});
    expect(calls.call!.phase, 'live');
    expect(calls.call!.cam, false);
    calls.hangup();
    expect(calls.call, isNull);
    expect(requests, contains('POST /calls/7/end'));
    expect(surface.log.last, 'close');
  });

  test('входящий: карточка, принять, собеседник закончил', () async {
    await calls.load();
    calls.onEvent({'type': 'call_incoming', 'call_id': 7, 'chat_id': 2, 'video': false, 'from': {'id': 4, 'name': 'Борис'}});
    expect(surface.card!['name'], 'Борис');
    await calls.accept(false);
    expect(calls.incoming, isNull);
    expect(calls.call!.peerName, 'Борис');
    expect(surface.log, containsAllInOrder(['incoming', 'hide', 'open']));
    calls.onEvent({'type': 'call_ended', 'call_id': 7, 'reason': 'ended'});
    expect(calls.call, isNull);
  });

  test('входящий отклоняется, пропущенный сообщается', () async {
    await calls.load();
    calls.onEvent({'type': 'call_incoming', 'call_id': 7, 'chat_id': 2, 'from': {'id': 4, 'name': 'Борис'}});
    calls.decline();
    expect(requests, contains('POST /calls/7/decline'));
    calls.onEvent({'type': 'call_incoming', 'call_id': 8, 'chat_id': 2, 'from': {'id': 4, 'name': 'Борис'}});
    calls.onEvent({'type': 'call_ended', 'call_id': 8, 'reason': 'cancelled'});
    expect(notices.last, 'Пропущенный звонок: Борис');
  });

  test('идущий групповой звонок: значок, вход, выход', () async {
    await calls.load();
    calls.onEvent({'type': 'call_group', 'event': 'update', 'chat_id': 5, 'call_id': 9, 'participants': [1, 2]});
    expect(calls.groups[5], isNotNull);
    await calls.joinGroup(5, false, 'Отдел');
    expect(calls.call!.group, true);
    expect(surface.init!['tcp'], false); // без wss: TURN по TLS не поднять
    calls.onWindowState({'phase': 'end_request'});
    expect(requests, contains('POST /calls/group/9/leave'));
    calls.onEvent({'type': 'call_group', 'event': 'ended', 'chat_id': 5});
    expect(calls.groups, isEmpty);
  });

  test('второй звонок не начинается, отключение на сервере завершает', () async {
    await calls.load();
    await calls.start(2, false);
    await calls.start(2, false);
    expect(notices.last, 'Вы уже в звонке');
    calls.onEvent({'type': 'call_config', 'enabled': false});
    expect(calls.call, isNull);
    expect(notices.last, 'Звонки отключены на сервере');
  });
}
