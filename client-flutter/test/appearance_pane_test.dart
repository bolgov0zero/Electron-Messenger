// «Внешний вид»: выбор виден сразу, и тот, что не меняет цветов, — размер текста, масштаб, узор.
import 'package:electron_messenger/core/appearance.dart';
import 'package:electron_messenger/ui/design/tokens.dart';
import 'package:electron_messenger/ui/settings/appearance_pane.dart';
import 'package:electron_messenger/ui/settings/kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('щелчки по размеру текста, масштабу, узору и заметности меняют выбор на экране', (tester) async {
    appearance = Appearance();
    addTearDown(() => appearance = Appearance());
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => AppearanceScope(child: child!),
      home: const Scaffold(body: SingleChildScrollView(child: AppearancePane())),
    ));

    T chosen<T>() => tester.widget<Segmented<T>>(find.byType(Segmented<T>)).value;

    await tester.tap(find.text('Aa').last);
    await tester.pumpAndSettle();
    expect((appearance.textSize, chosen<String>()), ('large', 'large'));

    await tester.tap(find.text('80%'));
    await tester.pumpAndSettle();
    final sizes = tester.widgetList<Segmented<int>>(find.byType(Segmented<int>)).toList();
    expect((appearance.scale, sizes.first.value, sizes.last.enabled), (80, 80, false));

    await tester.tap(find.byKey(const ValueKey('pattern-pets')));
    await tester.pumpAndSettle();
    expect(appearance.pattern, 'pets');
    final level = tester.widgetList<Segmented<int>>(find.byType(Segmented<int>)).last;
    expect(level.enabled, isTrue);

    await tester.tap(find.text('Ярко'));
    await tester.pumpAndSettle();
    expect((appearance.patternLevel, tester.widgetList<Segmented<int>>(find.byType(Segmented<int>)).last.value), (3, 3));
  });
}
