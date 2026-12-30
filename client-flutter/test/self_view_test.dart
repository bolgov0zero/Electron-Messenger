import 'package:electron_messenger/calls/call_theme.dart';
import 'package:electron_messenger/calls/call_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const area = Size(370, 640);

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: area.width,
          height: area.height + 104,
          child: Stack(
            children: [SelfView(area: area, colors: CallColors(true, ''))],
          ),
        ),
      ),
    ),
  );

  Rect box(WidgetTester tester) => tester.getRect(find.byType(ClipRRect));

  testWidgets('своё видео на телефоне вертикальное и стоит над кнопками', (tester) async {
    await show(tester);
    expect(box(tester).height, greaterThan(box(tester).width));
    expect(box(tester).bottom, lessThanOrEqualTo(area.height));
    expect(box(tester).right, area.width - 12);
  });

  testWidgets('окошко переносится пальцем и остаётся в ближайшем углу', (tester) async {
    await show(tester);
    await tester.drag(find.byType(SelfView), const Offset(-250, -420));
    await tester.pumpAndSettle();
    expect(box(tester).left, 12);
    expect(box(tester).top, 56);
    // Ниже кнопок не утащить
    await tester.drag(find.byType(SelfView), const Offset(0, 900));
    await tester.pumpAndSettle();
    expect(box(tester).bottom, lessThanOrEqualTo(area.height));
  });

  testWidgets('касания достаются окошку, а не самому видео', (tester) async {
    // Как проигрыватель своей камеры на телефоне: он ловит щипок и касание, и перетаскивание уходило ему
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: area.width,
            height: area.height + 104,
            child: Stack(
              children: [
                SelfView(
                  area: area,
                  colors: CallColors(true, ''),
                  picture: GestureDetector(behavior: HitTestBehavior.opaque, onScaleStart: (_) {}, onScaleUpdate: (_) {}, child: const SizedBox.expand()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(box(tester).center);
    for (var i = 0; i < 25; i++) {
      await finger.moveBy(const Offset(-10, -16));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(box(tester).left, 12);
  });
}
