import 'dart:ui' as ui;

import 'package:electron_messenger/ui/design/icons.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // Значок 22×22 в кнопке 49×49: по центру это отступ 13,5 — половина пикселя
  Future<ui.Image> shot(WidgetTester tester, double dpr) async {
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = Size(200 * dpr, 200 * dpr);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(Align(
      alignment: Alignment.topLeft,
      child: RepaintBoundary(
        key: key,
        child: const SizedBox(width: 49, height: 49, child: Center(child: Ic(AppIcon('<path d="M2 12h20"/>'), size: 24, color: Color(0xFFFFFFFF)))),
      ),
    ));
    // Разбор SVG идёт и в тестовом, и в настоящем времени: крутим оба
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    return (tester.renderObject(find.byKey(key)) as RenderRepaintBoundary).toImageSync();
  }

  testWidgets('на обычном экране прямая линия ложится ровно в два пикселя', (tester) async {
    final image = await shot(tester, 1);
    final alpha = (await tester.runAsync(() => image.toByteData()))!;
    final column = [for (var y = 0; y < 49; y++) alpha.getUint8((y * image.width + 24) * 4 + 3)];
    expect(column.where((a) => a > 0), [255, 255]);
    expect(find.byType(SvgPicture), findsNothing);
  });

  testWidgets('на плотном экране значок остаётся вектором', (tester) async {
    await shot(tester, 2);
    expect(find.byType(SvgPicture), findsOneWidget);
  });

  testWidgets('значок, созданный заново при перерисовке, не пропадает ни на кадр', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(200, 200);
    addTearDown(tester.view.reset);
    late StateSetter rebuild;
    await tester.pumpWidget(Align(
      alignment: Alignment.topLeft,
      // Как значок папки на аватарке: объект значка каждый раз новый, а строка списка перерисовывается под мышью
      child: StatefulBuilder(builder: (context, setState) {
        rebuild = setState;
        // ignore: prefer_const_constructors
        return Ic(AppIcon('<path d="M2 12h20"/>', stroke: 2.4), size: 11, color: const Color(0xFFFFFFFF));
      }),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    RenderObject icon() => tester.renderObject(find.byElementPredicate((e) => e.widget.runtimeType.toString() == '_CrispIcon'));
    expect(icon(), paints..drawImageRect());

    for (var i = 0; i < 3; i++) {
      rebuild(() {});
      await tester.pump(null, EnginePhase.layout);
      // Рисует сразу, не дожидаясь новой подготовки картинки
      expect(icon(), paints..drawImageRect(), reason: 'перерисовка $i');
      await tester.pump();
    }
  });
}
