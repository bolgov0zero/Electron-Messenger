// Аватарка: фото, если есть, иначе буквы на градиенте (.av и .av-… в style.css).
import 'package:material_ui/material_ui.dart';

import 'avatar_image.dart';
import 'pixel_snap.dart';
import 'tokens.dart';

const _colors = {
  'blue': (Color(0xFF4F46E5), Color(0xFF332D95)),
  'green': (Color(0xFF059669), Color(0xFF036144)),
  'purple': (Color(0xFF7C3AED), Color(0xFF51269A)),
  'orange': (Color(0xFFD97706), Color(0xFF8D4D04)),
};

// --tag-N-av из style.css; второй цвет градиента — 65 % первого и чёрный
const _tagAvatars = [
  0xFF394374, 0xFF309130, 0xFFA16436, 0xFF388A84, 0xFFA13664, 0xFF8436A1, 0xFF617439, //
  0xFF367DA1, 0xFF743939, 0xFF2B8251, 0xFF2B2B82, 0xFF917E30, 0xFF743972, 0xFFA14436,
];

// --tag-N: цвет имени человека с тегом (светлая и тёмная тема)
const _tagLight = [
  0xFF293260, 0xFF227722, 0xFF834E25, 0xFF21736F, 0xFF83254E, 0xFF6A2583, 0xFF4E6029, //
  0xFF225B77, 0xFF832525, 0xFF29764A, 0xFF1E1E6B, 0xFF796722, 0xFF60295F, 0xFF603129,
];
const _tagDark = [
  0xFFA3ABD2, 0xFF62DA62, 0xFFDD9D6D, 0xFF62DAD2, 0xFFE593B7, 0xFFD196E6, 0xFFC8DF9A, //
  0xFFA6C4D3, 0xFFD6A4A4, 0xFF6CDA9C, 0xFFA7A7EA, 0xFFDAC262, 0xFFDD9DDA, 0xFFE4978B,
];

/// Цвет имени по названию из avatarColorName(); без тега — обычный цвет текста.
Color nameColor(String name, Tokens t) =>
    name.startsWith('tag-') ? Color((t.dark ? _tagDark : _tagLight)[int.parse(name.substring(4)) - 1]) : t.text;

(Color, Color) avatarGradient(String name) {
  if (name.startsWith('tag-')) {
    final c = Color(_tagAvatars[int.parse(name.substring(4)) - 1]);
    return (c, Color.lerp(Colors.black, c, .65)!);
  }
  return _colors[name]!;
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.size, required this.letters, required this.color, this.url, this.fontSize = 16, this.radius, this.icon});

  /// Значок вместо букв.
  final Widget? icon;

  final double size;
  final String letters;
  final String color;
  final Uri? url;
  final double fontSize;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final (from, to) = avatarGradient(color);
    final text = Center(child: icon ?? Text(letters, style: uiText(fontSize, 700, Colors.white, line: (fontSize * 1.3).roundToDouble()), textScaler: TextScaler.noScaling));
    final corner = radius ?? size / 2;
    // Градиент с буквами: вместо фото, пока его нет или оно не открылось
    Widget plate(Widget? child) => ClipRRect(
          borderRadius: BorderRadius.circular(corner),
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to])),
            child: child ?? const SizedBox.expand(),
          ),
        );
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Картинка уже нужного размера и со своим краем: при выводе её не режем и не масштабируем.
    // На 125 % 18 точек — это 22,5 пикселя: выводим целые 23, а не тянем их в 22,5 — иначе край идёт ступеньками
    final side = (size * dpr).round(), exact = side / dpr;
    Widget drawn(String? address, {required Widget fallback, Widget Function()? broken}) => OverflowBox(
          minWidth: exact,
          maxWidth: exact,
          minHeight: exact,
          maxHeight: exact,
          child: PixelSnap(
            dpr: dpr,
            child: Image(
              image: AvatarImage(address,
                  side: side, radius: corner * side / size, dpr: dpr, from: from, to: to, letters: address == null && icon == null ? letters : '', fontSize: address == null ? fontSize : 0),
              width: exact,
              height: exact,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.low,
              gaplessPlayback: true,
              frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
              errorBuilder: (_, _, _) => broken?.call() ?? fallback,
            ),
          ),
        );
    // Без фото: тот же край, буквы внутри картинки; значок остаётся отдельным поверх
    Widget plain() => icon == null ? drawn(null, fallback: plate(text)) : Stack(fit: StackFit.expand, children: [drawn(null, fallback: plate(null)), text]);
    return SizedBox(
      width: size,
      height: size,
      child: url == null ? plain() : drawn(url.toString(), fallback: plate(null), broken: plain),
    );
  }
}
