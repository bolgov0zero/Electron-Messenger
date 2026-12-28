import 'package:electron_messenger/ui/design/motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('всплывающее догасает и только потом уходит из слоя', (tester) async {
    final popup = PopPortal();
    addTearDown(popup.dispose);
    await tester.pumpWidget(MaterialApp(home: OverlayPortal(controller: popup.controller, overlayChildBuilder: (_) => popup.wrap(const Text('меню')), child: const SizedBox())));
    popup.show();
    await tester.pumpAndSettle();
    popup.hide();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('меню'), findsOneWidget); // ещё гаснет
    expect(popup.isShowing, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('меню'), findsNothing);
    expect(popup.controller.isShowing, isFalse);
    // Закрыли раньше первого кадра
    popup.show();
    await tester.pump();
    popup.hide();
    popup.show();
    popup.hide();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(popup.controller.isShowing, isFalse);
  });
}
