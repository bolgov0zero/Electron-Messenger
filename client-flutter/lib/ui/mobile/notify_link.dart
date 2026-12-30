// Уведомления на iPhone: приложение, поставленное из ipa, их само получать не может, поэтому их принимает
// страница /notify сервера, добавленная на экран «Домой». Здесь — код для неё и её состояние.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../platform/open_url.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import '../people_dialogs.dart';
import '../settings/kit.dart';

Future<void> notifyLinkDialog(BuildContext context, AccountSession account) =>
    showWindow<void>(context, (_) => _NotifyLink(account: account), grouped: true);

class _NotifyLink extends StatefulWidget {
  const _NotifyLink({required this.account});

  final AccountSession account;

  @override
  State<_NotifyLink> createState() => _NotifyLinkState();
}

class _NotifyLinkState extends State<_NotifyLink> with WidgetsBindingObserver {
  bool? _linked;
  String? _code, _error;

  AccountSession get account => widget.account;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Вернулись из Safari: страницу могли привязать. Код остаётся прежним — его как раз вводят
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    final linked = await account.notifyLinked();
    if (!mounted) return;
    setState(() => _linked = linked);
    if (linked != true && _code == null) await _newCode();
  }

  Future<void> _newCode() async {
    final (:code, :error) = await account.notifyCode();
    if (!mounted) return;
    setState(() {
      _code = code;
      _error = error;
    });
  }

  Future<void> _open() async {
    final url = account.fileUrl('/notify/')?.toString();
    if (url == null || !await openInBrowser(url)) {
      if (mounted) showActionToast(context, 'Не удалось открыть страницу');
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code!));
    if (mounted) showActionToast(context, 'Код скопирован');
  }

  Future<void> _unlink() async {
    if (!await confirmDialog(context, 'Отключить уведомления на этом iPhone?', ok: 'Отключить')) return;
    final error = await account.notifyUnlink();
    if (!mounted) return;
    if (error != null) return showActionToast(context, error);
    _code = null;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    Widget note(String text, {Color? color}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(text, style: uiText(13, 400, color ?? t.muted, line: 18), textScaler: TextScaler.noScaling),
        );
    final linked = _linked == true;
    return WindowCard(
      title: 'Уведомления',
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SettingsCard(children: [
            IosRow('На этом iPhone', value: _linked == null ? '…' : (linked ? 'Настроены' : 'Не настроены')),
          ]),
          note(linked
              ? 'Приходят через страницу «Уведомления» на экране «Домой»; открывать её не нужно. Показ текста и тихие часы настраиваются здесь, в приложении.'
              : 'Уведомления принимает страница вашего сервера, добавленная на экран «Домой». Настроить нужно один раз: откройте её, добавьте на «Домой» и введите там код.'),
          if (!linked && _code != null) ...[
            const SizedBox(height: 18),
            SettingsCard(children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Center(
                  child: Text(_code!,
                      semanticsLabel: 'Код ${_code!.split('').join(' ')}',
                      style: tabular(uiText(34, 600, t.text, line: 42, spacing: 8)),
                      textScaler: TextScaler.noScaling),
                ),
              ),
            ]),
            note('Код действует 10 минут и подходит один раз.'),
            const SizedBox(height: 18),
            SettingsCard(children: [
              IosRow('Открыть страницу в Safari', color: t.accentInk, onTap: () => unawaited(_open())),
              IosRow('Скопировать код', color: t.accentInk, onTap: () => unawaited(_copy())),
            ]),
          ],
          if (!linked && _error != null) note(_error!, color: t.danger),
          if (linked) ...[
            const SizedBox(height: 18),
            SettingsCard(children: [IosRow('Отключить уведомления', color: t.danger, onTap: () => unawaited(_unlink()))]),
          ],
        ]),
      ),
    );
  }
}
