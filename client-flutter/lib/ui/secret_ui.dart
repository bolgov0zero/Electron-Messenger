// Секретные чаты: плашка вместо поля ввода, пока чат не расшифрован, и окна подключения устройств
// (scRenderBanner, scRenderSyncModal, scOpenDevices в client/src/app.js). Размеры сняты с запущенного клиента.
import 'people_dialogs.dart' show WindowCard;
import '../platform/mobile.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/secret_chats.dart';
import '../core/secret_crypto.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';

const _lock = AppIcon('<rect width="18" height="11" x="3" y="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>');
const _screen = AppIcon('<rect width="20" height="14" x="2" y="3" rx="2"/><line x1="8" x2="16" y1="21" y2="21"/><line x1="12" x2="12" y1="17" y2="21"/>');

/// Кнопки плашки и окон: главная — залитая, вторая — приглушённая.
class _Button extends StatelessWidget {
  const _Button(this.label, this.onTap, {this.ghost = false, this.height = 30, this.pad = 14, this.size = 12.5});

  final String label;
  final VoidCallback onTap;
  final bool ghost;
  final double height, pad, size;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final background = ghost ? Color.lerp(t.sideBg, t.text.withValues(alpha: 1), .08)! : t.accentFill;
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        height: isMobile ? height + 6 : height,
        padding: EdgeInsets.symmetric(horizontal: pad),
        decoration: BoxDecoration(
            color: hovered ? Color.alphaBlend(t.text.withValues(alpha: .06), background) : background, borderRadius: BorderRadius.circular(isMobile ? 99 : 12)),
        child: Center(
          widthFactor: 1,
          child: Text(label, style: uiText(size, 600, ghost ? t.text : Colors.white, line: 17), textScaler: TextScaler.noScaling),
        ),
      ),
    );
  }
}

/// Мигающая точка «ждём».
class _Dot extends StatefulWidget {
  const _Dot();

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 600))..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: .35, end: 1.0).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: Tokens.of(context).accent, shape: BoxShape.circle)),
      );
}

/// Плашка вместо поля ввода: «Расшифровать» → поле кода → ожидание собеседника.
class SecretBanner extends StatefulWidget {
  const SecretBanner({super.key, required this.account, required this.chatId});

  final AccountSession account;
  final int chatId;

  @override
  State<SecretBanner> createState() => SecretBannerState();
}

class SecretBannerState extends State<SecretBanner> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  var _open = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(SecretBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId == widget.chatId) return;
    _open = _busy = false;
    _code.clear();
  }

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Раскрыть поле кода.
  void open() {
    setState(() => _open = true);
    _focus.requestFocus();
  }

  Future<void> _submit() async {
    if (_busy || _code.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final error = await widget.account.secrets.redeem(widget.chatId, _code.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (error == null) {
        _open = false;
        _code.clear();
      }
    });
    if (error != null) showActionToast(context, error);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final waiting = widget.account.secrets.waiting(widget.chatId);
    final title = waiting ? 'Код принят' : (_open ? 'Введите код' : 'Чат зашифрован');
    final sub = waiting ? 'Ждём подтверждения собеседника' : (_open ? null : 'Сообщения видны после расшифровки');
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: isMobile ? null : BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(10)),
          child: Ic(_lock, size: 16, color: t.accentInk),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(13, 600, t.text, line: 16.5), textScaler: TextScaler.noScaling),
            if (sub != null)
              Row(children: [
                if (waiting) ...[const _Dot(), const SizedBox(width: 7)],
                Flexible(child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(11.5, 400, t.muted, line: 14.5), textScaler: TextScaler.noScaling)),
              ]),
          ]),
        ),
        const SizedBox(width: 10),
        if (waiting)
          _Button('Отменить', () => unawaited(widget.account.secrets.cancelRequest(widget.chatId)), ghost: true)
        else if (!_open)
          _Button('Расшифровать', open)
        else ...[
          _field(t),
          const SizedBox(width: 10),
          _Button('Подтвердить', () => unawaited(_submit())),
          const SizedBox(width: 10),
          Hover(
            onTap: () => setState(() => _open = false),
            builder: (context, hovered) => Semantics(
              button: true,
              label: 'Свернуть',
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
              ),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _field(Tokens t) => Container(
        width: 150,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        foregroundDecoration: _focus.hasFocus
            ? BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: t.accent, width: 1))
            : null,
        decoration: BoxDecoration(
          color: t.surf2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _focus.hasFocus ? t.accent : t.line),
          boxShadow: _focus.hasFocus
              ? [BoxShadow(color: t.accent, spreadRadius: 4), BoxShadow(color: t.accentSoft, spreadRadius: 2)]
              : null,
        ),
        child: EdgeCaret(child: TextField(
          contextMenuBuilder: inputMenu,
          controller: _code,
          focusNode: _focus,
          maxLines: 1,
          inputFormatters: [
            LengthLimitingTextInputFormatter(12),
            TextInputFormatter.withFunction((_, next) => next.copyWith(text: next.text.toUpperCase())),
          ],
          onSubmitted: (_) {
            _focus.requestFocus();
            unawaited(_submit());
          },
          style: uiText(14, 500, t.text, line: 18, spacing: 1.1),
          cursorColor: t.text,
          cursorWidth: 1,
          decoration: InputDecoration.collapsed(hintText: 'КОД', hintStyle: uiText(14, 500, t.muted, line: 18)),
        )),
      );
}

/// Рамка окна: заголовок, крестик и содержимое.
Widget _window(BuildContext context, String title, List<Widget> body) {
  final t = Tokens.of(context);
  // Телефон: лист iOS с крестиком в шапке
  if (isMobile) {
    return WindowCard(
      title: title,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: body),
      ),
    );
  }
  return Container(
    width: 420,
    decoration: modalCard(t),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 18, 8),
        child: Row(children: [
          Expanded(child: Text(title, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling)),
          Hover(
            onTap: () => Navigator.of(context).pop(),
            builder: (context, hovered) => Semantics(
              button: true,
              label: 'Закрыть',
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
              ),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: body),
      ),
    ]),
  );
}

/// «Предоставить доступ» и следом «Подтвердить устройство».
class _SyncWindow extends StatefulWidget {
  const _SyncWindow({required this.account, required this.chatId, this.redeemed});

  final AccountSession account;
  final int chatId;
  final SecretRedeemed? redeemed;

  static var shown = 0;

  @override
  State<_SyncWindow> createState() => _SyncWindowState();
}

class _SyncWindowState extends State<_SyncWindow> {
  late SecretRedeemed? _redeemed = widget.redeemed;
  StreamSubscription<SecretRedeemed>? _requests;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _SyncWindow.shown++;
    _requests = widget.account.secretRequests.listen((r) {
      if (r.chatId == widget.chatId) setState(() => _redeemed = r);
    });
  }

  @override
  void dispose() {
    _SyncWindow.shown--;
    _requests?.cancel();
    super.dispose();
  }

  Future<void> _approve(SecretRedeemed redeemed) async {
    if (_busy) return;
    _busy = true;
    final error = await widget.account.secrets.approve(redeemed);
    _busy = false;
    if (!mounted) return;
    showActionToast(context, error ?? 'Устройство подтверждено');
    if (error == null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final redeemed = _redeemed;
    if (redeemed == null) {
      final code = widget.account.secrets.grants[widget.chatId]?.code ?? '';
      return _window(context, 'Предоставить доступ', [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('Продиктуйте собеседнику код. Он действует 10 минут.', style: uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
            const SizedBox(height: 10),
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text.withValues(alpha: 1), .04), borderRadius: BorderRadius.circular(16)),
              child: Row(children: [
                Expanded(
                  child: Text(formatSecretCode(code),
                      maxLines: 1, style: monoText(22, t.text, line: 28).copyWith(fontWeight: FontWeight.w700, letterSpacing: 3.08), textScaler: TextScaler.noScaling),
                ),
                Hover(
                  onTap: () {
                    unawaited(Clipboard.setData(ClipboardData(text: code)));
                    showActionToast(context, 'Код скопирован');
                  },
                  builder: (context, hovered) => Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(color: hovered ? t.hover : null, border: Border.all(color: t.line), borderRadius: BorderRadius.circular(8)),
                    child: Center(widthFactor: 1, child: Text('Копировать', style: uiText(12, 400, t.text, line: 16), textScaler: TextScaler.noScaling)),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 10),
            Row(children: [
              const _Dot(),
              const SizedBox(width: 8),
              Text('Ждём, пока собеседник введёт код', style: uiText(12, 400, t.text2, line: 16), textScaler: TextScaler.noScaling),
            ]),
          ]),
        ),
      ]);
    }
    final device = '${redeemed.label ?? 'Устройство'}, ${redeemed.platform == 'electron' ? 'приложение' : 'браузер'}';
    return _window(context, 'Подтвердить устройство', [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Собеседник ввёл код и просит открыть чат:', style: uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling),
          const SizedBox(height: 10),
          Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(border: Border.all(color: t.line), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(9)),
                child: Ic(_screen, size: 16, color: t.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(device, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(14, 600, t.text, line: 18), textScaler: TextScaler.noScaling),
                  Text('${redeemed.ip == null ? '' : 'IP ${redeemed.ip} · '}запрос только что',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12, 400, t.text2, line: 16), textScaler: TextScaler.noScaling),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 10),
          Text('Подтверждайте, только если собеседник ввёл продиктованный вами код и сейчас с вами на связи.',
              style: uiText(11.5, 400, t.muted, line: 15), textScaler: TextScaler.noScaling),
        ]),
      ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Row(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Button('Назад', () => setState(() => _redeemed = null), ghost: true),
          const SizedBox(width: 8),
          _Button('Подтвердить', () => unawaited(_approve(redeemed)), height: 32),
        ]),
      ),
    ]);
  }
}

/// «Предоставить доступ» из меню чата.
Future<void> grantSecretAccess(BuildContext context, AccountSession account, int chatId) async {
  final error = await account.secrets.grant(chatId);
  if (!context.mounted) return;
  if (error != null) return showActionToast(context, error);
  await showModal<void>(context, (_) => _SyncWindow(account: account, chatId: chatId));
}

/// Собеседник ввёл код, а окна с кодом уже нет — открыть подтверждение.
Future<void> showSecretRequest(BuildContext context, AccountSession account, SecretRedeemed redeemed) async {
  if (_SyncWindow.shown > 0) return;
  await showModal<void>(context, (_) => _SyncWindow(account: account, chatId: redeemed.chatId, redeemed: redeemed));
}

/// «Устройства чата».
Future<void> secretDevicesDialog(BuildContext context, AccountSession account, int chatId) async {
  final list = await account.secrets.devices(chatId);
  if (!context.mounted) return;
  if (list.error != null) return showActionToast(context, list.error!);
  final mine = await account.deviceId();
  if (!context.mounted) return;
  await showModal<void>(context, (_) => _DevicesWindow(account: account, chatId: chatId, rows: list.rows, mine: mine));
}

class _DevicesWindow extends StatefulWidget {
  const _DevicesWindow({required this.account, required this.chatId, required this.rows, required this.mine});

  final AccountSession account;
  final int chatId;
  final List<Map<String, dynamic>> rows;
  final String mine;

  @override
  State<_DevicesWindow> createState() => _DevicesWindowState();
}

class _DevicesWindowState extends State<_DevicesWindow> {
  late var _rows = widget.rows;
  StreamSubscription<Map<String, dynamic>>? _events;

  @override
  void initState() {
    super.initState();
    // Устройство подключили или отключили, пока окно открыто
    _events = widget.account.events.where((e) => e['type'] == 'reload_chats').listen((_) async {
      final list = await widget.account.secrets.devices(widget.chatId);
      if (mounted && list.error == null) setState(() => _rows = list.rows);
    });
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final names = {for (final m in widget.account.findChat(widget.chatId)?.members ?? const <Map<String, dynamic>>[]) (m['id'] as num?)?.toInt(): m['display_name']};
    return _window(context, 'Устройства секретного чата', [
      ExactLines(
        line: 19.5,
        child: Text('Здесь видно, на каких устройствах открыт доступ к чату. Ключ не переносится сам: новое устройство подключается только с подтверждения собеседника.',
            style: uiText(13, 400, t.text2, line: 19.5), textScaler: TextScaler.noScaling),
      ),
      for (final r in _rows) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: Color.lerp(t.sideBg, t.text.withValues(alpha: 1), .04), borderRadius: BorderRadius.circular(16)),
          child: Text(
              '${r['device_label'] ?? 'Устройство'} · ${names[(r['user_id'] as num?)?.toInt()] ?? 'Пользователь'}${r['device_id'] == widget.mine ? ' — это устройство' : ''}',
              style: uiText(14, 600, t.text, line: 18),
              textScaler: TextScaler.noScaling),
        ),
      ],
      const SizedBox(height: 16),
      Align(alignment: Alignment.centerRight, child: _Button('Закрыть', () => Navigator.of(context).pop(), ghost: true, height: 36, pad: 18, size: 13)),
    ]);
  }
}
