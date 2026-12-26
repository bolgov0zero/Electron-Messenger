// Всплывающая карточка с пунктами у указателя — как меню чата.
import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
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
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  var open = true;
  bool escape(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape || !open) return false;
    open = false;
    entry.remove();
    return true;
  }

  void close() {
    HardwareKeyboard.instance.removeHandler(escape);
    if (open) entry.remove();
    open = false;
  }

  entry = OverlayEntry(builder: (context) {
    final t = Tokens.of(context);
    final window = MediaQuery.sizeOf(context);
    final height = 10 + items.fold(0.0, (h, i) => h + (i == null ? 8 : 35));
    final left = max(6.0, min(at.dx, window.width - width - 6)), top = max(6.0, min(at.dy, window.height - height - 6));
    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTapDown: (_) => close(), onSecondaryTapDown: (_) => close())),
        Positioned(
          left: left,
          top: top,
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
      ]),
    );
  });
  HardwareKeyboard.instance.addHandler(escape);
  overlay.insert(entry);
}
