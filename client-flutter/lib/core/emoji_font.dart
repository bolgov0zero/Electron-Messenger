// Набор эмодзи нынешнего клиента на Windows. Flutter там не читает woff2 и не рисует COLRv1, поэтому набор растровый
// (tool/make_emoji_fonts.swift) и лежит рядом с приложением: windows/emoji → data\emoji. На других системах не нужен.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Набор разрезан на части по символам, каждая часть — отдельное семейство.
final emojiFamilies = [for (var i = 0; i < 10; i++) 'ClientEmoji$i'];

/// Заполняется при запуске: набор нашёлся и загружен.
bool clientEmojiLoaded = false;

Future<void> loadClientEmoji() async {
  if (!Platform.isWindows) return;
  final dir = '${File(Platform.resolvedExecutable).parent.path}\\data\\emoji';
  if (!File('$dir\\noto-bitmap-0.ttf').existsSync()) return;
  await Future.wait([
    for (var i = 0; i < emojiFamilies.length; i++)
      (FontLoader(emojiFamilies[i])..addFont(File('$dir\\noto-bitmap-$i.ttf').readAsBytes().then(ByteData.sublistView))).load(),
  ]);
  clientEmojiLoaded = true;
}

final _emoji = RegExp(r'\p{Emoji_Presentation}|\uFE0F|\u20E3', unicode: true);

/// Текст кусками: эмодзи — с набором клиента первым шрифтом. Запасного шрифта в теме мало: ❤️, ⚠️ и 1️⃣
/// начинаются с символов, которые есть в обычном шрифте.
List<TextSpan> emojiSpans(String text) {
  final spans = <TextSpan>[];
  final run = StringBuffer();
  var emoji = false;
  void flush() {
    if (run.isEmpty) return;
    spans.add(TextSpan(
        text: run.toString(), style: emoji ? TextStyle(fontFamily: emojiFamilies.first, fontFamilyFallback: emojiFamilies.sublist(1)) : null));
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
