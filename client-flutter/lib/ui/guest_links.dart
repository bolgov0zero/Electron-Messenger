// Гостевые ссылки группы и комнаты (guestlinks.js): создать, посмотреть, продлить, отозвать, сбросить устройство.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/flag.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'people_dialogs.dart';

const _lifetimes = [('2 часа', 7200), ('8 часов', 28800), ('Сутки', 86400), ('3 суток', 259200), ('Неделя', 604800)];
const _extensions = [('1 час', 3600), ('2 часа', 7200), ('8 часов', 28800), ('Сутки', 86400), ('3 суток', 259200)];
const _months = ['янв.', 'февр.', 'мар.', 'апр.', 'мая', 'июн.', 'июл.', 'авг.', 'сент.', 'окт.', 'нояб.', 'дек.'];
const _warn = Color(0xFFC98A12);
const _infoIcon = AppIcon('<circle cx="12" cy="12" r="10"/><path d="M12 16v-4"/><path d="M12 8h.01"/>');
const _plusIcon = AppIcon('<path d="M5 12h14"/><path d="M12 5v14"/>');
const _resetIcon = AppIcon('<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>');

String _two(int n) => n.toString().padLeft(2, '0');

Future<void> guestLinksDialog(BuildContext context, AccountSession account, int chatId, String chatName, {bool showNote = false}) =>
    showWindow<void>(context, (_) => _GuestLinks(account: account, chatId: chatId, chatName: chatName, showNote: showNote));

class _GuestLinks extends StatefulWidget {
  const _GuestLinks({required this.account, required this.chatId, required this.chatName, required this.showNote});

  final AccountSession account;
  final int chatId;
  final String chatName;
  final bool showNote;

  @override
  State<_GuestLinks> createState() => _GuestLinksState();
}

class _GuestLinksState extends State<_GuestLinks> {
  var _lifetime = 86400;
  final _extend = <int, int>{};
  List<Map<String, dynamic>>? _links;
  String _error = '', _url = '';
  var _busy = false, _copied = false;
  late var _note = widget.showNote;
  /// Разница часов сервера и компьютера, секунды.
  var _skew = 0;
  int? _revoking;
  Timer? _tick, _revokeOff, _copiedOff;
  final _urlField = TextEditingController();

  StreamSubscription<Map<String, dynamic>>? _events;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // Гость вошёл или вышел: сервер сообщает это участникам как «список чатов изменился»
    _events = widget.account.events.listen((event) {
      if (event['type'] == 'reload_chats') unawaited(_load());
    });
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => setState(() {}));
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    _tick?.cancel();
    _revokeOff?.cancel();
    _copiedOff?.cancel();
    _urlField.dispose();
    super.dispose();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000 + _skew;

  Future<void> _load() async {
    final r = await widget.account.request('GET', '/guest/links?chat_id=${widget.chatId}');
    if (!mounted) return;
    setState(() {
      if (!r.ok) {
        _error = r.error ?? 'Не удалось загрузить список';
        return;
      }
      _links = (r.map['links'] as List? ?? const []).cast<Map<String, dynamic>>();
      final now = (r.map['now'] as num?)?.toInt();
      if (now != null) _skew = now - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    });
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    final r = await widget.account.request('POST', '/guest/links', {'chat_id': widget.chatId, 'ttl_sec': _lifetime});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!r.ok) {
        _error = r.error ?? 'Не удалось создать ссылку';
        return;
      }
      _url = '${r.map['url']}';
      _urlField.value = TextEditingValue(text: _url, selection: TextSelection(baseOffset: 0, extentOffset: _url.length));
      _copied = false;
    });
    if (r.ok) await _load();
  }

  Future<void> _act(String method, String path, String failed, [Object? body]) async {
    final r = await widget.account.request(method, path, body);
    if (!mounted) return;
    setState(() => _error = r.ok ? '' : (r.error ?? failed));
    if (r.ok) await _load();
  }

  // Отзыв — вторым нажатием в течение трёх секунд
  void _revoke(int id) {
    _revokeOff?.cancel();
    if (_revoking == id) {
      _revoking = null;
      unawaited(_act('DELETE', '/guest/links/$id', 'Не удалось отозвать'));
      return;
    }
    setState(() => _revoking = id);
    _revokeOff = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _revoking = null);
    });
  }

  Widget _button(Tokens t, {AppIcon? icon, String? label, required VoidCallback? onTap, required Color bg, required Color fg, String? tip, double? width}) {
    final button = Hover(
      onTap: onTap,
      builder: (context, hovered) => Opacity(
        opacity: onTap == null ? .5 : 1,
        child: Container(
          width: width,
          height: 36,
          padding: width == null ? const EdgeInsets.symmetric(horizontal: 18) : null,
          decoration: BoxDecoration(color: hovered && onTap != null ? Color.lerp(bg, t.text, .08) : bg, borderRadius: BorderRadius.circular(12)),
          child: Center(
            widthFactor: width == null ? 1 : null,
            child: icon != null ? Ic(icon, size: 16, color: fg) : Text(label!, style: uiText(13, 600, fg, line: 16), textScaler: TextScaler.noScaling),
          ),
        ),
      ),
    );
    return tip == null ? button : Tooltip(message: tip, child: button);
  }

  Widget _select(Tokens t, double width, List<(String, int)> options, int value, ValueChanged<int> onChanged) => _Select(width: width, options: options, value: value, onChanged: onChanged);

  Widget _row(Tokens t, Map<String, dynamic> link) {
    final id = (link['id'] as num).toInt();
    final state = link['state'] as String? ?? 'expired';
    final live = state == 'pending' || state == 'active';
    final expires = (link['expires_at'] as num).toInt();
    final (label, color) = switch (state) {
      'pending' => ('Ждёт входа', _warn),
      'active' => ('Активна', t.accent),
      'revoked' => ('Отозвана', t.muted),
      _ => ('Закончилась', t.muted),
    };
    final d = DateTime.fromMillisecondsSinceEpoch(expires * 1000);
    final left = (expires - _now).clamp(0, 1 << 31);
    return Container(
      height: 57,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: t.line.withValues(alpha: .09)))),
      child: Row(children: [
        Expanded(
          child: Tooltip(
            message: 'Создал ${link['created_by_name'] ?? '—'}',
            waitDuration: const Duration(milliseconds: 500),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Line((link['guest_name'] as String?)?.isNotEmpty == true ? link['guest_name'] as String : 'Гость ещё не входил', uiText(13.5, 700, t.text, line: 18)),
              Line('до ${d.day} ${_months[d.month - 1]}, ${_two(d.hour)}:${_two(d.minute)}', uiText(12, 400, t.muted, line: 16)),
            ]),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 92,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: color.withValues(alpha: .13), borderRadius: BorderRadius.circular(8)),
              child: Text(label, style: uiText(10.5, 600, color, line: 14), textScaler: TextScaler.noScaling),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 58,
          child: live
              ? Tooltip(message: 'Осталось, ч:мин', child: Text('${_two(left ~/ 3600)}:${_two(left % 3600 ~/ 60)}', style: uiText(14.5, 700, t.accentInk, line: 19).copyWith(fontFeatures: const [FontFeature.tabularFigures()]), textScaler: TextScaler.noScaling))
              : Text('—', style: uiText(14.5, 400, t.muted, line: 19)),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 242,
          child: !live
              ? const SizedBox()
              : Row(children: [
                  _select(t, 104, _extensions, _extend[id] ?? 7200, (v) => setState(() => _extend[id] = v)),
                  const SizedBox(width: 6),
                  _button(t, icon: _plusIcon, tip: 'Продлить', width: 36, bg: t.accentFill, fg: Colors.white, onTap: () => unawaited(_act('POST', '/guest/links/$id/extend', 'Не удалось продлить', {'add_sec': _extend[id] ?? 7200}))),
                  if (state == 'active' && flag(link['bound'])) ...[
                    const SizedBox(width: 6),
                    _button(t, icon: _resetIcon, tip: 'Сбросить устройство: разрешить вход с нового', width: 36, bg: t.surf2, fg: t.text2, onTap: () => unawaited(_act('POST', '/guest/links/$id/reset-device', 'Не удалось сбросить'))),
                  ],
                  const SizedBox(width: 6),
                  if (_revoking == id)
                    _button(t, label: 'Точно?', bg: t.danger.withValues(alpha: .14), fg: t.danger, onTap: () => _revoke(id))
                  else
                    _button(t, icon: AppIcon.ban, tip: 'Отозвать ссылку', width: 36, bg: t.danger.withValues(alpha: .1), fg: t.danger, onTap: () => _revoke(id)),
                ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final links = _links;
    Widget head(String text) => Text(text.toUpperCase(), style: uiText(10, 700, t.muted, line: 13, spacing: .5), textScaler: TextScaler.noScaling);
    final size = MediaQuery.sizeOf(context);
    return WindowCard(
      title: 'Гостевая ссылка',
      subtitle: widget.chatName,
      width: size.width < 752 ? size.width - 32 : 720,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
            child: Row(children: [
              _select(t, 150, _lifetimes, _lifetime, (v) => setState(() => _lifetime = v)),
              const SizedBox(width: 8),
              _button(t, label: 'Создать ссылку', bg: t.accentFill, fg: Colors.white, onTap: _busy ? null : () => unawaited(_create())),
              const Spacer(),
              _button(t, icon: _infoIcon, tip: 'Что это такое', width: 36, bg: t.surf2, fg: t.text2, onTap: () => setState(() => _note = !_note)),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_note) ...[
                  Text('Человек без учётной записи входит по ссылке в этот чат на время: пишет и отвечает, но не видит прошлой переписки и профилей. Одна ссылка — один гость, и работает она только с его устройства.',
                      style: uiText(13, 400, t.text2, line: 19.5), textScaler: TextScaler.noScaling),
                  const SizedBox(height: 12),
                ],
                if (_error.isNotEmpty) ...[
                  Text(_error, style: uiText(12.5, 400, t.danger, line: 17), textScaler: TextScaler.noScaling),
                  const SizedBox(height: 12),
                ],
                if (_url.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(16)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('Ссылка создана. Скопируйте её сейчас: потом она не показывается, останется только отозвать и создать новую.', style: uiText(13, 400, t.text, line: 19.5), textScaler: TextScaler.noScaling),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                          child: Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.accent)),
                            child: EdgeCaret(child: TextField(
                              contextMenuBuilder: inputMenu,
                              controller: _urlField,
                              readOnly: true,
                              autofocus: true,
                              cursorWidth: 1,
                              style: uiText(13, 400, t.text, line: 17),
                              decoration: const InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero),
                            )),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _button(t, label: _copied ? 'Скопировано' : 'Копировать', bg: t.accentFill, fg: Colors.white, onTap: () async {
                          await Clipboard.setData(ClipboardData(text: _url));
                          if (!mounted) return;
                          setState(() => _copied = true);
                          _copiedOff?.cancel();
                          _copiedOff = Timer(const Duration(milliseconds: 1800), () {
                            if (mounted) setState(() => _copied = false);
                          });
                        }),
                      ]),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],
                if (links != null && links.isEmpty)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('Ссылок пока нет', textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
                else if (links != null)
                  Container(
                    decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text, .04), borderRadius: BorderRadius.circular(16)),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
                        child: Row(children: [
                          Expanded(child: head('Гость')),
                          const SizedBox(width: 12),
                          SizedBox(width: 92, child: head('Статус')),
                          const SizedBox(width: 12),
                          SizedBox(width: 58, child: Text('ОСТАЛОСЬ', softWrap: false, overflow: TextOverflow.visible, style: uiText(10, 700, t.muted, line: 13, spacing: .5), textScaler: TextScaler.noScaling)),
                          const SizedBox(width: 254),
                        ]),
                      ),
                      for (final link in links) _row(t, link),
                    ]),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Свой выпадающий список: строка выбора и карточка вариантов под ней.
class _Select extends StatefulWidget {
  const _Select({required this.width, required this.options, required this.value, required this.onChanged});

  final double width;
  final List<(String, int)> options;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_Select> createState() => _SelectState();
}

class _SelectState extends State<_Select> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final current = widget.options.where((o) => o.$2 == widget.value).firstOrNull ?? widget.options.first;
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(t.sideBg),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        minimumSize: WidgetStatePropertyAll(Size(widget.width, 0)),
      ),
      menuChildren: [
        for (final (label, value) in widget.options)
          MenuItemButton(
            onPressed: () => widget.onChanged(value),
            style: ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(widget.width - 8, 32)),
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
              shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
            ),
            trailingIcon: value == widget.value ? Ic(AppIcon.check, size: 14, color: t.accentInk) : null,
            child: Text(label, style: uiText(13, 500, t.text, line: 17), textScaler: TextScaler.noScaling),
          ),
      ],
      builder: (context, controller, _) => Hover(
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        builder: (context, hovered) => Container(
          width: widget.width,
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(color: hovered || controller.isOpen ? t.sel : t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Expanded(child: Line(current.$1, uiText(14, 400, t.text, line: 18))),
            Ic(AppIcon.chevron, size: 14, color: t.muted),
          ]),
        ),
      ),
    );
  }
}
