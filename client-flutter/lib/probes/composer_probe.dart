// Проба поля ввода: оформление на лету, Enter и Shift+Enter, выделение, ввод с IME, проверка орфографии.
import 'dart:async';
import 'dart:io' show Platform, stdout;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/emoji_font.dart';

/// Разметка сообщения та же, что в client/src/fmt.js: **жирный**, __курсив__, `код`, ||секрет||.
/// Текст в поле остаётся разметкой; меняется только его вид.
///
/// Подчёркивание ошибок рисуется здесь же: если отдать проверку орфографии самому TextField
/// (spellCheckConfiguration), он строит текст своим кодом и всё оформление пропадает.
class MarkupController extends TextEditingController {
  bool hideMarkers = false;
  List<TextRange> _misspelled = const [];
  String _checked = '';

  static final _token = RegExp(r'\*\*([^*\n]+)\*\*|__([^_\n]+)__|`([^`\n]+)`|\|\|(?! )([^|\n]*[^|\n ])\|\|');

  void setMisspelled(String checkedText, List<TextRange> ranges) {
    _checked = checkedText;
    _misspelled = ranges;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final scheme = Theme.of(context).colorScheme;
    // Скрытый маркер остаётся в тексте (курсор по нему ходит), но почти не занимает места
    final marker = hideMarkers ? const TextStyle(fontSize: 0.01, color: Colors.transparent) : TextStyle(color: scheme.outline);

    // Сначала разметка даёт отрезки со своим видом, затем они режутся по границам ошибок и набора IME
    final styled = <(int, int, TextStyle)>[];
    for (final m in _token.allMatches(text)) {
      final group = [1, 2, 3, 4].firstWhere((i) => m.group(i) != null);
      final mark = (m.end - m.start - m.group(group)!.length) ~/ 2;
      final inner = switch (group) {
        1 => const TextStyle(fontWeight: FontWeight.w700),
        2 => const TextStyle(fontStyle: FontStyle.italic),
        3 => TextStyle(fontFamily: 'Menlo', fontFamilyFallback: const ['Consolas'], backgroundColor: scheme.surfaceContainerHighest),
        _ => TextStyle(backgroundColor: scheme.outlineVariant),
      };
      styled
        ..add((m.start, m.start + mark, marker))
        ..add((m.start + mark, m.end - mark, inner))
        ..add((m.end - mark, m.end, marker));
    }
    // Ошибки относятся к проверенному тексту: пока новый не проверен, оставляем только совпадающее начало
    var same = 0;
    while (same < text.length && same < _checked.length && text[same] == _checked[same]) {
      same++;
    }
    final wrong = [for (final r in _misspelled) if (r.end <= same) r];
    final composing = withComposing && value.isComposingRangeValid ? value.composing : null;

    final cuts = <int>{0, text.length};
    for (final s in styled) {
      cuts..add(s.$1)..add(s.$2);
    }
    for (final r in [...wrong, ?composing]) {
      cuts..add(r.start)..add(r.end);
    }
    final points = cuts.toList()..sort();
    final spans = <InlineSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final from = points[i], to = points[i + 1];
      var segment = const TextStyle();
      for (final s in styled) {
        if (s.$1 <= from && to <= s.$2) segment = segment.merge(s.$3);
      }
      if (wrong.any((r) => r.start <= from && to <= r.end)) {
        segment = segment.merge(const TextStyle(decoration: TextDecoration.underline, decorationColor: Colors.red, decorationStyle: TextDecorationStyle.wavy));
      } else if (composing != null && composing.start <= from && to <= composing.end) {
        segment = segment.merge(const TextStyle(decoration: TextDecoration.underline));
      }
      final part = text.substring(from, to);
      // С набором клиента (Windows) эмодзи идут отдельными кусками; сам текст и позиции курсора не меняются
      spans.add(clientEmojiLoaded ? TextSpan(style: segment, children: emojiSpans(part)) : TextSpan(text: part, style: segment));
    }
    return TextSpan(style: style, children: spans);
  }
}

/// Проверка орфографии средствами системы. В самом Flutter для компьютеров её нет,
/// поэтому спрашиваем систему: macOS — MainFlutterWindow.swift, Windows — runner/probe_native.cpp.
/// Для Linux понадобится такой же мост.
class SystemSpellCheck {
  static const _channel = MethodChannel('probe/spellcheck');

  Future<List<SuggestionSpan>> check(String text) async {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux) || text.isEmpty) return const [];
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('check', text) ?? const [];
    return [
      for (final r in raw)
        SuggestionSpan(
          TextRange(start: r['start']! as int, end: r['end']! as int),
          (r['suggestions']! as List).cast<String>(),
        ),
    ];
  }
}

class ComposerProbe extends StatefulWidget {
  const ComposerProbe({super.key});

  @override
  State<ComposerProbe> createState() => _ComposerProbeState();
}

class _ComposerProbeState extends State<ComposerProbe> {
  final _controller = MarkupController()
    ..text = 'Проверка **жирного**, __курсива__, `кода` и ||секрета||. Ошипка для проверки орфографии. 👍🏽 ❤️ 1️⃣ #️⃣';
  final _sent = <String>[];
  late final _focus = FocusNode(onKeyEvent: _onKey);

  // Enter отправляет, Shift+Enter переносит строку. Пока идёт набор через IME, Enter принадлежит ему
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.enter) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed || _controller.value.composing.isValid) return KeyEventResult.ignored;
    final text = _controller.text.trim();
    if (text.isNotEmpty) {
      setState(() => _sent.add(text));
      _controller.clear();
    }
    return KeyEventResult.handled;
  }

  Timer? _spellTimer;
  String _spellText = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_scheduleSpell);
    _scheduleSpell();
  }

  // Проверяем после паузы в наборе; повторно один и тот же текст не проверяем
  void _scheduleSpell() {
    final text = _controller.text;
    if (text == _spellText) return;
    _spellText = text;
    _spellTimer?.cancel();
    _spellTimer = Timer(const Duration(milliseconds: 300), () async {
      final found = await SystemSpellCheck().check(text);
      if (!mounted || _controller.text != text) return;
      _controller.setMisspelled(text, [for (final s in found) s.range]);
      if (Platform.environment['PROBE_TYPE'] == '1') {
        for (final s in found) {
          stdout.writeln('PROBE_SPELL «${text.substring(s.range.start, s.range.end)}» → ${s.suggestions.take(3).join(', ')}');
        }
      }
    });
  }

  @override
  void dispose() {
    _spellTimer?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            title: const Text('Прятать знаки разметки'),
            value: _controller.hideMarkers,
            onChanged: (v) => setState(() => _controller.hideMarkers = v),
          ),
          Expanded(
            child: ListView(children: [
              for (final s in _sent) Padding(padding: const EdgeInsets.only(bottom: 8), child: SelectionArea(child: clientEmojiLoaded ? Text.rich(TextSpan(children: emojiSpans(s))) : Text(s))),
            ]),
          ),
          TextField(
            controller: _controller,
            focusNode: _focus,
            autofocus: true,
            minLines: 1,
            maxLines: 8,
            decoration: const InputDecoration(hintText: 'Сообщение…', border: OutlineInputBorder()),
          ),
        ]),
      );
}
