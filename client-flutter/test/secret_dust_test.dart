// Облачко над скрытым текстом: движется, по нажатию гаснет и открывает текст; «уменьшить движение» его останавливает.
import 'package:electron_messenger/ui/design/secret_dust.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  var tapped = 0, revealed = 0;
  Widget view({bool open = false, bool still = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Scaffold(
              body: Center(
                  child: SecretDust(
                      text: 'тайное слово',
                      style: const TextStyle(fontSize: 14, color: Color(0xFFFFFFFF)),
                      open: open,
                      onTap: () => tapped++,
                      onRevealed: () => revealed++))),
        ),
      );

  testWidgets('пыль движется, нажатие просит открыть, открытие занимает 0,45 с', (tester) async {
    tapped = revealed = 0;
    await tester.pumpWidget(view());
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.tap(find.byType(SecretDust));
    expect(tapped, 1);
    await tester.pumpWidget(view(open: true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(revealed, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(revealed, 1);
  });

  testWidgets('«уменьшить движение»: пыль стоит', (tester) async {
    await tester.pumpWidget(view(still: true));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });
}
