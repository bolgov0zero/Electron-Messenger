// Проба эмодзи: рисует ли Flutter цветными те же наборы, что лежат в нынешнем клиенте, и системный.
import 'package:flutter/material.dart';

import '../core/emoji_font.dart';

const _sample = '😀 😂 🥲 😍 🤔 👍 👎🏽 👨‍👩‍👧‍👦 🏳️‍🌈 🇷🇺 ❤️ 🔥 🎉 1️⃣ #️⃣ ✅ ⚠️ 🫠';
const _mixed = 'Отчёт № 12 готов ❤️ ⚠️ ✅ 1️⃣ #️⃣ 😀 👍 🇷🇺 в 14:30, код #5 © Boris';

class EmojiProbe extends StatelessWidget {
  const EmojiProbe({super.key});

  // Набор клиента разрезан на части по диапазонам символов, а unicode-range Flutter не знает:
  // каждая часть объявлена отдельным семейством и подставляется по очереди
  Widget _row(BuildContext context, String title, String? family, [int parts = 0]) => Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text(_sample, style: TextStyle(
            fontSize: 30,
            fontFamily: family == null ? null : '${family}0',
            fontFamilyFallback: family == null ? null : [for (var i = 1; i < parts; i++) '$family$i'],
          )),
        ]),
      );

  Widget _mixedRow(BuildContext context, String title, List<InlineSpan> spans) => Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text.rich(TextSpan(children: spans), style: const TextStyle(fontSize: 24)),
        ]),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        _row(context, 'Системный набор', null),
        _row(context, 'Набор клиента для Chromium (COLRv1, ttf)', 'ProbeColr', 10),
        _row(context, 'Набор клиента для Safari (OpenType-SVG, woff2)', 'ProbeSvg', 10),
        if (clientEmojiLoaded) ...[
          _row(context, 'Набор клиента на Windows: растровый, из тех же эмодзи', 'ClientEmoji', 10),
          _mixedRow(context, 'Текст с эмодзи: набор только запасным шрифтом темы', const [TextSpan(text: _mixed)]),
          _mixedRow(context, 'Текст с эмодзи: эмодзи отдельными кусками с набором первым', emojiSpans(_mixed)),
        ],
      ]);
}
