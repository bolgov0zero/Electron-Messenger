// Строка закреплённого (#pin-bar): самое свежее из закреплённых; нажатие переходит к нему и показывает следующее.
import 'mobile/glass.dart';
import '../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../core/flag.dart';
import '../core/format.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

/// Что показать от закреплённого (pinPreviewText).
String pinPreview(Map<String, dynamic> pin) {
  var text = bareText(pin['text'] as String? ?? '');
  final a = pin['attachment'] as Map?;
  if (text.isEmpty && a != null) {
    final mime = a['mime'] as String? ?? '';
    final more = (a['more'] as List?)?.length ?? 0;
    text = flag(a['gif'])
        ? '🖼 GIF'
        : a['voice'] != null
            ? '🎤 Голосовое сообщение'
            : more > 0
                ? '🖼 Вложений: ${more + 1}'
                : mime.startsWith('image/')
                    ? '🖼 Изображение'
                    : mime.startsWith('video/')
                        ? '🎬 Видео'
                        : '📎 ${a['name'] ?? 'Файл'}';
  }
  text = text.replaceAll('\n', ' ');
  return text.length > 120 ? '${text.substring(0, 120)}…' : text;
}

class PinBar extends StatefulWidget {
  const PinBar({super.key, required this.pins, required this.onOpen, required this.onUnpin});

  final List<Map<String, dynamic>> pins;
  final ValueChanged<int> onOpen, onUnpin;

  @override
  State<PinBar> createState() => _PinBarState();
}

class _PinBarState extends State<PinBar> {
  var _index = 0;

  int _id(Map<String, dynamic> pin) => (pin['message_id'] as num).toInt();

  @override
  void didUpdateWidget(PinBar old) {
    super.didUpdateWidget(old);
    if (widget.pins.isEmpty) return;
    // Новое закрепление показывается сразу; при откреплении остаёмся на том же
    if (old.pins.isEmpty || _id(widget.pins.first) != _id(old.pins.first)) {
      _index = 0;
    } else if (_index < old.pins.length) {
      final keep = widget.pins.indexWhere((p) => _id(p) == _id(old.pins[_index]));
      _index = keep < 0 ? 0 : keep;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final pins = widget.pins;
    // Последнее открепили, пока строка ещё на экране
    if (pins.isEmpty) return const SizedBox.shrink();
    if (_index >= pins.length) _index = 0;
    final pin = pins[_index];
    final many = pins.length > 1;
    Widget shell(Widget child) => isMobile
        ? Glass(child: Padding(padding: const EdgeInsets.only(left: 18, right: 6), child: child))
        : Container(
            padding: const EdgeInsets.only(left: 14, right: 6),
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(12), boxShadow: t.panelShadow),
            child: child);
    return shell(
      Row(children: [
        if (many && pins.length <= 12) ...[
          SizedBox(
            width: 2,
            height: 30,
            child: Column(children: [
              for (var i = 0; i < pins.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: t.accent.withValues(alpha: i == _index ? 1 : .25), borderRadius: BorderRadius.circular(1)),
                    child: const SizedBox(width: 2),
                  ),
                ),
              ],
            ]),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Hover(
            onTap: () {
              widget.onOpen(_id(pin));
              if (many) setState(() => _index = (_index + 1) % pins.length);
            },
            builder: (context, hovered) => ClipRect(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation, child: SlideTransition(position: Tween(begin: const Offset(0, .5), end: Offset.zero).animate(animation), child: child)),
                child: SizedBox(
                  key: ValueKey(_id(pin)),
                  width: double.infinity,
                  height: 48,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Line(many ? 'Закреплённое · ${_index + 1} из ${pins.length}' : 'Закреплённое сообщение', uiText(11.5, 600, t.accentInk, line: 15)),
                    Line('${pin['sender_name'] ?? ''}: ${pinPreview(pin)}', uiText(12.5, 400, t.text2, line: 17)),
                  ]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Hover(
          onTap: () => widget.onUnpin(_id(pin)),
          builder: (context, hovered) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(isMobile ? 18 : 12)),
            child: Ic(AppIcon.close, size: isMobile ? 15 : 18, color: hovered ? t.text : t.text2),
          ),
        ),
      ]),
    );
  }
}
