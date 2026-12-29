// Панель GIF в окне смайлов (GifKlipy.mount). Поле поиска по требованию Klipy подписано «Search KLIPY».
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/gif.dart';
import '../core/media_cache.dart';
import 'cached_image.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

class GifPanel extends StatefulWidget {
  const GifPanel({super.key, required this.service, required this.onPick, required this.focus, this.autofocus = true});

  final GifService service;
  final void Function(Map<String, dynamic> attachment) onPick;
  final FocusNode focus;
  final bool autofocus;

  @override
  State<GifPanel> createState() => _GifPanelState();
}

class _GifPanelState extends State<GifPanel> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _chips = ScrollController();
  var _categories = const <({String name, String query})>[];
  final _items = <GifItem>[];
  var _query = '', _page = 1, _hasNext = false, _loading = false, _serial = 0;
  String? _error;
  Timer? _typing;

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_refresh);
    _scroll.addListener(() {
      if (_hasNext && !_loading && _scroll.position.extentAfter < 160) _load();
    });
    if (widget.autofocus) widget.focus.requestFocus();
    widget.service.categories().then((list) {
      if (mounted) setState(() => _categories = list);
    });
    _load(reset: true);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_refresh);
    _typing?.cancel();
    _search.dispose();
    _scroll.dispose();
    _chips.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final serial = ++_serial;
    if (reset) {
      _page = 1;
      _hasNext = false;
      _items.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.service.list(_query, _page);
      if (!mounted || serial != _serial) return;
      setState(() {
        _items.addAll(r.items.where((i) => i.preview != null));
        _hasNext = r.hasNext;
        _page++;
        _loading = false;
      });
    } on GifError catch (e) {
      if (!mounted || serial != _serial) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _pickQuery(String query) {
    _typing?.cancel();
    _search.clear();
    _query = query;
    _load(reset: true);
  }

  // Две колонки: каждая следующая картинка — в более низкую, порядок Klipy сохраняется по рядам
  (List<GifItem>, List<GifItem>) get _columns {
    final columns = (<GifItem>[], <GifItem>[]);
    var left = 0.0, right = 0.0;
    for (final item in _items) {
      final ratio = _ratio(item);
      if (left <= right) {
        columns.$1.add(item);
        left += 1 / ratio;
      } else {
        columns.$2.add(item);
        right += 1 / ratio;
      }
    }
    return columns;
  }

  double _ratio(GifItem item) {
    final p = item.preview!;
    return p.width > 0 && p.height > 0 ? p.width / p.height : 1;
  }

  Widget _chip(Tokens t, String name, String query) {
    final on = _search.text.trim().isEmpty && _query == query;
    return Hover(
      onTap: () => _pickQuery(query),
      builder: (context, hovered) => Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: on ? t.accentSoft : (hovered ? t.sel : t.surf2), borderRadius: BorderRadius.circular(10)),
        child: Center(
          widthFactor: 1,
          child: Text(name, style: uiText(12.5, 600, on ? t.accentInk : (hovered ? t.text : t.text2), line: 16), textScaler: TextScaler.noScaling),
        ),
      ),
    );
  }

  Widget _tile(Tokens t, GifItem item) => Hover(
        onTap: () {
          widget.service.share(item.slug, _query);
          widget.onPick(item.attachment);
        },
        builder: (context, hovered) => ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: _ratio(item),
            child: ColoredBox(
              color: t.surf2,
              child: Image(image: CachedImage(item.preview!.url, MediaKind.gif, MediaTier.passing, widget.service.source(item.preview!.url)), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
            ),
          ),
        ),
      );

  Widget _note(Tokens t, String text, {VoidCallback? retry}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        child: Column(children: [
          Text(text, textAlign: TextAlign.center, style: uiText(12.5, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
          if (retry != null) ...[
            const SizedBox(height: 8),
            Hover(
              onTap: retry,
              builder: (context, hovered) => Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: hovered ? t.sel : t.surf2, borderRadius: BorderRadius.circular(10)),
                child: Center(widthFactor: 1, child: Text('Повторить', style: uiText(12.5, 600, t.text, line: 16), textScaler: TextScaler.noScaling)),
              ),
            ),
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final focused = widget.focus.hasFocus;
    final columns = _columns;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: t.surf2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: focused ? t.accent : Colors.transparent),
          boxShadow: focused ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
        ),
        child: Row(children: [
          Ic(AppIcon.search, size: 13, color: t.muted),
          const SizedBox(width: 7),
          Expanded(
            child: EdgeCaret(child: TextField(
              contextMenuBuilder: inputMenu,
              controller: _search,
              focusNode: widget.focus,
              onChanged: (text) {
                setState(() {});
                _typing?.cancel();
                _typing = Timer(const Duration(milliseconds: 400), () {
                  _query = text.trim();
                  _load(reset: true);
                });
              },
              style: uiText(12.5, 400, t.text, line: 17),
              cursorColor: t.text,
              cursorWidth: 1,
              onTapOutside: (_) {},
              decoration: InputDecoration.collapsed(hintText: 'Search KLIPY', hintStyle: uiText(12.5, 400, t.muted, line: 17)),
            )),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
        child: SizedBox(
          height: 28,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: ListView(controller: _chips, scrollDirection: Axis.horizontal, children: [
              _chip(t, 'Популярное', ''),
              for (final c in _categories) Padding(padding: const EdgeInsets.only(left: 6), child: _chip(t, c.name, c.query)),
            ]),
          ),
        ),
      ),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            controller: _scroll,
            // Справа — место под полосу прокрутки нынешнего клиента
            padding: const EdgeInsets.fromLTRB(2, 0, 7, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, column) in [columns.$1, columns.$2].indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: Column(children: [
                      for (final (j, item) in column.indexed) Padding(padding: EdgeInsets.only(top: j == 0 ? 0 : 6), child: _tile(t, item)),
                    ]),
                  ),
                ],
              ]),
              if (_loading)
                _note(t, 'Загрузка…')
              else if (_error != null)
                _note(t, '$_error.', retry: () => _load(reset: _items.isEmpty))
              else if (_items.isEmpty)
                _note(t, 'Ничего не найдено по запросу «$_query».\nПопробуйте другое слово.'),
            ]),
          ),
        ),
      ),
    ]);
  }
}

/// «Powered by KLIPY» в нижней полосе окна.
class PoweredByKlipy extends StatelessWidget {
  const PoweredByKlipy({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Row(children: [
      Text('Powered by', style: uiText(12.5, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
      Container(
        width: 12,
        height: 12,
        margin: const EdgeInsets.only(right: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          gradient: const SweepGradient(
            colors: [Color(0xFF7A5CFF), Color(0xFFFF5CA8), Color(0xFFFFB347), Color(0xFF7A5CFF)],
            // conic-gradient(from 210deg): у CSS ноль вверху, здесь — справа
            transform: GradientRotation(2.0943951),
          ),
        ),
      ),
      Text('KLIPY', style: uiText(10, 800, const Color(0xFF8B72FF), line: 13, spacing: .9), textScaler: TextScaler.noScaling),
    ]);
  }
}
