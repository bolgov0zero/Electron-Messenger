// Эмодзи клиента. macOS и Linux рисуют набор COLRv1 из assets; Windows и iPhone его не рисуют, там растровый
// набор (sbix) рядом с приложением: data\emoji у Windows, emoji внутри приложения у iPhone (tool/make_fonts.swift).
import '../../platform/mobile.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// Рисовать ли эмодзи своим набором: на телефоне — только когда он лежит в приложении.
bool get ownEmoji => !isMobile || _bundled;
var _bundled = false;

Future<void> loadEmoji() async {
  if (!Platform.isWindows && !Platform.isIOS) return;
  final app = File(Platform.resolvedExecutable).parent.path;
  final dir = Platform.isWindows ? '$app\\data\\emoji' : '$app/emoji';
  if (!File('$dir/noto-bitmap-0.ttf').existsSync()) return; // набора нет — останутся системные эмодзи
  final families = [for (var i = 0; i < 10; i++) 'NotoBitmap$i'];
  await Future.wait([
    for (var i = 0; i < 10; i++)
      (FontLoader(families[i])..addFont(File('$dir/noto-bitmap-$i.ttf').readAsBytes().then(ByteData.sublistView))).load(),
  ]);
  emojiFamilies.setAll(0, families);
  _bundled = true;
}

// ignore: valid_regexps — анализатор не видит unicode: true
final _emoji = RegExp(r'\p{Emoji_Presentation}|\uFE0F|\u20E3', unicode: true);

/// Текст, где эмодзи идут отдельными кусками с набором первым шрифтом: запасного шрифта мало —
/// ❤️ и 1️⃣ начинаются с символов, которые есть в обычном шрифте.
List<TextSpan> emojiSpans(String text, TextStyle style) {
  if (!ownEmoji) return [TextSpan(text: text, style: style)];
  final spans = <TextSpan>[];
  final run = StringBuffer();
  var emoji = false;
  void flush() {
    if (run.isEmpty) return;
    spans.add(TextSpan(
        text: run.toString(),
        style: emoji
            ? style.copyWith(fontFamily: emojiFamilies.first, fontFamilyFallback: emojiFamilies.sublist(1), letterSpacing: 0)
            : style));
    run.clear();
  }

  for (final c in text.characters) {
    final next = _emoji.hasMatch(c);
    if (next != emoji) flush();
    emoji = next;
    run.write(c);
  }
  flush();
  return spans;
}

/// Одна строка с многоточием, эмодзи — из набора клиента.
class Line extends StatelessWidget {
  const Line(this.text, this.style, {super.key, this.prefix, this.prefixStyle});

  final String text;
  final TextStyle style;
  final String? prefix;
  final TextStyle? prefixStyle;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          if (prefix != null) TextSpan(text: prefix, style: prefixStyle),
          ...emojiSpans(text, style),
        ]),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
      );
}
