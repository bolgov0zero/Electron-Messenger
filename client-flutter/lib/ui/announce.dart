// Объявления: окно отправки (announce.js), всплывающее объявление и полосы сверху.
import '../platform/mobile.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/flag.dart';
import '../core/format.dart';
import '../platform/spell.dart';
import 'contacts.dart';
import 'design/motion.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'people_dialogs.dart';

const _bell = AppIcon('<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>');
const _kinds = {
  'chat': ('В чаты', 'Строка от системы в группах и комнатах, остаётся в переписке'),
  'popup': ('Всплывающее', 'Карточка у тех, кто в сети в момент отправки'),
  'banner': ('Полоса', 'Тонкая полоса сверху на заданное время, догоняет тех, кого не было в сети'),
};
const _durations = [(15, '15 мин'), (60, '1 ч'), (180, '3 ч'), (1440, 'Сутки')];
const _months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
const _monthNames = ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'];
const _warn = Color(0xFFD98A0B);

String _two(int n) => n.toString().padLeft(2, '0');
String _plural(int n, String one, String few, String many) => n % 10 == 1 && n % 100 != 11 ? one : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 10 || n % 100 >= 20)) ? few : many;

/// Окно «Новое объявление». [preset] — для снимков: pick, popup, picker.
Future<void> announceDialog(BuildContext context, AccountSession account, {String? preset}) =>
    showWindow<void>(context, (_) => _Announce(account: account, host: context, preset: preset));

class _Announce extends StatefulWidget {
  const _Announce({required this.account, required this.host, this.preset});

  final AccountSession account;
  final BuildContext host;
  final String? preset;

  @override
  State<_Announce> createState() => _AnnounceState();
}

class _Item {
  const _Item(this.id, this.name, this.sub, {this.user, this.chat = '', this.topics = false});

  final int id;
  final String name, sub, chat;
  final Map<String, dynamic>? user;

  /// Комната с темами: аватарка квадратнее.
  final bool topics;
}

class _AnnounceState extends State<_Announce> {
  final _text = SpellController(), _query = TextEditingController(), _hh = TextEditingController(), _mm = TextEditingController();
  var _kind = 'chat', _duration = 60, _when = 'now', _custom = 0, _error = '', _busy = false;
  var _pick = false, _bySpace = false, _scoped = false, _onlyPicked = false, _picker = false, _tab = 0, _limit = 60;
  DateTime? _day;
  DateTime _month = DateTime.now();
  var _chats = <Map<String, dynamic>>[], _users = <Map<String, dynamic>>[], _spaces = <Map<String, dynamic>>[];
  final _who = <int>{}, _spacesPicked = <int>{};
  var _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    _query.dispose();
    _hh.dispose();
    _mm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await widget.account.request('GET', '/announcements/targets');
    if (!mounted) return;
    setState(() {
      _loaded = true;
      if (!r.ok) {
        _error = r.error ?? 'Нет связи с сервером';
        return;
      }
      List<Map<String, dynamic>> list(String key) => (r.map[key] as List? ?? const []).cast<Map<String, dynamic>>();
      _chats = list('chats');
      _users = list('users');
      _spaces = list('spaces');
      _scoped = flag(r.map['scoped']);
      // Пользователь с правом объявлений пишет только в своё пространство: оно выбрано и не меняется
      if (_scoped) {
        _bySpace = true;
        _spacesPicked.addAll([for (final s in _spaces) (s['id'] as num).toInt()]);
      }
      switch (widget.preset) {
        case 'pick':
          _kind = 'banner';
          _pick = true;
          _bySpace = false;
          _text.text = 'Сегодня в 18:00 перезагрузка сервера';
          if (_users.isNotEmpty) _who.add((_users.first['id'] as num).toInt());
        case 'popup':
          _kind = 'popup';
          _pick = true;
          _bySpace = false;
          _when = 'custom';
          _openPicker();
      }
    });
  }

  List<_Item> get _items {
    final chat = _kind == 'chat';
    final list = chat
        ? [
            for (final c in _chats)
              _Item(
                  (c['id'] as num).toInt(),
                  c['type'] == 'direct' ? ((c['member_names'] as List?)?.join(' → ') ?? 'Личный чат') : (c['name'] as String? ?? 'Группа'),
                  c['type'] == 'room' ? 'комната' : (c['type'] == 'direct' ? 'личный чат' : 'группа'),
                  chat: c['type'] as String? ?? '',
                  // Сервер постарше признака не присылает: берём из своих чатов
                  topics: c['type'] == 'room' &&
                      (c.containsKey('has_topics') ? flag(c['has_topics']) : widget.account.chats.any((x) => x.id == c['id'] && x.hasTopics)))
          ]
        : [for (final u in _users) _Item((u['id'] as num).toInt(), (u['display_name'] ?? u['username'] ?? '') as String, '@${u['username']}', user: u)];
    return list..sort((a, b) => naturalCompare(a.name, b.name));
  }

  bool _match(_Item p) {
    final q = _query.text.trim().toLowerCase();
    return q.isEmpty || p.name.toLowerCase().contains(q) || p.sub.toLowerCase().contains(q) || '${p.user?['tag'] ?? ''}'.toLowerCase().contains(q);
  }

  // «Всем» для чатов — только группы и комнаты, личные переписки без выбора не затрагиваются
  int get _allCount => _kind == 'chat' ? _items.where((p) => p.chat != 'direct').length : _items.length;
  int get _count => _pick
      ? _who.length
      : _bySpace
          ? (_kind == 'chat' ? 0 : _spaces.where((s) => _spacesPicked.contains((s['id'] as num).toInt())).fold(0, (n, s) => n + (s['users'] as num).toInt()))
          : _allCount;

  List<String> get _missing => [
        if (_text.text.trim().isEmpty) 'текст',
        if (_pick && _who.isEmpty) _kind == 'chat' ? 'чаты' : 'получателей',
        if (_bySpace && _spacesPicked.isEmpty) 'пространства',
      ];

  int get _timestamp {
    final n = DateTime.now();
    int at(int day, int hour) => DateTime(n.year, n.month, n.day + day, hour).millisecondsSinceEpoch ~/ 1000;
    return switch (_when) {
      'hour' => n.millisecondsSinceEpoch ~/ 1000 + 3600,
      'today' => at(0, 18),
      'tom' => at(1, 9),
      'custom' => _custom,
      _ => 0,
    };
  }

  String get _goText {
    if (_busy) return 'Отправляю…';
    final verb = _when == 'now' ? 'Отправить' : 'Запланировать';
    final n = _count;
    if (n == 0) return verb;
    final noun = _bySpace && _kind == 'chat' ? '' : (_kind == 'chat' ? _plural(n, 'чат', 'чата', 'чатов') : _plural(n, 'человек', 'человека', 'человек'));
    return '$verb · $n $noun';
  }

  Future<void> _send() async {
    if (_busy || _missing.isNotEmpty) return;
    final ts = _timestamp;
    if (_when != 'now' && ts <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      setState(() => _error = 'Выбранное время уже прошло');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    final r = await widget.account.request('POST', '/announcements', {
      'kind': _kind,
      'text': _text.text.trim(),
      'target': _bySpace ? 'spaces' : (_pick ? 'select' : 'all'),
      'targets': _bySpace ? [..._spacesPicked] : [..._who],
      'start_at': ts,
      'duration_min': _kind == 'banner' ? _duration : 0,
    });
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _busy = false;
        _error = r.error ?? 'Не удалось отправить';
      });
      return;
    }
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    Navigator.of(context).pop();
    if (widget.host.mounted) showActionToast(widget.host, flag(r.map['scheduled']) ? 'Запланировано на ${d.day} ${_months[d.month - 1]}, ${_two(d.hour)}:${_two(d.minute)}' : 'Объявление отправлено');
  }

  final _pickerKey = GlobalKey();

  void _openPicker() {
    _picker = true;
    // Календарь открывается ниже края: колонка прокручивается к нему
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _pickerKey.currentContext;
      if (box != null) unawaited(Scrollable.ensureVisible(box, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
    });
    final base = _custom > 0 ? DateTime.fromMillisecondsSinceEpoch(_custom * 1000) : DateTime.now().add(const Duration(hours: 1));
    _month = DateTime(base.year, base.month);
    _day = _custom > 0 ? DateTime(base.year, base.month, base.day) : null;
    _hh.text = _two(base.hour);
    _mm.text = _two(base.minute);
  }

  void _applyPicker() {
    final day = _day;
    if (day == null) return setState(() => _error = 'Выберите день');
    final at = DateTime(day.year, day.month, day.day, (int.tryParse(_hh.text) ?? 0).clamp(0, 23), (int.tryParse(_mm.text) ?? 0).clamp(0, 59));
    if (!at.isAfter(DateTime.now())) return setState(() => _error = 'Время должно быть в будущем');
    setState(() {
      _custom = at.millisecondsSinceEpoch ~/ 1000;
      _when = 'custom';
      _picker = false;
      _error = '';
    });
  }

  // ── мелкие элементы ──

  Widget _button(Tokens t, String label, VoidCallback? onTap, {bool solid = false, bool small = false}) => Hover(
        onTap: onTap,
        builder: (context, hovered) => Opacity(
          opacity: onTap == null ? .45 : 1,
          child: Container(
            height: small ? 30 : 36,
            padding: EdgeInsets.symmetric(horizontal: small ? 14 : 18),
            decoration: BoxDecoration(
              color: solid ? (hovered && onTap != null ? Color.lerp(t.accentFill, Colors.white, .1) : t.accentFill) : Color.lerp(t.sideBg, t.text, hovered && onTap != null ? .14 : .08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(widthFactor: 1, child: Text(label, style: uiText(small ? 12.5 : 13, 600, solid ? Colors.white : t.text, line: 16), textScaler: TextScaler.noScaling)),
          ),
        ),
      );

  Widget _segment<V>(Tokens t, List<(V, String)> options, V value, ValueChanged<V> onTap, {bool stretch = false, required Color track, required Color thumb}) => Container(
        height: 34,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(14)),
        child: SlideSelection(
          selected: value,
          decoration: BoxDecoration(color: thumb, borderRadius: BorderRadius.circular(11)),
          child: Row(mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min, children: [
          for (final (i, (v, label)) in options.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            _wrapIf(
              stretch,
              Hover(
                onTap: () => onTap(v),
                builder: (context, hovered) => SlideTarget(
                  id: v as Object,
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    child: Center(widthFactor: stretch ? null : 1, child: Text(label, style: uiText(12.5, 600, v == value || hovered ? t.text : t.text2, line: 16), textScaler: TextScaler.noScaling)),
                  ),
                ),
              ),
            ),
          ],
        ]),
        ),
      );

  static Widget _wrapIf(bool expand, Widget child) => expand ? Expanded(child: child) : child;

  Widget _chip(Tokens t, String label, bool on, VoidCallback onTap) => Hover(
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: on ? t.accentSoft : (hovered ? t.sel : t.surf2), borderRadius: BorderRadius.circular(10)),
          child: Center(widthFactor: 1, child: Text(label, style: uiText(12.5, 600, on ? t.accentInk : t.text2, line: 16), textScaler: TextScaler.noScaling)),
        ),
      );

  Widget _label(Tokens t, String text) => Padding(
        padding: const EdgeInsets.only(left: 6, bottom: 8),
        child: Text(text.toUpperCase(), style: uiText(11, 700, t.muted, line: 14, spacing: .55), textScaler: TextScaler.noScaling),
      );

  Widget _close(Tokens t) => Hover(
        onTap: () => Navigator.of(context).maybePop(),
        builder: (context, hovered) => Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: hovered ? t.sel : t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Center(child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2)),
        ),
      );

  Widget _input(Tokens t, TextEditingController controller, String hint, {Widget? leading, required Color fill, int lines = 1, bool autofocus = false, double size = 13, double line = 17, int? maxLength}) =>
      _FocusFrame(
        fill: fill,
        builder: (node) => Row(crossAxisAlignment: lines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          if (leading != null) ...[leading, const SizedBox(width: 8)],
          Expanded(
            child: EdgeCaret(child: TextField(
              contextMenuBuilder: inputMenu,
              controller: controller,
              focusNode: node,
              autofocus: autofocus,
              minLines: lines,
              maxLines: lines,
              maxLength: maxLength,
              onChanged: (_) => setState(() {
                _error = '';
                _limit = 60;
              }),
              cursorColor: t.text,
              cursorWidth: 1,
              style: uiText(size, 400, t.text, line: line),
              decoration: InputDecoration(isDense: true, border: InputBorder.none, counterText: '', contentPadding: EdgeInsets.zero, hintText: hint, hintStyle: uiText(size, 400, t.muted, line: line)),
            )),
          ),
        ]),
      );

  // ── предпросмотр ──

  Widget _preview(Tokens t) {
    final text = _text.text.trim();
    final shown = text.isEmpty ? 'Текст появится здесь' : text;
    TextStyle style(double size, {Color? color}) => uiText(size, 400, color ?? (text.isEmpty ? t.muted : t.text), line: 16).copyWith(fontStyle: text.isEmpty ? FontStyle.italic : null);
    final bar = Color.lerp(t.surf2, t.text, .05)!;
    Widget stripe(double? top, double widthFactor, {double height = 8, double left = 16}) =>
        Positioned(top: top, left: left, width: 430 * widthFactor, child: Container(height: height, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(99))));
    final body = switch (_kind) {
      'banner' => Stack(children: [
          stripe(48, .46),
          stripe(64, .62),
          stripe(80, .38),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: t.danger.withValues(alpha: .1),
              child: Row(children: [
                Ic(_bell, size: 14, color: t.danger),
                const SizedBox(width: 8),
                Expanded(child: Line(shown, style(12))),
                Text('×', style: uiText(12, 700, t.text, line: 16), textScaler: TextScaler.noScaling),
              ]),
            ),
          ),
        ]),
      'popup' => Stack(children: [
          stripe(14, .4),
          stripe(30, .58),
          Positioned.fill(child: ColoredBox(color: const Color(0xFF080A12).withValues(alpha: .3))),
          Center(
            child: FractionallySizedBox(
              widthFactor: .7,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.danger.withValues(alpha: .22))),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(width: 20, height: 20, decoration: BoxDecoration(color: t.danger.withValues(alpha: .1), shape: BoxShape.circle), child: Center(child: Ic(_bell, size: 12, color: t.danger))),
                    const SizedBox(width: 6),
                    Text('Системное объявление', style: uiText(11.5, 700, t.danger, line: 15), textScaler: TextScaler.noScaling),
                  ]),
                  const SizedBox(height: 6),
                  Text(shown, maxLines: 2, overflow: TextOverflow.ellipsis, style: style(12), textScaler: TextScaler.noScaling),
                  const SizedBox(height: 8),
                  Container(
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(99)),
                    child: Center(widthFactor: 1, child: Text('OK', style: uiText(11, 700, Colors.white, line: 14), textScaler: TextScaler.noScaling)),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      _ => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: .44, child: Container(height: 20, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(99))))),
            const SizedBox(height: 8),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text, .04), borderRadius: BorderRadius.circular(10)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Ic(_bell, size: 13, color: t.danger),
                  const SizedBox(width: 7),
                  Flexible(child: Line(shown, style(12))),
                  const SizedBox(width: 7),
                  Text('${_two(DateTime.now().hour)}:${_two(DateTime.now().minute)}', style: uiText(10.5, 400, t.muted, line: 14), textScaler: TextScaler.noScaling),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: FractionallySizedBox(widthFactor: .3, child: Container(height: 20, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(99))))),
          ]),
        ),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Container(height: 116, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(16)), child: body),
      const SizedBox(height: 8),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(_kinds[_kind]!.$2, style: uiText(12, 400, t.text2, line: 16.8), textScaler: TextScaler.noScaling)),
    ]);
  }

  // ── календарь ──

  Widget _calendar(Tokens t) {
    final today = DateTime.now();
    final first = DateTime(_month.year, _month.month);
    final shift = first.weekday - 1, days = DateTime(_month.year, _month.month + 1, 0).day;
    Widget arrow(String glyph, int delta) => Hover(
          onTap: () => setState(() => _month = DateTime(_month.year, _month.month + delta)),
          builder: (context, hovered) => Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: Color.lerp(t.surf2, t.text, hovered ? .09 : .04), borderRadius: BorderRadius.circular(10)),
            child: Center(child: Text(glyph, style: uiText(16, 400, t.text, line: 20), textScaler: TextScaler.noScaling)),
          ),
        );
    Widget cell(int d) {
      final date = DateTime(_month.year, _month.month, d);
      final past = date.isBefore(DateTime(today.year, today.month, today.day));
      final selected = _day == date, isToday = date == DateTime(today.year, today.month, today.day);
      return Hover(
        onTap: past ? null : () => setState(() => _day = date),
        builder: (context, hovered) => Container(
          decoration: BoxDecoration(
            color: selected ? t.accentFill : (hovered && !past ? t.sel : null),
            borderRadius: BorderRadius.circular(10),
            border: isToday && !selected ? Border.all(color: t.accent) : null,
          ),
          child: Center(child: Opacity(opacity: past ? .4 : 1, child: Text('$d', style: uiText(12.5, 400, selected ? Colors.white : (past ? t.muted : t.text), line: 16), textScaler: TextScaler.noScaling))),
        ),
      );
    }

    final cells = <Widget>[for (var i = 0; i < shift; i++) const SizedBox(), for (var d = 1; d <= days; d++) cell(d)];
    Widget time(TextEditingController c) => SizedBox(
          width: 44,
          height: 34,
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Center(
              child: EdgeCaret(child: TextField(
                contextMenuBuilder: inputMenu,
                controller: c,
                textAlign: TextAlign.center,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                cursorColor: t.text,
                cursorWidth: 1,
                style: uiText(14, 700, t.text, line: 18),
                decoration: const InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero),
              )),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text, .05), borderRadius: BorderRadius.circular(16)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          arrow('‹', -1),
          Expanded(child: Text('${_monthNames[_month.month - 1]} ${_month.year} Г.', textAlign: TextAlign.center, style: uiText(13, 900, t.text, line: 17), textScaler: TextScaler.noScaling)),
          arrow('›', 1),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          for (final d in ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ', 'ВС']) Expanded(child: Text(d, textAlign: TextAlign.center, style: uiText(10.5, 400, t.muted, line: 14), textScaler: TextScaler.noScaling)),
        ]),
        const SizedBox(height: 4),
        GridView.count(crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 2, crossAxisSpacing: 2, padding: EdgeInsets.zero, children: cells),
        const SizedBox(height: 8),
        Row(children: [
          time(_hh),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(':', style: uiText(14, 700, t.text, line: 18))),
          time(_mm),
          const Spacer(),
          _button(t, 'Сейчас', () => setState(() {
                _when = 'now';
                _picker = false;
              })),
          const SizedBox(width: 8),
          _button(t, 'Готово', _applyPicker, solid: true),
        ]),
      ]),
    );
  }

  // ── половины окна ──

  Widget _left(Tokens t) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _preview(t),
          const SizedBox(height: 14),
          _segment(t, [for (final e in _kinds.entries) (e.key, e.value.$1)], _kind, (k) => setState(() {
                if (_kind == k) return;
                _kind = k;
                _who.clear();
                _query.clear();
                _onlyPicked = false;
                _limit = 60;
                _error = '';
              }), stretch: true, track: t.surf2, thumb: t.sideBg),
          const SizedBox(height: 14),
          SizedBox(height: 96, child: _input(t, _text, 'Что сказать людям', fill: t.surf2, lines: 3, autofocus: true, size: 14, line: 21, maxLength: 2000)),
          const SizedBox(height: 14),
          _label(t, 'Когда'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (k, label) in [('now', 'Сейчас'), ('hour', 'Через час'), if (DateTime.now().hour < 18) ('today', 'Сегодня 18:00'), ('tom', 'Завтра 09:00')])
              _chip(t, label, _when == k, () => setState(() {
                    _when = k;
                    _picker = false;
                    _error = '';
                  })),
            _chip(t, _when == 'custom' && _custom > 0 ? _customLabel : 'Другое…', _when == 'custom', () => setState(() {
                  if (_picker) {
                    _picker = false;
                  } else {
                    _openPicker();
                  }
                })),
          ]),
          if (_picker) Padding(key: _pickerKey, padding: const EdgeInsets.only(top: 8), child: _calendar(t)),
          if (_kind == 'banner') ...[
            const SizedBox(height: 14),
            _label(t, 'Показывать'),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final (d, label) in _durations) _chip(t, label, _duration == d, () => setState(() => _duration = d))]),
          ],
        ]),
      );

  String get _customLabel {
    final d = DateTime.fromMillisecondsSinceEpoch(_custom * 1000);
    return '${d.day} ${_months[d.month - 1]}, ${_two(d.hour)}:${_two(d.minute)}';
  }

  Widget _row(Tokens t, {required Widget leading, required String name, String? sub, required bool on, VoidCallback? onTap, Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Hover(
          onTap: onTap,
          builder: (context, hovered) => Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: on ? t.accentSoft : (hovered && onTap != null ? t.sel : null), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              leading,
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Line(name, uiText(14, 600, on ? t.accent : t.text, line: 18)),
                  if (sub != null) Line(sub, uiText(12, 400, on ? t.accent : t.muted, line: 16)),
                ]),
              ),
              ?trailing,
            ]),
          ),
        ),
      );

  Widget _avatar(_Item p) {
    final account = widget.account;
    if (p.user case final u?) return PersonAvatar(account: account, person: u, size: 36, fontSize: 13, dot: false);
    return Avatar(
      size: 36,
      fontSize: 13,
      letters: initials(p.name),
      color: p.chat == 'room' ? 'orange' : (p.chat == 'group' ? 'green' : 'blue'),
      url: p.chat == 'direct' ? null : account.avatarUrl('chats', p.id),
      radius: p.topics ? 12 : null,
      icon: p.chat == 'room' ? const Ic(AppIcon.house, size: 15, color: Colors.white) : null,
    );
  }

  Widget _recipients(Tokens t) {
    final chat = _kind == 'chat', all = !_pick && !_bySpace;
    final items = _items;
    final found = [for (final p in items) if (_match(p)) p];
    final shownAll = [for (final p in found) if (!_onlyPicked || _who.contains(p.id)) p];
    final shown = shownAll.take(_limit).toList();
    final modes = <(String, String)>[
      if (!_scoped) ('all', chat ? 'Все чаты' : 'Всем'),
      if (_scoped) ('spaces', 'Моё пространство') else if (_spaces.length > 1) ('spaces', 'Пространства'),
      ('pick', chat ? 'Выбранные' : 'Выбранным'),
    ];
    Widget note(String title, String text) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (title.isNotEmpty) ...[
                Text(title, textAlign: TextAlign.center, style: uiText(15, 700, t.text, line: 20), textScaler: TextScaler.noScaling),
                const SizedBox(height: 6),
              ],
              Text(text, textAlign: TextAlign.center, style: uiText(13, 400, t.text2, line: 18.85), textScaler: TextScaler.noScaling),
            ]),
          ),
        );
    Widget list;
    if (all) {
      list = note(chat ? 'Во все группы и комнаты' : 'Получат все $_allCount',
          chat ? 'Строка появится в каждой группе и комнате. Личные переписки — только если выбрать их.' : 'Чтобы отправить не всем, выберите получателей.');
    } else if (_bySpace) {
      list = Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
          child: Column(children: [
            for (final s in _spaces)
              _row(t,
                  leading: const SizedBox(),
                  name: '${s['name']}',
                  sub: '${s['users']} ${_plural((s['users'] as num).toInt(), 'человек', 'человека', 'человек')}',
                  on: _spacesPicked.contains((s['id'] as num).toInt()),
                  onTap: _scoped
                      ? null
                      : () => setState(() {
                            final id = (s['id'] as num).toInt();
                            if (!_spacesPicked.remove(id)) _spacesPicked.add(id);
                          })),
          ]),
        ),
        Expanded(
          child: note('',
              _scoped
                  ? 'Объявление уйдёт только в ваше пространство${chat ? ': в группы и комнаты, где все из него' : ''}.'
                  : (chat ? 'Строка появится в группах и комнатах, где есть люди из отмеченных пространств.' : 'Объявление получат люди из отмеченных пространств.')),
        ),
      ]);
    } else if (shown.isEmpty) {
      list = Padding(
        padding: const EdgeInsets.all(20),
        child: Text(items.isNotEmpty ? 'Ничего не найдено. Измените запрос' : (_loaded ? '' : 'Загружаю…'), textAlign: TextAlign.center, style: uiText(12.5, 400, t.muted, line: 17)),
      );
    } else {
      final rows = <Widget>[];
      var letter = '';
      for (final p in shown) {
        final l = p.name.isEmpty ? '?' : p.name[0].toUpperCase();
        if (l != letter) {
          letter = l;
          rows.add(Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 4), child: Text(l, style: uiText(11, 700, t.accentInk, line: 14), textScaler: TextScaler.noScaling)));
        }
        rows.add(_row(t,
            leading: Padding(padding: const EdgeInsets.only(right: 12), child: _avatar(p)),
            name: p.name,
            sub: p.user != null ? p.sub : null,
            on: _who.contains(p.id),
            onTap: () => setState(() {
                  if (!_who.remove(p.id)) _who.add(p.id);
                  _error = '';
                }),
            trailing: p.user != null
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: t.text.withValues(alpha: .05), borderRadius: BorderRadius.circular(12)),
                    child: Text(p.sub, style: uiText(11, 600, t.text2, line: 14), textScaler: TextScaler.noScaling),
                  )));
      }
      if (shownAll.length > shown.length) {
        rows.add(Center(child: _button(t, 'Показать ещё ${(shownAll.length - shown.length).clamp(0, 60)}', () => setState(() => _limit += 60), small: true)));
      }
      list = ListView(padding: const EdgeInsets.fromLTRB(10, 4, 10, 6), children: rows);
    }
    final allPicked = found.isNotEmpty && found.every((p) => _who.contains(p.id));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Line(all ? (chat ? 'Во все чаты' : 'Получат все') : (_bySpace ? 'Пространства' : 'Получатели'), uiText(14, 700, t.text, line: 18))),
            _segment(t, modes, _pick ? 'pick' : (_bySpace ? 'spaces' : 'all'), (m) => setState(() {
                  _pick = m == 'pick';
                  _bySpace = m == 'spaces';
                  _error = '';
                }), track: t.sideBg, thumb: t.surf2),
          ]),
          const SizedBox(height: 10),
          Opacity(
            opacity: _pick ? 1 : .6,
            child: IgnorePointer(
              ignoring: !_pick,
              child: SizedBox(height: 40, child: _input(t, _query, chat ? 'Название чата' : 'Имя, логин или тег', leading: Ic(AppIcon.search, size: 14, color: t.text), fill: t.sideBg)),
            ),
          ),
          if (_pick) ...[
            const SizedBox(height: 10),
            Row(children: [
              _button(t, _query.text.trim().isEmpty ? 'Выбрать всех (${found.length})' : 'Выбрать найденных (${found.length})',
                  found.isNotEmpty && !allPicked ? () => setState(() => _who.addAll([for (final p in found) p.id])) : null, small: true),
              const SizedBox(width: 6),
              _button(t, 'Снять', found.any((p) => _who.contains(p.id)) ? () => setState(() => _query.text.trim().isEmpty ? _who.clear() : _who.removeAll([for (final p in found) p.id])) : null, small: true),
              const Spacer(),
              Hover(
                onTap: () => setState(() => _onlyPicked = !_onlyPicked),
                builder: (context, hovered) => Row(children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: _onlyPicked ? t.accentFill : t.sideBg, borderRadius: BorderRadius.circular(8), border: _onlyPicked ? null : Border.all(color: t.muted)),
                    child: _onlyPicked ? const Center(child: Ic(AppIcon.check, size: 13, color: Colors.white)) : null,
                  ),
                  const SizedBox(width: 6),
                  Text('Только выбранные', style: uiText(12.5, 600, t.text, line: 16), textScaler: TextScaler.noScaling),
                ]),
              ),
            ]),
          ],
          const SizedBox(height: 10),
        ]),
      ),
      Expanded(child: list),
    ]);
  }

  Widget _recipientsFoot(Tokens t) => SizedBox(
        height: 62,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            Expanded(
              child: Text.rich(
                TextSpan(style: uiText(12, 400, t.text2, line: 16), children: [
                  const TextSpan(text: 'Выбрано '),
                  TextSpan(text: '${_bySpace ? _spacesPicked.length : (_pick ? _who.length : _allCount)}', style: uiText(12, 700, t.text, line: 16)),
                  TextSpan(text: ' из ${_bySpace ? _spaces.length : (_pick || _kind != 'chat' ? _items.length : _allCount)}'),
                ]),
                textScaler: TextScaler.noScaling,
              ),
            ),
            if (_pick && _who.isNotEmpty) _button(t, 'Очистить', () => setState(_who.clear), small: true),
          ]),
        ),
      );

  Widget _foot(Tokens t, {required bool cancel}) {
    final missing = _missing;
    return SizedBox(
      height: 62,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(children: [
          Expanded(
            child: _error.isNotEmpty
                ? Line(_error, uiText(12, 400, t.danger, line: 16))
                : Text.rich(
                    TextSpan(style: uiText(12, 400, t.text2, line: 16), children: [
                      if (missing.isEmpty)
                        TextSpan(text: 'Всё готово', style: uiText(12, 600, t.accentInk, line: 16))
                      else ...[
                        const TextSpan(text: 'Осталось: '),
                        TextSpan(text: missing.join(', '), style: uiText(12, 600, _warn, line: 16)),
                      ],
                    ]),
                    textScaler: TextScaler.noScaling,
                  ),
          ),
          if (cancel) ...[_button(t, 'Отмена', () => Navigator.of(context).maybePop()), const SizedBox(width: 8)],
          _button(t, _goText, _busy || missing.isNotEmpty ? null : () => unawaited(_send()), solid: true),
        ]),
      ),
    );
  }

  Widget _title(Tokens t, {bool sub = true}) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Новое объявление', style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
        if (sub) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Текст, тип и время', style: uiText(12, 500, t.text2, line: 16), textScaler: TextScaler.noScaling)),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 720 || size.height < 600;
    final side = Color.lerp(t.sideBg, t.text, .04)!;
    final who = _kind == 'chat' ? 'Куда отправить' : 'Кому отправить';
    final Widget body;
    if (narrow) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 18, 18, 8), child: Row(children: [Expanded(child: _title(t, sub: false)), _close(t)])),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: _segment(t, [(0, 'Сообщение'), (1, 'Получатели · ${_pick ? _who.length : (_bySpace ? _spacesPicked.length : 'все')}')], _tab, (v) => setState(() => _tab = v),
              stretch: true, track: t.surf2, thumb: t.sideBg),
        ),
        Expanded(child: _tab == 0 ? _left(t) : _recipients(t)),
        _foot(t, cancel: false),
      ]);
    } else {
      body = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          flex: 105,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(border: Border(right: BorderSide(color: t.line.withValues(alpha: .09)))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(height: 63, child: Padding(padding: const EdgeInsets.fromLTRB(24, 18, 18, 8), child: Align(alignment: Alignment.topLeft, child: _title(t)))),
              Expanded(child: _left(t)),
              _foot(t, cancel: true),
            ]),
          ),
        ),
        Expanded(
          flex: 100,
          child: ColoredBox(
            color: side,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 62,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 18, 8),
                  child: Row(children: [Expanded(child: Text(who, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling)), _close(t)]),
                ),
              ),
              Expanded(child: _recipients(t)),
              _recipientsFoot(t),
            ]),
          ),
        ),
      ]);
    }
    return Center(
      child: Container(
        width: narrow ? (size.width * .96).clamp(0, 560) : (size.width * .94).clamp(0, 920),
        height: (size.height * (narrow ? .94 : .9)).clamp(0, 640),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
        child: Material(type: MaterialType.transparency, child: body),
      ),
    );
  }
}

/// Поле с рамкой акцента при наборе.
class _FocusFrame extends StatefulWidget {
  const _FocusFrame({required this.builder, required this.fill});

  final Widget Function(FocusNode node) builder;
  final Color fill;

  @override
  State<_FocusFrame> createState() => _FocusFrameState();
}

class _FocusFrameState extends State<_FocusFrame> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final focused = _focus.hasFocus;
    return GestureDetector(
      onTap: _focus.requestFocus,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: widget.fill,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: focused ? t.accent : Colors.transparent),
          boxShadow: focused ? [BoxShadow(color: t.accentSoft, spreadRadius: 3)] : null,
        ),
        child: widget.builder(_focus),
      ),
    );
  }
}

/// Полосы и всплывающее объявление поверх любого экрана.
class AnnouncementLayer extends StatelessWidget {
  const AnnouncementLayer({super.key, required this.account});

  final AccountSession account;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: account.announcements,
        builder: (context, _) {
          final t = Tokens.of(context);
          final data = account.announcements;
          final popup = data.popup;
          final tint = Color.alphaBlend(const Color(0xFFD23737).withValues(alpha: .09), t.sideBg);
          return Stack(children: [
            if (data.banners.isNotEmpty)
              Positioned(
                top: isMobile ? MediaQuery.paddingOf(context).top + 6 : 16,
                left: isMobile ? 10 : 16,
                right: isMobile ? 10 : 16,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      for (final b in data.banners)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(isMobile ? 24 : 16), boxShadow: const [BoxShadow(color: Color(0x2E000000), offset: Offset(0, 8), blurRadius: 32)]),
                          foregroundDecoration: const BoxDecoration(),
                          child: DecoratedBox(
                            decoration: BoxDecoration(border: Border(left: BorderSide(color: t.danger, width: 3))),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                              child: Row(children: [
                                Ic(_bell, size: 16, color: t.danger),
                                const SizedBox(width: 10),
                                Expanded(child: Text('${b['text'] ?? ''}', style: uiText(13, 500, t.text, line: 18.2), textScaler: TextScaler.noScaling)),
                                const SizedBox(width: 10),
                                Hover(
                                  onTap: () => data.dismiss((b['id'] as num).toInt()),
                                  builder: (context, hovered) => Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(color: hovered ? t.surf2 : null, borderRadius: BorderRadius.circular(12)),
                                    child: Center(child: Ic(AppIcon.close, size: 18, color: t.text2)),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
            if (popup != null)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0x66000000),
                  child: Center(
                    child: Container(
                      width: isMobile ? null : 400,
                      margin: isMobile ? const EdgeInsets.symmetric(horizontal: 28) : null,
                      padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
                      decoration: BoxDecoration(
                        color: Color.alphaBlend(const Color(0xFFD23737).withValues(alpha: .14), t.sideBg),
                        borderRadius: BorderRadius.circular(isMobile ? 34 : 24),
                        border: Border.all(color: const Color(0x38D23737)),
                        boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 8), blurRadius: 32)],
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Container(width: 28, height: 28, decoration: BoxDecoration(color: t.danger.withValues(alpha: .1), shape: BoxShape.circle), child: Center(child: Ic(_bell, size: 14, color: t.danger))),
                          const SizedBox(width: 9),
                          Text('Системное объявление', style: uiText(15, 700, t.dark ? t.danger : const Color(0xFFA8302C), line: 19), textScaler: TextScaler.noScaling),
                        ]),
                        const SizedBox(height: 14),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .5),
                          child: SingleChildScrollView(child: Text(popup, style: uiText(13, 400, t.text, line: 20.8), textScaler: TextScaler.noScaling)),
                        ),
                        const SizedBox(height: 16),
                        Hover(
                          onTap: data.closePopup,
                          builder: (context, hovered) => Container(
                            height: isMobile ? 48 : 36,
                            decoration: BoxDecoration(color: hovered ? Color.lerp(t.accent, Colors.white, .1) : t.accent, borderRadius: BorderRadius.circular(99)),
                            child: Center(child: Text('OK', style: uiText(13, 600, const Color(0xFF0C0E10), line: 16), textScaler: TextScaler.noScaling)),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ]);
        },
      );
}
