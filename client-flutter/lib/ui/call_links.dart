// Ссылки на видеозвонок для гостей (calllinks.js): создать, скопировать, начать звонок, завершить, удалить.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'people_dialogs.dart';
import 'settings/kit.dart';

const _lifetimes = [('2 часа', 7200), ('8 часов', 28800), ('Сутки', 86400), ('3 суток', 259200), ('Неделя', 604800)];
const _months = ['янв.', 'февр.', 'мар.', 'апр.', 'мая', 'июн.', 'июл.', 'авг.', 'сент.', 'окт.', 'нояб.', 'дек.'];
const _warnings = {
  'not_public': 'Сервер звонков не отмечен как доступный из интернета: гости вне вашей сети не смогут подключиться (раздел «Звонки» в админке).',
  'insecure': 'Адрес сервера звонков без wss://: браузер гостя не даст использовать камеру и микрофон.',
};
const _warn = Color(0xFFC98A12);
const _trashIcon = AppIcon('<path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>');

/// Токен из ссылки на звонок этого сервера (/k/…): такая ссылка открывается звонком, а не браузером.
String? callLinkToken(String url, String siteUrl) {
  final uri = Uri.tryParse(url), site = Uri.tryParse(siteUrl);
  if (uri == null || site == null || !uri.hasScheme || uri.scheme != site.scheme || uri.host != site.host || uri.port != site.port) return null;
  return RegExp(r'^/k/([\w-]{16,100})/?$').firstMatch(uri.path)?.group(1);
}

Future<void> callLinksDialog(BuildContext context, AccountSession account) => showWindow<void>(context, (_) => _CallLinks(account: account));

class _CallLinks extends StatefulWidget {
  const _CallLinks({required this.account});

  final AccountSession account;

  @override
  State<_CallLinks> createState() => _CallLinksState();
}

class _CallLinksState extends State<_CallLinks> {
  final _title = TextEditingController();
  var _lifetime = 86400;
  var _links = <Map<String, dynamic>>[];
  var _loaded = false, _busy = false;
  var _error = '', _listError = '';
  var _warned = <String>[];
  /// Подтверждение прямо в строке: (id ссылки, завершить или удалить).
  (int, bool)? _ask;
  int? _copied;
  Timer? _timer, _askOff, _copiedOff;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _askOff?.cancel();
    _copiedOff?.cancel();
    _title.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await widget.account.request('GET', '/calllinks');
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _listError = r.ok ? '' : (r.error ?? 'Не удалось загрузить список');
      if (!r.ok) return;
      _links = (r.map['links'] as List? ?? const []).cast<Map<String, dynamic>>();
      _warned = [for (final w in r.map['warnings'] as List? ?? const []) if (_warnings[w] != null) _warnings[w]!];
    });
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    final r = await widget.account.request('POST', '/calllinks', {'ttl': _lifetime, 'title': _title.text.trim()});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!r.ok) _error = r.error ?? 'Не удалось создать ссылку';
    });
    if (!r.ok) return;
    _title.clear();
    await _load();
  }

  void _confirm((int, bool)? value) {
    _askOff?.cancel();
    setState(() => _ask = value);
    if (value != null) {
      _askOff = Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => _ask = null);
      });
    }
  }

  Future<void> _yes(int id, bool end) async {
    final r = end ? await widget.account.request('POST', '/calllinks/$id/end') : await widget.account.request('DELETE', '/calllinks/$id');
    if (!mounted) return;
    setState(() => _error = r.ok ? '' : (r.error ?? (end ? 'Не удалось завершить' : 'Не удалось удалить')));
    _confirm(null);
    await _load();
  }

  String _url(Map<String, dynamic> link) => '${widget.account.siteUrl}/k/${link['token']}';

  Widget _button(Tokens t, {String? label, AppIcon? icon, required VoidCallback? onTap, Color? bg, Color? fg, String? tip}) {
    final background = bg ?? t.surf2, foreground = fg ?? t.text;
    final button = Hover(
      onTap: onTap,
      builder: (context, hovered) => Opacity(
        opacity: onTap == null ? .5 : 1,
        child: Container(
          width: icon != null ? 36 : null,
          height: 36,
          padding: icon != null ? null : const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: hovered && onTap != null ? Color.lerp(background, t.text, .08) : background, borderRadius: BorderRadius.circular(12)),
          child: Center(
            widthFactor: icon != null ? null : 1,
            child: icon != null ? Ic(icon, size: 14, color: foreground) : Text(label!, style: uiText(13, 600, foreground, line: 16), textScaler: TextScaler.noScaling),
          ),
        ),
      ),
    );
    return tip == null ? button : Tooltip(message: tip, child: button);
  }

  Widget _chip(Tokens t, String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: .13), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: uiText(10.5, 600, color, line: 14), textScaler: TextScaler.noScaling),
      );

  Widget _field(Tokens t, {required Widget child, bool active = false}) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12), border: Border.all(color: active ? t.accent : Colors.transparent)),
        child: child,
      );

  Widget _item(Tokens t, Map<String, dynamic> link) {
    final id = (link['id'] as num).toInt();
    final live = link['live'] == true;
    final waiting = (link['waiting'] as num?)?.toInt() ?? 0;
    final expires = DateTime.fromMillisecondsSinceEpoch(((link['expires_at'] as num?)?.toInt() ?? 0) * 1000);
    String two(int n) => n.toString().padLeft(2, '0');
    final title = link['title'] as String? ?? '';
    final ask = _ask != null && _ask!.$1 == id ? _ask : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title.isNotEmpty) ...[Text(title, style: uiText(13, 600, t.text, line: 17), textScaler: TextScaler.noScaling), const SizedBox(height: 8)],
        Row(children: [
          Expanded(child: _field(t, child: SelectableText(_url(link), maxLines: 1, style: uiText(13, 400, t.text, line: 17)))),
          const SizedBox(width: 8),
          _button(t, label: _copied == id ? 'Скопировано' : 'Копировать', onTap: () async {
            await Clipboard.setData(ClipboardData(text: _url(link)));
            if (!mounted) return;
            setState(() => _copied = id);
            _copiedOff?.cancel();
            _copiedOff = Timer(const Duration(milliseconds: 1800), () {
              if (mounted) setState(() => _copied = null);
            });
          }),
        ]),
        const SizedBox(height: 8),
        if (ask != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: t.danger.withValues(alpha: .1), borderRadius: BorderRadius.circular(12), border: Border.all(color: t.danger.withValues(alpha: .3))),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ask.$2 ? 'Завершить звонок?' : 'Удалить ссылку?', style: uiText(13, 700, t.text, line: 17), textScaler: TextScaler.noScaling),
                  const SizedBox(height: 2),
                  Text(ask.$2 ? 'Звонок закончится у всех участников.' : 'Новые гости не войдут, идущий звонок продолжится.', style: uiText(11.5, 400, t.muted, line: 15), textScaler: TextScaler.noScaling),
                ]),
              ),
              const SizedBox(width: 8),
              _button(t, label: 'Отмена', onTap: () => _confirm(null)),
              const SizedBox(width: 8),
              _button(t, label: ask.$2 ? 'Завершить' : 'Удалить', bg: t.danger, fg: Colors.white, onTap: () => unawaited(_yes(id, ask.$2))),
            ]),
          )
        else
          Row(children: [
            live ? _chip(t, 'Идёт звонок · ${link['people'] ?? 0}', t.online) : _chip(t, 'Звонка нет', t.muted),
            if (waiting > 0) ...[const SizedBox(width: 8), _chip(t, 'Ждут входа: $waiting', _warn)],
            const SizedBox(width: 8),
            Text('до ${expires.day} ${_months[expires.month - 1]}, ${two(expires.hour)}:${two(expires.minute)}', style: uiText(12, 400, t.muted, line: 16), textScaler: TextScaler.noScaling),
            const Spacer(),
            _button(t, label: live ? 'Присоединиться' : 'Начать звонок', onTap: () {
              Navigator.of(context).pop();
              unawaited(widget.account.calls.joinLink('${link['token']}'));
            }),
            if (live) ...[const SizedBox(width: 8), _button(t, label: 'Завершить звонок', onTap: () => _confirm((id, true)))],
            const SizedBox(width: 8),
            _button(t, icon: _trashIcon, tip: 'Удалить ссылку', bg: t.danger.withValues(alpha: .1), fg: t.danger, onTap: () => _confirm((id, false))),
          ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final size = MediaQuery.sizeOf(context);
    return WindowCard(
      title: 'Ссылка на видеозвонок',
      subtitle: 'Для гостей без учётной записи',
      width: size.width < 672 ? size.width - 32 : 640,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          child: Row(children: [
            Expanded(
              child: _field(t,
                  child: TextField(
                    controller: _title,
                    maxLength: 80,
                    style: uiText(13, 400, t.text, line: 17),
                    cursorWidth: 1,
                    decoration: InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero, counterText: '', hintText: 'Название звонка (необязательно)', hintStyle: uiText(13, 400, t.muted, line: 17)),
                  )),
            ),
            const SizedBox(width: 8),
            SettingsSelect<int>(width: 110, height: 36, options: _lifetimes, value: _lifetime, onChanged: (v) => setState(() => _lifetime = v)),
            const SizedBox(width: 8),
            _button(t, label: 'Создать ссылку', bg: t.accentFill, fg: Colors.white, onTap: _busy ? null : () => unawaited(_create())),
          ]),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Тот, кто создал ссылку, ведёт звонок: гостей он впускает сам. Сотрудники входят без подтверждения. Если удалить ссылку, новые гости не войдут, а идущий звонок продолжится.',
                  style: uiText(13, 400, t.text2, line: 19.5), textScaler: TextScaler.noScaling),
              const SizedBox(height: 12),
              for (final w in _warned) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(w, style: uiText(12.5, 400, _warn, line: 18), textScaler: TextScaler.noScaling)),
              if (_error.isNotEmpty || _listError.isNotEmpty)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error.isNotEmpty ? _error : _listError, style: uiText(12.5, 400, t.danger, line: 17), textScaler: TextScaler.noScaling)),
              if (_loaded && _listError.isEmpty && _links.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('Ссылок пока нет', textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling))
              else if (_links.isNotEmpty)
                Container(
                  decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text, .04), borderRadius: BorderRadius.circular(16)),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final (i, link) in _links.indexed) ...[
                      if (i > 0) Container(height: 1, color: t.line.withValues(alpha: .09)),
                      _item(t, link),
                    ],
                  ]),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}
