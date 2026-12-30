// Всплывающая карточка с пунктами у указателя — как меню чата.
import 'mobile/ios.dart';
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/motion.dart';
import 'design/tokens.dart';

class PopupItem {
  const PopupItem(this.icon, this.label, this.onTap, {this.danger = false, this.tint});

  final AppIcon icon;
  final String label;
  final FutureOr<void> Function() onTap;
  final bool danger;
  /// Значок в цветном квадрате (папка).
  final Color? tint;
}

/// [items] — пункты; null рисует черту.
void showPopupCard(BuildContext context, Offset at, List<PopupItem?> items, {double width = 192}) {
  if (isMobile) {
    unawaited(showActions(context, [for (final item in items.nonNulls) SheetAction(item.label, item.onTap, icon: item.icon, danger: item.danger)]));
    return;
  }
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  // false — меню догасает; из слоя его убирает сам Pop
  final open = ValueNotifier(true);
  bool Function(KeyEvent)? keys;
  void close() {
    if (!open.value) return;
    HardwareKeyboard.instance.removeHandler(keys!);
    open.value = false;
  }

  keys = (event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape || !open.value) return false;
    close();
    return true;
  };

  entry = OverlayEntry(builder: (context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    final height = 10 + items.fold(0.0, (h, i) => h + (i == null ? 8 : 35));
    final left = max(6.0, min(at.dx, window.width - width - 6)), top = max(6.0, min(at.dy, window.height - height - 6));
    // Растёт из угла у указателя: меню, прижатое к краю окна, — из ближайшей к нему точки
    final origin = Alignment(((at.dx - left) / width * 2 - 1).clamp(-1.0, 1.0), ((at.dy - top) / height * 2 - 1).clamp(-1.0, 1.0));
    return Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder(
        valueListenable: open,
        builder: (context, shown, _) => Stack(children: [
        Positioned.fill(
          child: IgnorePointer(ignoring: !shown, child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => close(), onSecondaryTapDown: (_) => close())),
        ),
        Positioned(
          left: left,
          top: top,
          child: Pop(
            shown: shown,
            origin: origin,
            from: .9,
            onGone: entry.remove,
            child: Container(
            width: width,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              for (final item in items)
                if (item == null)
                  Container(height: 1, margin: const EdgeInsets.fromLTRB(10, 4, 10, 3), color: t.line.withValues(alpha: t.dark ? .1 : .09))
                else
                  Hover(
                    onTap: () {
                      close();
                      unawaited(Future.sync(item.onTap));
                    },
                    builder: (context, hovered) => Container(
                      height: 34,
                      margin: const EdgeInsets.only(bottom: 1),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                          color: hovered ? (item.danger ? Color.alphaBlend(t.danger.withValues(alpha: t.dark ? .14 : .11), t.sideBg) : t.hover) : null, borderRadius: BorderRadius.circular(12)),
                      child: Row(children: [
                        if (item.tint case final tint?)
                          Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(color: tint.withValues(alpha: .18), borderRadius: BorderRadius.circular(8)),
                              child: Center(child: Ic(item.icon, size: 13, color: tint)))
                        else
                          Ic(item.icon, size: 16, color: item.danger ? t.danger : t.accentInk),
                        const SizedBox(width: 10),
                        Expanded(child: Line(item.label, uiText(13, 500, item.danger ? t.danger : t.text, line: 17))),
                      ]),
                    ),
                  ),
            ]),
          ),
          ),
        ),
      ]),
      ),
    );
  });
  HardwareKeyboard.instance.addHandler(keys);
  overlay.insert(entry);
}

class HeadItem {
  const HeadItem(this.icon, this.tip, this.onTap);

  final AppIcon icon;
  final String tip;
  final VoidCallback onTap;
}

/// Меню под стрелкой в шапке (.head-menu): столбец значков по центру под [at], подписи слева.
/// Меню шапки открыто: выдвинутая боковая панель не прячется, пока мышь в нём.
final headMenuVisible = ValueNotifier(false);

void showHeadMenu(BuildContext context, Offset at, List<HeadItem> items) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  final open = ValueNotifier(true);
  bool Function(KeyEvent)? keys;
  void close() {
    if (!open.value) return;
    headMenuVisible.value = false;
    HardwareKeyboard.instance.removeHandler(keys!);
    open.value = false;
  }

  keys = (event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    close();
    return true;
  };
  headMenuVisible.value = true;
  entry = OverlayEntry(builder: (context) {
    final t = Tokens.of(context);
    return Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder(
        valueListenable: open,
        builder: (context, shown, _) => Stack(children: [
        Positioned.fill(child: IgnorePointer(ignoring: !shown, child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => close()))),
        Positioned(
          left: max(8, at.dx - 20),
          top: at.dy,
          child: Pop(
            shown: shown,
            origin: Alignment.topCenter,
            from: .9,
            onGone: entry.remove,
            child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, item) in items.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 2),
                  child: Tooltip(
                    message: item.tip,
                    positionDelegate: (c) => Offset(c.target.dx - 25 - c.tooltipSize.width, c.target.dy - c.tooltipSize.height / 2),
                    decoration: BoxDecoration(color: t.text, borderRadius: BorderRadius.circular(8)),
                    textStyle: uiText(12, 600, t.sideBg, line: 16),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    child: Hover(
                      onTap: () {
                        close();
                        item.onTap();
                      },
                      builder: (context, hovered) => Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: hovered ? t.sel : null, shape: BoxShape.circle),
                        child: Center(child: Ic(item.icon, size: 16, color: hovered ? t.text : t.text2)),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          ),
        ),
      ]),
      ),
    );
  });
  HardwareKeyboard.instance.addHandler(keys);
  overlay.insert(entry);
}
