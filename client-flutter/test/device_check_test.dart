// Окно «Проверка устройств»: шкала микрофона, подсказки, выбор устройства и проверочный звук.
import 'package:electron_messenger/core/calls.dart';
import 'package:electron_messenger/ui/settings/device_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:material_ui/material_ui.dart';

class _Local implements CallLocal {
  @override
  var udp = false;
  @override
  var echo = true;
  @override
  final devices = <String, Map<String, String>>{};
  @override
  void setDevice(String kind, String? id, String label) => id == null || id.isEmpty ? devices.remove(kind) : devices[kind] = {'id': id, 'label': label};
}

class _Probe implements DeviceProbe {
  void Function(double level)? level;
  final listened = <String?>[];
  var played = 0, closed = false, cameras = 0;

  @override
  Future<List<rtc.MediaDeviceInfo>> devices() async => [
        rtc.MediaDeviceInfo(deviceId: 'm1', label: 'Гарнитура', kind: 'audioinput'),
        rtc.MediaDeviceInfo(deviceId: 's1', label: 'Наушники', kind: 'audiooutput'),
      ];

  @override
  Future<void> listen(Map<String, String>? want, {required bool echo, required void Function(double level) onLevel}) async {
    listened.add(want?['id']);
    level = onLevel;
  }

  @override
  Future<Widget?> camera(Map<String, String>? want) async {
    cameras++;
    return null;
  }

  @override
  Future<void> play(Map<String, String>? want) async => played++;

  @override
  Future<void> close() async => closed = true;
}

void main() {
  testWidgets('проверка устройств: шкала, «не идёт звук», проверочный сигнал', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final was = Calls.local;
    Calls.local = _Local();
    addTearDown(() => Calls.local = was);
    final probe = _Probe();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => deviceCheckDialog(context, probe: probe), child: const Text('открыть'))))));
    await tester.tap(find.text('открыть'));
    await tester.pumpAndSettle();
    expect(find.text('Камера не найдена'), findsOneWidget);
    expect(probe.cameras, 0);
    expect(find.textContaining('Скажите что-нибудь'), findsOneWidget);
    expect(find.byKey(const ValueKey('bar-on-0')), findsNothing);

    await tester.pump(const Duration(seconds: 7));
    expect(find.textContaining('С микрофона не идёт звук'), findsOneWidget);

    probe.level!(.2);
    await tester.pump();
    expect(find.text('Микрофон слышит вас'), findsOneWidget);
    expect(find.byKey(const ValueKey('bar-on-10')), findsOneWidget);
    probe.level!(0);
    await tester.pump();
    expect(find.byKey(const ValueKey('bar-on-0')), findsNothing);

    await tester.tap(find.text('Проверить звук'));
    expect(probe.played, 1);
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    expect(probe.closed, isTrue);
  });
}
