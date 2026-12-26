// Меню «+», панель форматирования и превью набранного («так увидят получатели»).
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/rich_text.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'rich_input.dart';

// Общий фон панели и превью: color-mix(text 7%, surf2)
Color _panel(Tokens t) => Color.alphaBlend(t.text.withValues(alpha: .07), t.surf2);

/// Меню над кнопкой «+»: прикрепить файл, форматирование (.up-menu).
class UpMenu extends StatelessWidget {
  const UpMenu({super.key, required this.formatting, required this.onAttach, required this.onFormat});

  final bool formatting;
  final VoidCallback onAttach, onFormat;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget item(AppIcon icon, String label, VoidCallback onTap, {bool on = false}) => Hover(
          onTap: onTap,
          builder: (context, hovered) => Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: on ? t.accentSoft : (hovered ? t.hover : null), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Ic(icon, size: 18, color: t.accentInk),
              const SizedBox(width: 12),
              Expanded(child: Line(label, uiText(14, 500, on ? t.accent : t.text, line: 18))),
            ]),
          ),
        );
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: 230,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          item(AppIcon.paperclip, 'Прикрепить файл', onAttach),
          const SizedBox(height: 2),
          item(AppIcon.pencil, 'Форматирование', onFormat, on: formatting),
        ]),
      ),
    );
  }
}

/// Панель кнопок разметки (.fmt-bar).
class FormatBar extends StatelessWidget {
  const FormatBar({super.key, required this.document, required this.preview, required this.onCommand, required this.onPreview, required this.onClose});

  final RichDocument document;
  final bool preview;

  /// Признак из [Mark]; null — блок кода.
  final ValueChanged<int?> onCommand;
  final VoidCallback onPreview, onClose;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget button(String name, bool on, VoidCallback onTap, Widget Function(Color color) child) => Padding(
          padding: const EdgeInsets.only(right: 2),
          child: Hover(
            key: ValueKey('fmt-$name'),
            onTap: onTap,
            builder: (context, hovered) => Container(
              width: 34,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? t.accentSoft : (hovered ? t.hover : null), borderRadius: BorderRadius.circular(10)),
              child: child(on ? t.accentInk : (hovered ? t.text : t.text2)),
            ),
          ),
        );
    Widget letter(String text, TextStyle style) => Text(text, style: style, textScaler: TextScaler.noScaling);
    final block = document.current.code;
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: _panel(t), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        button('b', document.has(Mark.bold), () => onCommand(Mark.bold), (c) => letter('B', uiText(13.33, 700, c, line: 16))),
        button(
            'i',
            document.has(Mark.italic),
            () => onCommand(Mark.italic),
            (c) => letter('I', TextStyle(fontFamily: 'Georgia', fontFamilyFallback: const ['DejaVu Serif'], fontStyle: FontStyle.italic, fontSize: 13.33, color: c))),
        button('c', document.has(Mark.code), () => onCommand(Mark.code), (c) => Ic(AppIcon.codeBrackets, size: 17, color: c)),
        button(
            'blk',
            block,
            () => onCommand(null),
            (c) => letter(
                '{ }',
                TextStyle(
                    fontFamily: Platform.isWindows ? 'Consolas' : 'Menlo',
                    fontFamilyFallback: const ['DejaVu Sans Mono'],
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: c))),
        button('s', document.has(Mark.secret), () => onCommand(Mark.secret), (c) => Ic(AppIcon.key, size: 18, color: c)),
        Container(width: 1, height: 18, margin: const EdgeInsets.only(left: 4, right: 6), color: t.line.withValues(alpha: t.dark ? .1 : .09)),
        button('prev', preview, onPreview, (c) => Ic(AppIcon.eye, size: 17, color: c)),
        const Spacer(),
        Hover(
          key: const ValueKey('fmt-close'),
          onTap: onClose,
          builder: (context, hovered) => Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
          ),
        ),
      ]),
    );
  }
}

/// Плашка превью (.fmt-prev): подпись и пузырь, каким его увидят; [bubble] — null, пока ничего не набрано.
class FormatPreview extends StatelessWidget {
  const FormatPreview({super.key, required this.bubble});

  final Widget? bubble;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(color: _panel(t), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('ПРЕВЬЮ — ТАК УВИДЯТ ПОЛУЧАТЕЛИ', style: uiText(10.5, 400, t.muted, line: 14, spacing: .42), textScaler: TextScaler.noScaling),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 180),
          child: SingleChildScrollView(
            child: bubble ?? Text('Набранный текст появится здесь', style: uiText(13, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
          ),
        ),
      ]),
    );
  }
}
