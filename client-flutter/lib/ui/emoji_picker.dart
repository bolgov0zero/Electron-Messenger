// Панель смайлов (shared/emoji-panel.js): поиск, разделы, частые, оттенок кожи. Одна и та же у кнопки в поле
// ввода, сбоку от переписки и в капсуле реакций. Размеры сняты с нынешнего клиента.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/gif.dart';
import 'design/motion.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'gif_panel.dart';

/// Разделы и слова для поиска (assets/emoji.json из emoji-data.js).
class EmojiData {
  const EmojiData(this.groups, this.keywords);

  final List<({String key, String name, List<String> items})> groups;
  final Map<String, String> keywords;

  static EmojiData? _cached;
  static Future<EmojiData>? _loading;
  static EmojiData? get cached => _cached;

  static Future<EmojiData> load() => _loading ??= rootBundle.loadString('assets/emoji.json').then((text) {
        final json = jsonDecode(text) as Map<String, dynamic>;
        return _cached = EmojiData([
          for (final g in (json['groups'] as List).cast<Map<String, dynamic>>())
            (key: g['key'] as String, name: g['name'] as String, items: (g['items'] as List).cast<String>())
        ], (json['keywords'] as Map).cast<String, String>());
      });

  /// Найденное по убыванию близости: слово целиком 3, начало слова 2, название раздела 1,5, внутри слова 1.
  List<String> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final seen = <String>{};
    final out = <(String, double, int)>[];
    for (final g in groups) {
      final inGroup = g.name.toLowerCase().contains(q);
      for (final e in g.items) {
        if (seen.contains(e)) continue;
        final words = (keywords[e] ?? '').split(' ');
        final double score = words.contains(q)
            ? 3
            : words.any((w) => w.startsWith(q))
                ? 2
                : inGroup
                    ? 1.5
                    : words.any((w) => w.contains(q))
                        ? 1
                        : 0;
        if (score > 0) {
          seen.add(e);
          out.add((e, score, out.length));
        }
      }
    }
    out.sort((a, b) => a.$2 == b.$2 ? a.$3.compareTo(b.$3) : b.$2.compareTo(a.$2));
    return [for (final x in out) x.$1];
  }
}

const _tones = ['', '\u{1F3FB}', '\u{1F3FC}', '\u{1F3FD}', '\u{1F3FE}', '\u{1F3FF}'];
const _toneColors = [Color(0xFFFFCC4D), Color(0xFFF7DECE), Color(0xFFE0BB95), Color(0xFFBF8F68), Color(0xFF9B643D), Color(0xFF594539)];
// ignore: valid_regexps
final _modifierBase = RegExp(r'^\p{Emoji_Modifier_Base}$', unicode: true);

/// Оттенок получают только одиночные знаки, к которым он применим; составные остаются как есть.
String toned(String emoji, int tone) {
  if (tone == 0) return emoji;
  final base = emoji.replaceAll('\uFE0F', '');
  return base.runes.length == 1 && _modifierBase.hasMatch(base) ? '$base${_tones[tone]}' : emoji;
}

const _tabIcons = {
  'freq': AppIcon.clock,
  'smile': AppIcon.smile,
  'hands': AppIcon.hand,
  'people': AppIcon.people,
  'nature': AppIcon.paw,
  'food': AppIcon.utensils,
  'travel': AppIcon.plane,
  'act': AppIcon.trophy,
  'obj': AppIcon.bulb,
  'sym': AppIcon.heart,
  'flag': AppIcon.flag,
};

class EmojiPicker extends StatefulWidget {
  const EmojiPicker({
    super.key,
    required this.account,
    required this.onPick,
    this.columns = 8,
    this.rail = false,
    this.footer = true,
    this.onDock,
    this.autofocus = true,
    this.searchFocus,
    this.gif,
    this.onGif,
  });

  final AccountSession account;
  final ValueChanged<String> onPick;
  final int columns;
  /// Колонка разделов слева (боковая панель).
  final bool rail;
  /// Нижняя полоса с названием и оттенком кожи; без неё (реакции) оттенок не применяется.
  final bool footer;
  final VoidCallback? onDock;
  final bool autofocus;
  final FocusNode? searchFocus;
  /// Есть GIF — сверху переключатель «Смайлы | GIF».
  final GifService? gif;
  final void Function(Map<String, dynamic> attachment)? onGif;

  /// Для снимка без человека: открыть сразу вкладку GIF.
  static var startWithGifs = false;

  @override
  State<EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<EmojiPicker> {
  static const _headerHeight = 29.0;

  final _search = TextEditingController();
  late final _focus = widget.searchFocus ?? FocusNode();
  final _scroll = ScrollController();
  EmojiData? _data = EmojiData.cached;
  var _active = 0;
  // После нажатия на вкладку она остаётся выбранной, пока человек сам не прокрутит
  int? _locked;
  String? _hovered;
  /// Выбранный стрелками смайл (его вставит Enter).
  int? _cursor;
  var _toneOpen = false;
  var _gifs = EmojiPicker.startWithGifs;
  List<double> _starts = const [];
  // «Часто используемые» берутся при открытии: выбор не должен сдвигать сетку под указателем
  late final _frequent = widget.account.frequentEmojis(16);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
    _focus.onKeyEvent = _key;
    _scroll.addListener(_spy);
    if (widget.autofocus) _focus.requestFocus();
    if (_data == null) {
      EmojiData.load().then((data) {
        if (mounted) setState(() => _data = data);
      });
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_refresh);
    _focus.onKeyEvent = null;
    if (widget.searchFocus == null) _focus.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  List<({String key, String name, List<String> items})> get _sections {
    final data = _data;
    if (data == null) return const [];
    return [(key: 'freq', name: 'Часто используемые', items: _frequent), ...data.groups];
  }

  int get _tone => widget.footer ? widget.account.skinTone : 0;

  List<String> get _found => _data?.search(_search.text).take(300).toList() ?? const [];

  void _pick(String emoji) {
    widget.account.trackEmoji(emoji);
    widget.onPick(toned(emoji, _tone));
  }

  // Стрелки двигают по найденному или по всей сетке, Enter вставляет, печать уходит в поиск
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _gifs) return KeyEventResult.ignored;
    final all = _search.text.trim().isEmpty ? [for (final s in _sections) ...s.items] : _found;
    final at = _cursor;
    int? next;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      next = at == null ? 0 : at + widget.columns;
    } else if (at == null) {
      return KeyEventResult.ignored;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      next = at - widget.columns;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      next = at - 1;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      next = at + 1;
    } else if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (at < all.length) _pick(all[at]);
      return KeyEventResult.handled;
    } else {
      return KeyEventResult.ignored;
    }
    setState(() => _cursor = next! < 0 || all.isEmpty ? null : next.clamp(0, all.length - 1));
    return KeyEventResult.handled;
  }

  void _spy() {
    if (_locked != null || _search.text.trim().isNotEmpty || !_scroll.hasClients) return;
    var current = 0;
    for (var i = 0; i < _starts.length; i++) {
      if (_starts[i] - _scroll.offset <= 30) current = i;
    }
    if (_scroll.position.maxScrollExtent - _scroll.offset < 4 && _starts.isNotEmpty) current = _starts.length - 1;
    if (current != _active) setState(() => _active = current);
  }

  void _toSection(int i) {
    if (_search.text.isNotEmpty) setState(_search.clear);
    setState(() {
      _locked = i;
      _active = i;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || i >= _starts.length) return;
      _scroll.animateTo((_starts[i] - _headerHeight).clamp(0, _scroll.position.maxScrollExtent), duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final line = t.line.withValues(alpha: t.dark ? .1 : .09);
    final sections = _sections;
    final tabs = [
      for (final (i, s) in sections.indexed)
        Hover(
          onTap: () => _toSection(i),
          builder: (context, hovered) => SlideTarget(
            id: i,
            child: Container(
              height: widget.rail ? 38 : 32,
              width: widget.rail ? 38 : null,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered && !(_search.text.isEmpty && _active == i) ? t.hover : null, borderRadius: BorderRadius.circular(10)),
              child: Ic(_tabIcons[s.key] ?? AppIcon.smile, size: 17, color: _search.text.isEmpty && _active == i ? t.accentInk : (hovered ? t.text : t.muted)),
            ),
          ),
        )
    ];

    final gifs = _gifs && widget.gif != null;
    final top = Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      child: Row(children: [
        if (!gifs) Expanded(
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _focus.hasFocus ? t.sideBg : t.surf2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _focus.hasFocus ? t.accent : Colors.transparent),
              boxShadow: _focus.hasFocus ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
            ),
            child: Row(children: [
              Ic(AppIcon.search, size: 16, color: t.muted),
              const SizedBox(width: 8),
              Expanded(
                child: EdgeCaret(child: TextField(
                  contextMenuBuilder: inputMenu,
                  controller: _search,
                  focusNode: _focus,
                  onChanged: (_) {
                    setState(() {
                      _cursor = null;
                      _locked = null;
                    });
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  },
                  style: uiText(13.5, 400, t.text, line: 18),
                  cursorColor: t.text,
                  cursorWidth: 1,
                  onTapOutside: (_) {},
                  decoration: InputDecoration.collapsed(hintText: 'Поиск смайла', hintStyle: uiText(13.5, 400, t.muted, line: 18)),
                )),
              ),
              if (_search.text.isNotEmpty)
                Hover(
                  onTap: () => setState(_search.clear),
                  builder: (context, hovered) => Ic(AppIcon.close, size: 14, color: t.muted),
                ),
            ]),
          ),
        ),
        if (widget.onDock != null) ...[
          if (!gifs) const SizedBox(width: 8),
          Hover(
            onTap: widget.onDock,
            builder: (context, hovered) => Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(11)),
              child: Ic(AppIcon.panel, size: 17, color: hovered ? t.text : t.muted),
            ),
          ),
        ],
        if (widget.gif != null) ...[
          if (!gifs || widget.onDock != null) const SizedBox(width: 8),
          Container(
            height: 34,
            padding: const EdgeInsets.fromLTRB(3, 3, 3, 1),
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [_mode(t, 'Смайлы', false), const SizedBox(width: 2), _mode(t, 'GIF', true)]),
          ),
        ],
      ]),
    );

    final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      top,
      if (!widget.rail)
        Container(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: line))),
          child: _slidingTabs(
            t,
            Row(children: [
              for (final (i, tab) in tabs.indexed) ...[
                if (i > 0) const SizedBox(width: 2),
                Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 36), child: SizedBox(width: 36, child: tab))),
              ],
            ]),
          ),
        ),
      Expanded(child: _grid(t, sections)),
    ]);
    final panel = gifs
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            top,
            Expanded(child: GifPanel(service: widget.gif!, focus: _focus, autofocus: widget.autofocus, onPick: (a) => widget.onGif?.call(a))),
          ])
        : null;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: panel ??
            (widget.rail
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                  decoration: BoxDecoration(border: Border(right: BorderSide(color: line))),
                  child: SingleChildScrollView(
                    child: _slidingTabs(
                      t,
                      Column(children: [
                        for (final (i, tab) in tabs.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 2), child: tab),
                      ]),
                    ),
                  ),
                ),
                Expanded(child: main),
              ])
            : main),
      ),
      if (widget.footer) _footer(t, line),
    ]);
  }

  Widget _grid(Tokens t, List<({String key, String name, List<String> items})> sections) => LayoutBuilder(builder: (context, constraints) {
        // Полоса прокрутки занимает 8 точек всегда, поля сетки — по 8
        final cell = (constraints.maxWidth - 8 - 16 - (widget.columns - 1)) / widget.columns;
        if (cell <= 0) return const SizedBox.shrink();
        final searching = _search.text.trim().isNotEmpty;
        final shown = searching ? [(key: 'found', name: 'Найдено: ${_found.length}', items: _found)] : sections;
        var at = 0.0;
        _starts = [
          for (final s in shown)
            () {
              final start = at;
              final rows = (s.items.length / widget.columns).ceil();
              at += _headerHeight + rows * cell + (rows > 0 ? rows - 1 : 0);
              return start;
            }()
        ];
        if (searching && _found.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 34, 10, 34),
            child: Column(children: [
              Text('🔍', style: uiText(26, 400, t.muted, line: 32), textScaler: TextScaler.noScaling),
              const SizedBox(height: 6),
              Text('Ничего не нашлось', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
            ]),
          );
        }
        var index = 0;
        final slivers = <Widget>[];
        for (final s in shown) {
          final first = index;
          index += s.items.length;
          slivers.add(SliverMainAxisGroup(slivers: [
            PinnedHeaderSliver(
              child: Container(
                height: _headerHeight,
                color: t.sideBg,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 5),
                child: Text(s.name.toUpperCase(), style: uiText(11, 700, t.muted, line: 14, spacing: .44), textScaler: TextScaler.noScaling),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: widget.columns, mainAxisSpacing: 1, crossAxisSpacing: 1),
                itemCount: s.items.length,
                itemBuilder: (context, i) {
                  final emoji = s.items[i];
                  return Hover(
                    onTap: () => _pick(emoji),
                    builder: (context, hovered) {
                      return MouseRegion(
                        onEnter: (_) => setState(() => _hovered = emoji),
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: hovered || _cursor == first + i ? t.hover : null,
                            borderRadius: BorderRadius.circular(11),
                            border: _cursor == first + i ? Border.all(color: t.accent, width: 2) : null,
                          ),
                          child: Text.rich(TextSpan(children: emojiSpans(toned(emoji, _tone), uiText(22, 400, t.text, line: 22))), textScaler: TextScaler.noScaling),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ]));
        }
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: RawScrollbar(
            controller: _scroll,
            thumbVisibility: true,
            thickness: 4,
            radius: const Radius.circular(4),
            crossAxisMargin: 2,
            thumbColor: t.line.withValues(alpha: t.dark ? .1 : .09),
            child: Listener(
              // Прокрутил сам — вкладка снова следует за прокруткой
              onPointerSignal: (_) => _locked = null,
              onPointerDown: (_) => _locked = null,
              child: MouseRegion(
                onExit: (_) => setState(() => _hovered = null),
                child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverPadding(padding: const EdgeInsets.only(right: 8, bottom: 8), sliver: SliverMainAxisGroup(slivers: slivers)),
                  ],
                ),
              ),
            ),
          ),
        );
      });

  /// Подсветка группы смайлов переезжает между значками; при поиске её нет.
  Widget _slidingTabs(Tokens t, Widget child) => SlideSelection(
        selected: _search.text.isEmpty ? _active : null,
        decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(10)),
        child: child,
      );

  Widget _mode(Tokens t, String name, bool gifs) {
    final on = (_gifs && widget.gif != null) == gifs;
    return Hover(
      onTap: () {
        setState(() {
          _gifs = gifs;
          _toneOpen = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.autofocus) _focus.requestFocus();
        });
      },
      builder: (context, hovered) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: on ? t.sideBg : null, borderRadius: BorderRadius.circular(9), boxShadow: on ? t.segmentShadow : null),
        child: Center(
          widthFactor: 1,
          child: Text(name, style: uiText(12, 700, on || hovered ? t.text : t.text2, line: 16), textScaler: TextScaler.noScaling),
        ),
      ),
    );
  }

  Widget _footer(Tokens t, Color line) {
    if (_gifs && widget.gif != null) {
      return Container(
        height: widget.rail ? 72 : 50,
        padding: widget.rail ? const EdgeInsets.fromLTRB(14, 10, 14, 14) : const EdgeInsets.only(left: 14, right: 10),
        decoration: widget.rail
            ? BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp)
            : BoxDecoration(border: Border(top: BorderSide(color: line))),
        child: const PoweredByKlipy(),
      );
    }
    final hovered = _hovered;
    final words = hovered == null ? const <String>[] : (_data?.keywords[hovered] ?? '').split(' ').take(4).toList();
    final hint = Text('Наведите на смайл — здесь его название', style: uiText(12.5, 400, t.muted, line: 17), textScaler: TextScaler.noScaling);
    final preview = hovered == null
        ? hint
        : Row(children: [
            SizedBox(
              width: 34,
              child: Text.rich(TextSpan(children: emojiSpans(toned(hovered, _tone), uiText(28, 400, t.text, line: 28))),
                  textAlign: TextAlign.center, textScaler: TextScaler.noScaling),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (words.isNotEmpty) Line(_capital(words.first), uiText(13, 700, t.text, line: 17)),
                Line(words.skip(1).join(' '), uiText(12.5, 400, t.text2, line: 17)),
              ]),
            ),
          ]);
    final size = widget.rail ? 48.0 : 34.0;
    final toneButton = Hover(
      onTap: () => setState(() => _toneOpen = !_toneOpen),
      builder: (context, hover) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: hover ? t.hover : (widget.rail ? t.surf2 : null), borderRadius: BorderRadius.circular(12)),
        child: Text.rich(TextSpan(children: emojiSpans(toned('👋', _tone), uiText(19, 400, t.text, line: 24))), textScaler: TextScaler.noScaling),
      ),
    );
    final tones = Row(children: [
      for (final (i, color) in _toneColors.indexed)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Hover(
            onTap: () {
              widget.account.skinTone = i;
              setState(() => _toneOpen = false);
            },
            builder: (context, hover) => Container(
              width: 28,
              height: 28,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: _tone == i ? t.accent : Colors.transparent, width: 2)),
              child: DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ),
          ),
        ),
      const Spacer(),
      Text('Оттенок кожи', style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
    ]);

    if (widget.rail) {
      return Container(
        height: 72,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        decoration: BoxDecoration(color: t.sideBg, boxShadow: t.barShadowUp),
        child: _toneOpen
            ? tones
            : Row(children: [
                Expanded(
                  child: Container(
                    height: 48,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                    child: preview,
                  ),
                ),
                const SizedBox(width: 8),
                toneButton,
              ]),
      );
    }
    return Container(
      height: 50,
      padding: EdgeInsets.only(left: _toneOpen ? 12 : 14, right: _toneOpen ? 12 : 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: line))),
      child: _toneOpen ? tones : Row(children: [Expanded(child: preview), const SizedBox(width: 10), toneButton]),
    );
  }

  static String _capital(String word) => word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}';
}
