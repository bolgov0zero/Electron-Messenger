// Поле сообщения с оформлением прямо в нём (.fmt-ce): жирный, курсив, код и секрет видны сразу, блок кода —
// отдельная тёмная плашка. Знаков разметки в поле нет: она получается из признаков букв при отправке.
import 'mobile/format_menu.dart';
import '../platform/mobile.dart';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/rich_text.dart';
import '../platform/spell.dart';
import 'design/controls.dart';
import 'design/tokens.dart';

/// Поле одной части: рядом с текстом держит признаки каждого знака и передвигает их вслед за правками.
class FormatController extends TextEditingController with SpellChecking {
  FormatController({this.spellEnabled = true});

  @override
  final bool spellEnabled;

  List<int> marks = [];

  /// Чем набирать дальше: кнопку нажали без выделения. Сбрасывается, как только курсор ушёл.
  int? typing;

  @override
  set value(TextEditingValue next) {
    final old = super.value;
    if (next.text != old.text) {
      _splice(old.text, next);
      typing = null;
    } else if (next.selection != old.selection) {
      typing = null;
    }
    super.value = next;
  }

  void load(String text, List<int> marks, {int? caret}) {
    this.marks = text.length == marks.length ? [...marks] : List.filled(text.length, 0, growable: true);
    typing = null;
    super.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: caret ?? text.length));
    respell();
  }

  // Что вырезали и что вставили: вставленное берёт оформление заменённого или того, что левее
  void _splice(String old, TextEditingValue next) {
    final text = next.text, shortest = min(old.length, text.length);
    var suffix = 0;
    final caret = next.selection.isValid ? next.selection.end : -1;
    // Среди одинаковых букв место правки подсказывает курсор
    if (caret >= 0 && caret <= text.length && old.endsWith(text.substring(caret))) {
      suffix = text.length - caret;
    } else {
      while (suffix < shortest && old[old.length - 1 - suffix] == text[text.length - 1 - suffix]) {
        suffix++;
      }
    }
    var prefix = 0;
    while (prefix < shortest - suffix && old[prefix] == text[prefix]) {
      prefix++;
    }
    final removed = old.length - suffix - prefix;
    final mark = typing ?? (removed > 0 ? marks[prefix] : (prefix > 0 ? marks[prefix - 1] : 0));
    marks = [...marks.take(prefix), ...List.filled(text.length - suffix - prefix, mark), ...marks.skip(old.length - suffix)];
  }

  TextSelection get _caret => selection.isValid ? selection : TextSelection.collapsed(offset: text.length);

  int _marksAt(int at) {
    if (at > 0 && text[at - 1] != '\n') return marks[at - 1];
    if (at < marks.length) return marks[at];
    return at > 0 ? marks[at - 1] : 0;
  }

  static bool _whole(int bit) => bit == Mark.code || bit == Mark.secret;

  /// Включено ли оформление под курсором или во всём выделенном.
  bool has(int bit) {
    final s = _caret;
    if (s.isCollapsed) return (typing ?? _marksAt(s.start)) & bit != 0;
    if (_whole(bit)) return marks[s.start] & bit != 0;
    for (var i = s.start; i < s.end; i++) {
      if (text[i] != '\n' && marks[i] & bit == 0) return false;
    }
    return true;
  }

  // Убрать признак со всего отрезка, внутри которого стоит знак [at]
  void _unwrap(int at, int bit) {
    var from = at, to = at;
    while (from > 0 && marks[from - 1] & bit != 0) {
      from--;
    }
    while (to < marks.length && marks[to] & bit != 0) {
      to++;
    }
    for (var i = from; i < to; i++) {
      marks[i] &= ~bit;
    }
  }

  /// Кнопка оформления (Fmt.cmd).
  void toggle(int bit) {
    final s = _caret;
    if (s.isCollapsed) {
      final current = typing ?? _marksAt(s.start);
      // Курсор внутри кода: оформление снимается со всего куска
      if (bit == Mark.code && typing == null && current & bit != 0) {
        _unwrap(s.start > 0 && marks[s.start - 1] & bit != 0 ? s.start - 1 : s.start, bit);
      } else {
        typing = current ^ bit;
      }
    } else if (_whole(bit)) {
      if (marks[s.start] & bit != 0) {
        _unwrap(s.start, bit);
      } else {
        // Выделенное становится кодом или секретом обычным текстом
        marks.fillRange(s.start, s.end, bit);
      }
    } else {
      final on = has(bit);
      for (var i = s.start; i < s.end; i++) {
        marks[i] = on ? marks[i] & ~bit : marks[i] | bit;
      }
    }
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    final composing = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    // Поля плашки кода (1px 4px) раздвигают соседние буквы
    bool isCode(int i) => i >= 0 && i < marks.length && marks[i] & Mark.code != 0;
    final wrong = misspelled;
    (int, double, bool, bool) look(int i, int next) => (
          marks.length == text.length ? marks[i] : 0,
          isCode(i) ? 0 : (isCode(next) ? 4.0 : 0) + (isCode(i - 1) ? 4.0 : 0),
          composing.isValid && i >= composing.start && i < composing.end,
          !isCode(i) && wrong.any((r) => i >= r.start && i < r.end),
        );
    int step(int i) => i + 1 < text.length && text.codeUnitAt(i) >= 0xD800 && text.codeUnitAt(i) <= 0xDBFF ? 2 : 1;

    final spans = <TextSpan>[];
    var from = 0;
    while (from < text.length) {
      final key = look(from, from + step(from));
      var to = from + step(from);
      while (to < text.length && look(to, to + step(to)) == key) {
        to += step(to);
      }
      final (mark, space, underline, misspelt) = key;
      var piece = const TextStyle();
      if (mark & Mark.bold != 0) {
        final light = (base.color?.computeLuminance() ?? 0) > .4;
        piece = piece.copyWith(fontWeight: FontWeight.w700, fontVariations: [FontVariation('wght', light ? 675 : 700)]);
      }
      if (mark & Mark.italic != 0) piece = piece.copyWith(fontStyle: FontStyle.italic);
      if (mark & Mark.code != 0) {
        final mono = monoText(base.fontSize! * .88, base.color!, line: 20);
        piece = piece.copyWith(fontFamily: mono.fontFamily, fontFamilyFallback: mono.fontFamilyFallback, fontSize: mono.fontSize, fontVariations: const []);
      }
      if (space > 0) piece = piece.copyWith(letterSpacing: space);
      if (underline) {
        piece = piece.copyWith(decoration: TextDecoration.underline);
      } else if (misspelt) {
        piece = piece.merge(spellStyle());
      }
      spans.add(TextSpan(text: text.substring(from, to), style: piece));
      from = to;
    }
    return TextSpan(style: base, children: spans);
  }
}

/// Часть поля: строки или блок кода.
class InputPiece {
  InputPiece({required this.code});

  final bool code;
  late final text = FormatController(spellEnabled: !code);
  late final FocusNode focus;
  final key = GlobalKey();

  Piece get piece => code ? Piece.code(text.text) : Piece(text.text, text.marks);

  RenderEditable? get editable {
    final state = key.currentState;
    return state is TextSelectionGestureDetectorBuilderDelegate
        ? (state as TextSelectionGestureDetectorBuilderDelegate).editableTextKey.currentState?.renderEditable
        : null;
  }

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// Набранное целиком: части поля, курсор и то, что с ними делают кнопки и клавиши.
class RichDocument extends ChangeNotifier {
  RichDocument({this.onKey}) {
    pieces = [_piece(code: false)];
    current = pieces.first;
  }

  /// Сначала клавишу смотрит поле ввода (подсказка, отправка, сочетания).
  final KeyEventResult Function(KeyEvent event)? onKey;

  late List<InputPiece> pieces;

  /// Часть, где стоял курсор последним.
  late InputPiece current;

  var _quiet = false;
  var _disposed = false;

  InputPiece _piece({required bool code}) {
    final piece = InputPiece(code: code);
    piece.focus = FocusNode(onKeyEvent: (_, event) => _key(piece, event));
    piece.focus.addListener(() {
      if (piece.focus.hasFocus && current != piece) {
        current = piece;
        _changed();
      }
    });
    piece.text.addListener(_changed);
    return piece;
  }

  void _changed() {
    if (!_quiet && !_disposed) notifyListeners();
  }

  // Поле ещё держит контроллер убранной части: освобождаем после кадра
  void _drop(Iterable<InputPiece> gone) {
    for (final piece in gone) {
      piece.text.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) => piece.dispose());
    }
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  String get markup => toMarkup([for (final p in pieces) p.piece]);

  /// Набранное без оформления.
  String get plain => pieces.map((p) => p.text.text).join('\n');

  bool get isEmpty => pieces.length == 1 && !pieces.first.code && pieces.first.text.text.isEmpty;

  /// Показать разметку (черновик, правка); курсор — в конце.
  void load(String markup) {
    final next = fromMarkup(markup);
    final focused = pieces.any((p) => p.focus.hasFocus);
    _quiet = true;
    final old = pieces;
    pieces = [
      for (final (i, piece) in next.indexed) i < old.length && old[i].code == piece.code ? old[i] : _piece(code: piece.code),
    ];
    for (final (i, piece) in next.indexed) {
      pieces[i].text.load(piece.text, piece.marks);
    }
    current = pieces.last;
    _drop(old.where((p) => !pieces.contains(p)));
    _quiet = false;
    if (focused) focus();
    _changed();
  }

  void focus() => current.focus.requestFocus();

  /// Заменить отрезок в части с курсором.
  void replace(int start, int end, String value) {
    final c = current.text;
    c.value = TextEditingValue(text: c.text.replaceRange(start, end, value), selection: TextSelection.collapsed(offset: start + value.length));
  }

  TextSelection get selection {
    final c = current.text;
    return c.selection.isValid ? c.selection : TextSelection.collapsed(offset: c.text.length);
  }

  void insert(String value) => replace(selection.start, selection.end, value);

  String get textBeforeCaret => current.text.text.substring(0, selection.start);

  bool has(int bit) => !current.code && current.text.has(bit);

  void toggle(int bit) {
    if (!current.code) current.text.toggle(bit);
  }

  // Поставить курсор в часть
  void _go(InputPiece piece, int offset) {
    current = piece;
    piece.text.selection = TextSelection.collapsed(offset: offset);
    piece.focus.requestFocus();
    _changed();
  }

  InputPiece _text(String text, List<int> marks) => _piece(code: false)..text.load(text, marks);

  // Части с [from] по [to] заменить на [next]; последней в поле всегда остаётся строка
  void _swap(int from, int to, List<InputPiece> next) {
    final gone = pieces.sublist(from, to);
    pieces = [...pieces.take(from), ...next, ...pieces.skip(to)];
    if (pieces.isEmpty || pieces.last.code) pieces.add(_piece(code: false));
    _drop(gone.where((p) => !pieces.contains(p)));
  }

  /// Кнопка «{ }»: выделенное или строка становится блоком кода; в блоке — обратно строками (insertBlock).
  void toggleBlock() {
    final i = pieces.indexOf(current);
    if (current.code) return _merge(i, keep: true);
    final c = current.text, text = c.text, marks = c.marks;
    var a = selection.start, b = selection.end;
    if (a == b) {
      final start = a == 0 ? 0 : text.lastIndexOf('\n', a - 1) + 1;
      var end = text.indexOf('\n', a);
      if (end < 0) end = text.length;
      // Курсор в конце строки с текстом — пустой блок под ней, иначе блоком становится вся строка
      if (text.substring(start, end).trim().isNotEmpty && text.substring(a, end).trim().isEmpty) {
        a = b = end;
      } else {
        a = start;
        b = end;
      }
    } else {
      if (text[b - 1] == '\n') b--;
      if (a < b && text[a] == '\n') a++;
    }
    final before = text.substring(0, a).trimRight();
    var after = b;
    while (after < text.length && text[after].trim().isEmpty) {
      after++;
    }
    final block = _piece(code: true)..text.load(text.substring(a, b).replaceFirst(RegExp(r'\n+$'), ''), const []);
    _swap(i, i + 1, [
      if (before.isNotEmpty) _text(before, marks.sublist(0, before.length)),
      block,
      if (text.substring(after).trim().isNotEmpty) _text(text.substring(after), marks.sublist(after)),
    ]);
    _go(block, block.text.text.length);
  }

  // Убрать блок кода под номером [i]: соседние строки срастаются, код при [keep] остаётся между ними
  void _merge(int i, {required bool keep}) {
    final from = i > 0 && !pieces[i - 1].code ? i - 1 : i;
    final to = i + 1 < pieces.length && !pieces[i + 1].code ? i + 2 : i + 1;
    var text = '';
    final marks = <int>[];
    var caret = 0;
    for (var k = from; k < to; k++) {
      final p = pieces[k];
      if (k == i && !keep) continue;
      if (p.text.text.isNotEmpty) {
        if (text.isNotEmpty) {
          text += '\n';
          marks.add(0);
        }
        text += p.text.text;
        marks.addAll(p.code ? List.filled(p.text.text.length, 0) : p.text.marks);
      }
      if (k <= i) caret = text.length;
    }
    final line = _text(text, marks);
    _swap(from, to, [line]);
    _go(line, caret);
  }

  /// Enter в блоке кода на пустой последней строке выводит из блока. false — это обычный перенос.
  bool leaveBlock() {
    final c = current.text;
    if (!current.code || !selection.isCollapsed || selection.start != c.text.length || !c.text.endsWith('\n')) return false;
    c.load(c.text.substring(0, c.text.length - 1), const []);
    final i = pieces.indexOf(current);
    if (i + 1 >= pieces.length || pieces[i + 1].code) pieces.insert(i + 1, _piece(code: false));
    _go(pieces[i + 1], 0);
    return true;
  }

  // Переходы между частями клавишами: стрелки у краёв и Backspace в начале
  KeyEventResult _key(InputPiece piece, KeyEvent event) {
    current = piece;
    final first = onKey?.call(event) ?? KeyEventResult.ignored;
    if (first != KeyEventResult.ignored) return first;
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent || keyboard.isShiftPressed || keyboard.isAltPressed || keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final s = selection, i = pieces.indexOf(piece), length = piece.text.text.length;
    if (!s.isCollapsed || i < 0) return KeyEventResult.ignored;
    final previous = i > 0 ? pieces[i - 1] : null, next = i + 1 < pieces.length ? pieces[i + 1] : null;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.backspace && s.start == 0) {
      if (piece.code && length == 0) {
        _merge(i, keep: false);
      } else if (previous == null) {
        return KeyEventResult.ignored;
      } else {
        // Пустая строка между блоками убирается, последняя остаётся
        final end = previous.text.text.length;
        if (!piece.code && length == 0 && next != null) _swap(i, i + 1, const []);
        _go(previous, end);
      }
      return KeyEventResult.handled;
    }
    // Верхняя и нижняя строки на экране: строка текста может переноситься
    bool onEdge(int edge) {
      final editable = piece.editable;
      if (editable == null) return true;
      double top(int at) => editable.getLocalRectForCaret(TextPosition(offset: at)).top;
      return (top(s.start) - top(edge)).abs() < 2;
    }

    if (previous != null && ((key == LogicalKeyboardKey.arrowUp && onEdge(0)) || (key == LogicalKeyboardKey.arrowLeft && s.start == 0))) {
      _go(previous, previous.text.text.length);
      return KeyEventResult.handled;
    }
    if (next != null && ((key == LogicalKeyboardKey.arrowDown && onEdge(length)) || (key == LogicalKeyboardKey.arrowRight && s.start == length))) {
      _go(next, 0);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final piece in pieces) {
      piece.dispose();
    }
    super.dispose();
  }
}

/// Подложки под кодом в строке (плашка) и секретом (лиловое с пунктиром).
class _Under extends CustomPainter {
  _Under(this.piece, this.code) : super(repaint: piece.text);

  final InputPiece piece;
  final Color code;

  static const _line = 20.0;

  @override
  void paint(Canvas canvas, Size size) {
    final editable = piece.editable, c = piece.text;
    if (editable == null || !editable.hasSize || c.marks.length != c.text.length) return;
    for (final bit in const [Mark.code, Mark.secret]) {
      var from = 0;
      while (from < c.marks.length) {
        if (c.marks[from] & bit == 0) {
          from++;
          continue;
        }
        var to = from;
        while (to < c.marks.length && c.marks[to] & bit != 0) {
          to++;
        }
        // Куски одной строки экрана объединяются
        final lines = <int, Rect>{};
        for (final box in editable.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: to))) {
          final rect = box.toRect(), row = (rect.center.dy / _line).floor();
          lines[row] = lines[row]?.expandToInclude(rect) ?? rect;
        }
        for (final MapEntry(key: row, value: rect) in lines.entries) {
          if (rect.width < 1) continue;
          if (bit == Mark.code) {
            canvas.drawRRect(
                RRect.fromRectAndRadius(Rect.fromLTRB(rect.left - 4, row * _line + .5, rect.right + 4, row * _line + 19.5), const Radius.circular(6)),
                Paint()..color = code);
          } else {
            final area = Rect.fromLTRB(rect.left, row * _line, rect.right, row * _line + 20);
            canvas.drawRRect(RRect.fromRectAndRadius(area, const Radius.circular(3)), Paint()..color = const Color(0x388E6CF0));
            final dot = Paint()..color = const Color(0xFFB79BFF);
            for (var x = area.left + .75; x < area.right; x += 3) {
              canvas.drawCircle(Offset(x, area.bottom - .75), .75, dot);
            }
          }
        }
        from = to;
      }
    }
  }

  @override
  bool shouldRepaint(_Under old) => true;
}

/// Само поле: части друг под другом, выше 120 точек прокручивается.
class RichInput extends StatelessWidget {
  const RichInput({super.key, required this.document, required this.style, required this.hint, this.onPaste});

  /// Вставка из меню поля: с файлами и картинками, как по Ctrl/Cmd+V.
  final VoidCallback? onPaste;

  final RichDocument document;
  final TextStyle style;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return ListenableBuilder(
      listenable: document,
      builder: (context, _) {
        final pieces = document.pieces;
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 120),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              for (final (i, piece) in pieces.indexed) _build(t, i, piece, pieces),
            ]),
          ),
        );
      },
    );
  }

  Widget _build(Tokens t, int i, InputPiece piece, List<InputPiece> pieces) {
    final ink = piece.code ? const Color(0xFFD6E2EE) : t.text;
    final text = piece.code ? monoText(12.5, ink, line: 18.75) : style;
    final Widget field = EdgeCaret(child: TextField(
      contextMenuBuilder: (context, state) => isMobile && SystemContextMenu.isSupportedByField(state)
          ? FormatMenu(state: state, document: document, onPaste: onPaste)
          : inputMenu(context, state, onPaste: onPaste),
      // Новое нажатие по тексту — меню снова обычное
      onTap: isMobile ? () => resetFormatMenu(document) : null,
      key: piece.key,
      controller: piece.text,
      focusNode: piece.focus,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      scrollPhysics: const NeverScrollableScrollPhysics(),
      style: text,
      strutStyle: StrutStyle.fromTextStyle(text, forceStrutHeight: true),
      cursorColor: ink,
      cursorWidth: 1,
      // Нажатие по ленте, панели или меню не должно отбирать фокус у поля
      onTapOutside: (_) {},
      decoration: InputDecoration.collapsed(hintText: i == 0 && pieces.length == 1 ? hint : null, hintStyle: style.copyWith(color: t.muted)),
    ));
    if (piece.code) {
      return Container(
        key: ValueKey(piece),
        margin: EdgeInsets.only(top: i > 0 && pieces[i - 1].code ? 0 : 2, bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: const Color(0xFF0B0E13), borderRadius: BorderRadius.circular(10)),
        child: ExactLines(line: 18.75, child: field),
      );
    }
    return CustomPaint(key: ValueKey(piece), painter: _Under(piece, t.accent.withValues(alpha: .12)), child: field);
  }
}
