import 'package:electron_messenger/ui/design/controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Tab доходит до кнопки, Enter и пробел нажимают её; щелчок фокус не забирает', (tester) async {
    var first = 0, second = 0;
    final field = FocusNode();
    addTearDown(field.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: Column(children: [
          TextField(focusNode: field, autofocus: true),
          Hover(onTap: () => first++, builder: (context, hovered) => const SizedBox(width: 40, height: 40, child: Text('a'))),
          Hover(onTap: () => second++, builder: (context, hovered) => const SizedBox(width: 40, height: 40, child: Text('b'))),
        ]),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('b'));
    await tester.pump();
    expect((second, field.hasFocus), (1, true));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect((first, second), (2, 1));
  });
}
