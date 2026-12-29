// Кто печатает — прямо в поле ввода: в пустом поле вместо «Сообщение…», при набранном тексте значком справа,
// перед смайлами. Нового места это не занимает и ширину поля не меняет, поэтому переписка не сдвигается.
// Где показать негде (текст до самого значка, несколько строк, идёт запись) — пишется под названием чата.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import '../core/markup.dart';
import 'design/avatar.dart';
import 'design/motion.dart';
import 'design/tokens.dart';
import 'rich_input.dart';

/// Снимок: кто сейчас печатает в чате.
class _Now {
  const _Now(this.names, this.ids, this.voice);

  final List<String> names;
  final List<int?> ids;

  /// Все они записывают голосовое.
  final bool voice;

  static _Now? of(AccountSession account, int chatId) {
    final names = account.typing[chatId]?.keys.toList();
    if (names == null || names.isEmpty) return null;
    final voice = account.typingVoice[chatId] ?? const {};
    return _Now(names, [for (final name in names) account.typingUsers[chatId]?[name]], names.every(voice.contains));
  }

  /// Без имён: для узкого поля.
  String get verb => voice ? (names.length > 1 ? 'записывают голосовые' : 'записывает голосовое') : (names.length > 1 ? 'печатают' : 'печатает');

  /// Без многоточия: дальше идут точки.
  String phrase(bool group) => typingLabel(names, withName: group, voice: voice ? names.toSet() : const {}).replaceAll('…', '');
}

/// Обёртка над полем ввода. [field] строит само поле с переданной подсказкой.
class TypingField extends StatefulWidget {
  const TypingField({
    super.key,
    required this.account,
    required this.chatId,
    required this.group,
    required this.members,
    required this.document,
    required this.style,
    required this.padding,
    required this.field,
    required this.hint,
    this.multiline = false,
    this.hidden = false,
    this.elsewhere,
  });

  final AccountSession account;
  final int chatId;

  /// Группа или комната: с именами и аватарками.
  final bool group;
  final List<Map<String, dynamic>> members;
  final RichDocument document;
  final TextStyle style;

  /// Отступы поля внутри плашки.
  final EdgeInsets padding;
  final Widget Function(String hint) field;
  final String hint;

  /// Две строки и больше.
  final bool multiline;

  /// Поле закрыто записью голосового.
  final bool hidden;

  /// Сюда пишется true, когда в поле показать негде.
  final ValueNotifier<bool>? elsewhere;

  @override
  State<TypingField> createState() => _TypingFieldState();
}

class _TypingFieldState extends State<TypingField> {
  /// Последние печатавшие: ими значок дорисовывается, пока исчезает.
  _Now? _last;

  void _report(bool value) {
    final elsewhere = widget.elsewhere;
    if (elsewhere == null || elsewhere.value == value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) elsewhere.value = value;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: Listenable.merge([widget.account.activity, widget.document]),
          builder: (context, _) {
            final now = _Now.of(widget.account, widget.chatId);
            if (now != null) _last = now;
            final shown = now ?? _last;
            final empty = widget.document.isEmpty;
            // Значок правее набранного: с аватарками, а если тесно — одними точками
            final faces = shown != null && !empty && widget.group && _fits(context, box.maxWidth, shown, faces: true);
            final fits = faces || (shown != null && !empty && _fits(context, box.maxWidth, shown, faces: false));
            _report(now != null && (widget.hidden || (!empty && !fits)));
            return TweenAnimationBuilder<double>(
              tween: Tween(end: now == null || widget.hidden ? 0 : 1),
              duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) {
                if (v == 0 && now == null) _last = null;
                final inHint = v > 0 && empty && shown != null;
                return Stack(children: [
                  Padding(padding: widget.padding, child: widget.field(inHint ? '' : widget.hint)),
                  if (inHint) _hint(context, shown, v, box.maxWidth),
                  if (v > 0 && fits) _chip(context, shown, v, faces),
                ]);
              },
            );
          },
        ),
      );

  // Помещается ли набранное вместе со значком в одну строку
  bool _fits(BuildContext context, double width, _Now now, {required bool faces}) {
    final pieces = widget.document.pieces;
    if (widget.multiline || pieces.length != 1 || pieces.first.code) return false;
    // 12 — запас на жирное начертание и курсор
    return widget.padding.left + _textWidth(context, pieces.first.text.text) + 12 + _chipWidth(now, faces) + widget.padding.right <= width;
  }

  double _textWidth(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: widget.style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  double _chipWidth(_Now now, bool faces) {
    final mark = TypingDots.widthFor(voice: now.voice);
    return faces ? 4 + _Faces.widthFor(now.names.length) + 7 + mark + 10 : max(40, 10 + mark + 10);
  }

  // Вместо «Сообщение…»: подсказка уезжает вверх, «печатает» выезжает снизу
  Widget _hint(BuildContext context, _Now now, double v, double width) {
    final t = Tokens.of(context);
    final style = widget.style.copyWith(color: t.muted);
    Widget line(double opacity, double shift, Widget child) => Positioned.fill(
          child: Transform.translate(
            offset: Offset(0, shift),
            child: Opacity(opacity: opacity, child: Align(alignment: Alignment.centerLeft, child: child)),
          ),
        );
    // Курсор мигает в начале поля: строка начинается правее, чтобы не лежать на нём
    const indent = 10.0;
    // Узкое поле: имена не помещаются — остаются аватарки и «печатают»
    var phrase = now.phrase(widget.group);
    final room = width - widget.padding.horizontal - indent - (widget.group ? _Faces.widthFor(now.names.length) + 8 : 0) - 8 - TypingDots.widthFor(voice: now.voice);
    if (widget.group && _textWidth(context, phrase) > room) phrase = now.verb;
    return Positioned(
      left: widget.padding.left,
      right: widget.padding.right,
      top: widget.padding.top - 2,
      height: 24,
      child: IgnorePointer(
        child: ClipRect(
          child: Stack(children: [
            if (v < 1) line(1 - v, -24 * v, Text(widget.hint, maxLines: 1, style: style)),
            line(
              v,
              24 * (1 - v),
              Row(key: const ValueKey('typing-hint'), mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: indent),
                if (widget.group) ...[_Faces(widget.account, now, widget.members, ring: t.surf2), const SizedBox(width: 8)],
                Flexible(child: Text(phrase, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
                const SizedBox(width: 8),
                TypingDots(voice: now.voice, color: t.accent),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  // При набранном тексте — только лица и точки у правого края
  Widget _chip(BuildContext context, _Now now, double v, bool faces) {
    final t = Tokens.of(context);
    return Positioned(
      right: widget.padding.right,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Center(
          child: Opacity(
            opacity: v,
            child: Transform.scale(
              scale: .8 + .2 * v,
              child: Container(
                key: const ValueKey('typing-chip'),
                width: _chipWidth(now, faces),
                height: 28,
                padding: EdgeInsets.only(left: faces ? 4 : 0),
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(14)),
                child: Row(mainAxisAlignment: faces ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
                  if (faces) ...[_Faces(widget.account, now, widget.members, ring: t.sideBg), const SizedBox(width: 7)],
                  TypingDots(voice: now.voice, color: t.accent),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Аватарки печатающих внахлёст: до трёх, дальше «+N».
class _Faces extends StatelessWidget {
  const _Faces(this.account, this.now, this.members, {required this.ring});

  final AccountSession account;
  final _Now now;
  final List<Map<String, dynamic>> members;

  /// Цвет фона под ними: им обведён каждый кружок.
  final Color ring;

  static const _outer = 22.0, _step = 16.0;

  static double widthFor(int count) => _outer + _step * (min(count, 4) - 1);

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final shown = min(now.names.length, 3), more = now.names.length - shown;
    Widget disc(int i, Widget child) => Positioned(
          left: _step * i,
          child: Container(
            width: _outer,
            height: _outer,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
            child: child,
          ),
        );
    String? tagOf(int? id) => members.where((m) => (m['id'] as num?)?.toInt() == id).firstOrNull?['tag'] as String?;
    return SizedBox(
      width: widthFor(now.names.length),
      height: _outer,
      child: Stack(children: [
        for (var i = 0; i < shown; i++)
          disc(
            i,
            Avatar(
              size: 18,
              fontSize: 8,
              letters: initials(now.names[i]),
              color: avatarColorName(now.ids[i] ?? 0, tagOf(now.ids[i])),
              url: now.ids[i] == null ? null : account.avatarUrl('users', now.ids[i]!),
            ),
          ),
        if (more > 0)
          disc(
            shown,
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: t.chip, shape: BoxShape.circle),
              child: Text('+$more', style: uiText(8, 700, t.text2, line: 10), textScaler: TextScaler.noScaling),
            ),
          ),
      ]),
    );
  }
}

/// Три прыгающие точки, а при записи голосового — пять столбиков.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, required this.voice, required this.color});

  final bool voice;
  final Color color;

  static double widthFor({required bool voice}) => voice ? 22.5 : 18;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final _run = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  @override
  void didUpdateWidget(TypingDots old) {
    super.didUpdateWidget(old);
    if (old.voice != widget.voice) _start();
  }

  void _start() {
    _run.duration = Duration(milliseconds: widget.voice ? 900 : 1200);
    if (reduceMotion(context)) {
      _run.stop();
    } else {
      _run.repeat();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size(TypingDots.widthFor(voice: widget.voice), 14),
          painter: _DotsPainter(_run, widget.voice, widget.color, still: reduceMotion(context)),
        ),
      );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.run, this.voice, this.color, {required this.still}) : super(repaint: run);

  final Animation<double> run;
  final bool voice, still;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    final middle = size.height / 2;
    if (voice) {
      for (var i = 0; i < 5; i++) {
        final phase = (run.value - i * .12 / .9) % 1;
        final height = still ? 9.0 : 4 + 9 * Curves.easeInOut.transform(1 - (phase * 2 - 1).abs());
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * 5.0, middle - height / 2, 2.5, height), const Radius.circular(2)), paint);
      }
      return;
    }
    // Все три одного размера и яркости, различаются только высотой в прыжке
    for (var i = 0; i < 3; i++) {
      final phase = (run.value - i * .15) % 1;
      final up = still || phase >= .6 ? 0.0 : Curves.easeInOut.transform(1 - (phase / .3 - 1).abs());
      canvas.drawCircle(Offset(2.0 + i * 7, still ? middle : middle + 1.5 - 4 * up), 2, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.voice != voice || old.color != color || old.still != still;
}
