import 'package:electron_messenger/ui/design/emoji.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('эмодзи идут отдельными кусками, цифры и © остаются текстом', () {
    final spans = emojiSpans('код #5 © 1️⃣ ❤️ да 👍🏽', const TextStyle());
    final emoji = [for (final s in spans) if (s.style?.fontFamily == 'Noto0') s.text];
    expect(emoji, ['1️⃣', '❤️', '👍🏽']);
    expect(spans.map((s) => s.text).join(), 'код #5 © 1️⃣ ❤️ да 👍🏽');
  });
}
