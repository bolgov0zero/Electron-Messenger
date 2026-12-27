import 'package:electron_messenger/ui/design/motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget row(String id, {double height = 40}) => SizedBox(key: ValueKey(id), height: height, child: Text(id, textDirection: TextDirection.ltr));

  Widget list(List<String> ids, {Object view = 0, bool still = false, String? selected}) => Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Align(
            alignment: Alignment.topLeft,
            child: SlideSelection(
              selected: selected,
              decoration: const BoxDecoration(color: Color(0xFF00FF00)),
              child: AnimatedRows(view: view, rows: [for (final id in ids) row(id)]),
            ),
          ),
        ),
      );

  double top(WidgetTester tester, String id) => tester.getTopLeft(find.text(id)).dy;

  testWidgets('переставленная строка переезжает, убранная сворачивается', (tester) async {
    await tester.pumpWidget(list(['a', 'b', 'c']));
    await tester.pumpWidget(list(['c', 'a', 'b']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Строка ещё в пути от старого места (80) к новому (0)
    expect(top(tester, 'c'), inExclusiveRange(0, 80));
    await tester.pumpAndSettle();
    expect(top(tester, 'c'), 0);

    await tester.pumpWidget(list(['c', 'b']));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('a'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('a'), findsNothing);
    expect(top(tester, 'b'), 40);

    await tester.pumpWidget(list(['c', 'd', 'b']));
    await tester.pumpAndSettle();
    expect(top(tester, 'b'), 80);
  });

  testWidgets('смена вида и «уменьшить движение» — без анимации', (tester) async {
    await tester.pumpWidget(list(['a', 'b']));
    await tester.pumpWidget(list(['b'], view: 1));
    expect(find.text('a'), findsNothing);
    await tester.pumpWidget(list(['b', 'a'], view: 1, still: true));
    await tester.pump();
    expect(top(tester, 'b'), 0);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('счётчик появляется, меняется и исчезает', (tester) async {
    Widget badge(String? label) => Directionality(textDirection: TextDirection.ltr, child: PopBadge(label: label, builder: (l) => Text(l)));
    await tester.pumpWidget(badge(null));
    for (final label in ['1', '2']) {
      await tester.pumpWidget(badge(label));
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }
    await tester.pumpWidget(badge(null));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('2'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);
  });
}
