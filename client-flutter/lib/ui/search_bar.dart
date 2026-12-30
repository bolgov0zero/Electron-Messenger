// Строка «Поиск в чате» (#chat-search): запрос, «2 из 5», к старому и к новому совпадению.
import 'mobile/glass.dart';
import '../platform/mobile.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

class ChatSearchBar extends StatelessWidget {
  const ChatSearchBar(
      {super.key,
      required this.controller,
      required this.focus,
      required this.count,
      required this.onChanged,
      required this.onOlder,
      required this.onNewer,
      required this.onClose});

  final TextEditingController controller;
  final FocusNode focus;
  /// «1 из 3», «Нет совпадений», «…» или пусто.
  final String count;
  final ValueChanged<String> onChanged;
  /// null — дальше в эту сторону совпадений нет.
  final VoidCallback? onOlder, onNewer;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget step(AppIcon icon, VoidCallback? onTap) => Opacity(
          opacity: onTap == null ? .35 : 1,
          child: Hover(
            onTap: onTap,
            builder: (context, hovered) => Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered && onTap != null ? t.hover : null, borderRadius: BorderRadius.circular(12)),
              child: Ic(icon, size: 16, color: t.text2),
            ),
          ),
        );
    Widget shell(Widget child) => isMobile
        ? Glass(child: Padding(padding: const EdgeInsets.only(left: 16, right: 4), child: child))
        : Container(
            padding: const EdgeInsets.only(left: 14, right: 6),
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.panelShadow),
            child: child);
    return shell(
      Row(children: [
        Ic(AppIcon.search, size: 18, color: t.muted),
        const SizedBox(width: 4),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: CallbackShortcuts(
              bindings: {
                // Enter — к более старому, Shift+Enter — к более новому
                const SingleActivator(LogicalKeyboardKey.enter): () => onOlder?.call(),
                const SingleActivator(LogicalKeyboardKey.enter, shift: true): () => onNewer?.call(),
              },
              child: EdgeCaret(child: TextField(
                contextMenuBuilder: inputMenu,
                controller: controller,
                focusNode: focus,
                onChanged: onChanged,
                style: uiText(14, 400, t.text, line: 18),
                cursorColor: t.text,
                cursorWidth: 1,
                onTapOutside: (_) {},
                // Enter не должен уводить фокус из поля
                onEditingComplete: () {},
                decoration: InputDecoration.collapsed(hintText: 'Поиск в чате', hintStyle: uiText(14, 400, t.muted, line: 18)),
              )),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(count, style: tabular(uiText(12, 400, t.text2, line: 16)), textScaler: TextScaler.noScaling),
        ),
        const SizedBox(width: 4),
        step(AppIcon.up, onOlder),
        const SizedBox(width: 4),
        step(AppIcon.down, onNewer),
        const SizedBox(width: 4),
        Hover(
          onTap: onClose,
          builder: (context, hovered) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(isMobile ? 18 : 12)),
            child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
          ),
        ),
      ]),
    );
  }
}
