// Раздел настроек «Звонки» (csPaneCalls из app.js, доступ и выбор устройств из calls.js).
import '../../platform/mobile.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/calls.dart';
import '../../core/flag.dart';
import '../design/controls.dart';
import '../dialogs.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import 'device_check.dart';
import 'kit.dart';

const _callWindow = MethodChannel('app/callwin');

const _kinds = [
  ('audioin', 'audioinput', 'Микрофон', 'Каким микрофоном говорить'),
  ('audioout', 'audiooutput', 'Динамик', 'Где слышать собеседника'),
  ('videoin', 'videoinput', 'Камера', 'Какую камеру включать'),
];

const _access = {
  'granted': 'Доступ есть',
  'denied': 'Доступ запрещён · нажмите',
  'prompt': 'Не разрешён · нажмите',
  'restricted': 'Ограничен системой',
  'nodev': 'Устройство не найдено',
  'unknown': 'Не проверено · нажмите',
};

class CallsPane extends StatefulWidget {
  const CallsPane({super.key, required this.account});

  final AccountSession account;

  @override
  State<CallsPane> createState() => _CallsPaneState();
}

class _CallsPaneState extends State<CallsPane> with WidgetsBindingObserver {
  var _devices = <rtc.MediaDeviceInfo>[];
  var _state = <String, String>{'microphone': 'unknown', 'camera': 'unknown', 'screen': 'unknown'};
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Вернулись из системных настроек — проверяем доступ заново
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    Map<String, String>? status;
    var devices = <rtc.MediaDeviceInfo>[];
    try {
      status = await _callWindow.invokeMapMethod<String, String>('mediaStatus');
    } catch (_) {}
    try {
      if (Platform.environment['CHAT_SMOKE_NOMEDIA'] != '1') devices = await rtc.navigator.mediaDevices.enumerateDevices();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _devices = devices;
      if (status != null) _state = status;
    });
  }

  String _chip(String kind, String deviceKind) {
    if (deviceKind.isNotEmpty && _devices.isNotEmpty && !_devices.any((d) => d.kind == deviceKind)) return 'nodev';
    return switch (_state[kind]) { 'granted' => 'granted', 'denied' => 'denied', 'restricted' => 'restricted', 'not-determined' => 'prompt', _ => 'unknown' };
  }

  Future<void> _ask(String kind, String state) async {
    if (state == 'nodev') {
      showActionToast(context, kind == 'camera' ? 'Камера не найдена: подключите её' : 'Микрофон не найден: подключите его');
      return;
    }
    setState(() => _busy.add(kind));
    Map<String, dynamic>? result;
    try {
      result = await _callWindow.invokeMapMethod<String, dynamic>('mediaAsk', {'kind': kind});
    } catch (_) {}
    _busy.remove(kind);
    await _refresh();
    if (!mounted || !flag(result?['opened'])) return;
    showActionToast(
        context,
        kind == 'screen'
            ? 'Открыл настройки системы: включите «Запись экрана» для приложения и перезапустите его'
            : 'Открыл настройки системы: включите доступ для приложения и вернитесь сюда');
  }

  Widget _chipButton(Tokens t, String kind, String deviceKind) {
    final state = _chip(kind, deviceKind), ok = state == 'granted', busy = _busy.contains(kind);
    final color = ok ? t.online : t.danger;
    return Hover(
      key: ValueKey('access-$kind'),
      onTap: busy ? () {} : () => unawaited(_ask(kind, state)),
      builder: (context, hovered) => Opacity(
        opacity: busy ? .6 : 1,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: Color.lerp(t.sideBg, color, .14), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Ic(ok ? AppIcon.check : AppIcon.close, size: 14, color: color),
            const SizedBox(width: 6),
            Text(busy ? 'Запрашиваем…' : _access[state]!, style: uiText(12.5, 600, color), textScaler: TextScaler.noScaling),
          ]),
        ),
      ),
    );
  }

  /// Телефон: состояние доступа значением справа, как в настройках iOS.
  Widget _accessRow(Tokens t, String kind, String deviceKind, String title) {
    final state = _chip(kind, deviceKind), ok = state == 'granted', busy = _busy.contains(kind);
    final value = busy
        ? 'Запрашиваем…'
        : switch (state) { 'granted' => 'Разрешён', 'denied' => 'Запрещён', 'restricted' => 'Ограничен', 'nodev' => 'Не найден', _ => 'Разрешить' };
    return IosRow(title,
        key: ValueKey('access-$kind'),
        value: value,
        valueColor: ok ? t.muted : (state == 'denied' || state == 'restricted' || state == 'nodev' ? t.danger : t.accentInk),
        chevron: !ok,
        onTap: busy || ok ? null : () => unawaited(_ask(kind, state)));
  }

  Widget _group(String title, List<Widget> rows) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [GroupTitle(title), SettingsCard(children: rows)]);

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final calls = widget.account.calls;
    final prefs = calls.prefs;
    bool on(String key) => flag(prefs[key]);
    Widget pref(String key, String title, String about, {bool value = false, bool disabled = false}) => Opacity(
          opacity: disabled ? .55 : 1,
          child: SettingsRow(
            title: title,
            about: about,
            trailing: SettingsSwitch(key: ValueKey('call-pref-$key'), value: value, label: title, onChanged: (_) => unawaited(calls.setPref(key, !on(key)))),
          ),
        );
    final enabled = on('enabled');
    final local = Calls.local;
    final selects = [
      for (final (key, kind, title, about) in _kinds)
        if (local != null)
          SettingsRow(
            title: title,
            about: '$about. Применится к следующему звонку',
            trailing: SettingsSelect<String>(
              key: ValueKey('call-device-$key'),
              width: 220,
              fit: true,
              value: local.devices[key]?['id'] ?? '',
              options: [
                ('По умолчанию', ''),
                for (final (i, d) in _devices.where((d) => d.kind == kind && d.deviceId != 'default' && d.deviceId != 'communications').indexed)
                  (d.label.isEmpty ? '$title ${i + 1}' : d.label, d.deviceId),
              ],
              onChanged: (id) {
                setState(() => local.setDevice(key, id, _devices.where((d) => d.deviceId == id).firstOrNull?.label ?? ''));
                showActionToast(context, 'Применится к следующему звонку');
              },
            ),
          ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _group('Звонки', [pref('enabled', 'Все звонки', 'Выключите, чтобы вам не звонили и вы не звонили: кнопок звонка не будет, уведомлений о звонках тоже', value: enabled)]),
      const SizedBox(height: 18),
      _group('Виды звонков', [
        if (on('audio_allowed')) pref('audio', 'Аудиозвонки', 'Голосовые звонки без видео', value: on('audio') && enabled, disabled: !enabled),
        pref('video', 'Видеозвонки', 'Звонки, в которых может быть камера', value: on('video') && enabled, disabled: !enabled),
      ]),
      const SizedBox(height: 18),
      _group('Доступ к устройствам', isMobile ? [_accessRow(t, 'microphone', 'audioinput', 'Микрофон'), _accessRow(t, 'camera', 'videoinput', 'Камера')] : [
        SettingsRow(title: 'Микрофон', about: 'Нужен для любых звонков. Нажмите, чтобы проверить или разрешить доступ', trailing: _chipButton(t, 'microphone', 'audioinput')),
        SettingsRow(title: 'Камера', about: 'Нужна для видеозвонков', trailing: _chipButton(t, 'camera', 'videoinput')),
        if (Platform.isMacOS)
          SettingsRow(
              title: 'Запись экрана',
              about: 'Нужна, чтобы показывать свой экран собеседникам. После включения в системных настройках перезапустите приложение',
              trailing: _chipButton(t, 'screen', '')),
      ]),
      const SizedBox(height: 18),
      if (local != null) ...[
        // iPhone сам выбирает микрофон и динамик: списков устройств там не бывает
        _group(isMobile ? 'Во время звонка' : 'Устройства для звонков', [
          if (selects.isNotEmpty && !isMobile) selects.first,
          // Сразу под микрофоном: это его настройка
          SettingsRow(
            title: 'Эхоподавление',
            about: 'Чтобы собеседник не слышал самого себя, когда вы говорите без наушников. Если с ним вас перестают слышать, выключите. Применится к следующему звонку',
            trailing: SettingsSwitch(key: const ValueKey('call-echo'), value: local.echo, label: 'Эхоподавление', onChanged: (v) => setState(() => local.echo = v)),
          ),
          if (!isMobile) ...selects.skip(1),
          SettingsRow(
            title: 'Проверка устройств',
            about: 'Камера, микрофон и динамик — до звонка',
            trailing: SettingsButton('Проверить', key: const ValueKey('device-check'), small: true,
                onTap: calls.call != null ? null : () => unawaited(deviceCheckDialog(context).then((_) => mounted ? setState(() {}) : null))),
          ),
        ]),
        const SizedBox(height: 18),
      ],
      if (local != null) ...[
        _group('Связь', [
          SettingsRow(
            title: 'Идти по UDP',
            about:
                'Запасной вариант. По умолчанию звонок идёт через TCP (TURN по TLS): на Wi-Fi это не даёт пакетам теряться и видео не рассыпается. Включите, если TCP не соединяется или нужна минимальная задержка на хорошей сети. Применится к следующему звонку',
            trailing: SettingsSwitch(value: local.udp, label: 'Идти по UDP', onChanged: (v) => setState(() => local.udp = v)),
          ),
        ]),
        const SizedBox(height: 18),
      ],
      _group('С других серверов', [
        pref('fed', 'Принимать звонки с других серверов', 'Выключите, чтобы вам могли звонить только люди с вашего сервера', value: on('fed') && enabled, disabled: !enabled),
      ]),
    ]);
  }
}
