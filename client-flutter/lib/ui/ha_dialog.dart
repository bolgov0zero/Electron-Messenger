// «Высокая доступность» (#modal-ha): выбор диска, на котором живут ключ входа и оформление.
import 'package:material_ui/material_ui.dart';

import '../core/ha.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'settings/kit.dart';

const haShield = AppIcon('<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"/>');
const _net = AppIcon('<path d="M12 20h.01"/><path d="M2 8.82a15 15 0 0 1 20 0"/><path d="M5 12.859a10 10 0 0 1 14 0"/><path d="M8.5 16.429a5 5 0 0 1 7 0"/>');
const _local = AppIcon('<line x1="22" x2="2" y1="12" y2="12"/><path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/><line x1="6" x2="6.01" y1="16" y2="16"/><line x1="10" x2="10.01" y1="16" y2="16"/>');
const _removable = AppIcon('<circle cx="10" cy="7" r="1"/><circle cx="4" cy="20" r="1"/><path d="M4.7 19.3 19 5"/><path d="m21 3-3 1 2 2Z"/><path d="M9.26 7.68 5 12l2 5"/><path d="m10 14 5 2 3.5-3.5"/><path d="m18 12 1-1 1 1-1 1Z"/>');
const _folder = AppIcon('<path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/>');
const _check = AppIcon('<path d="M20 6 9 17l-5-5"/>');
const _chevron = AppIcon('<path d="m6 9 6 6 6-6"/>');
const _cross = AppIcon('<path d="M18 6 6 18"/><path d="m6 6 12 12"/>');
const _disable = AppIcon('<circle cx="12" cy="12" r="10"/><path d="m15 9-6 6"/><path d="m9 9 6 6"/>');
const _apply = AppIcon('<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>');

AppIcon _driveIcon(String kind) => switch (kind) { 'network' => _net, 'local' => _local, 'removable' => _removable, _ => _folder };

Text _text(String text, TextStyle style, {bool clip = false}) =>
    Text(text, style: style, textScaler: TextScaler.noScaling, maxLines: clip ? 1 : null, overflow: clip ? TextOverflow.ellipsis : null);

Future<void> haDialog(BuildContext context, HaSetup setup) => showModal(context, (context) => _HaDialog(setup: setup));

class _HaDialog extends StatefulWidget {
  const _HaDialog({required this.setup});

  final HaSetup setup;

  @override
  State<_HaDialog> createState() => _HaDialogState();
}

class _HaDialogState extends State<_HaDialog> {
  late final _drives = widget.setup.drives();
  late var _selected = widget.setup.current;
  final _pop = OverlayPortalController();
  final _link = LayerLink();
  String? _error;

  Future<void> _save(String? letter) async {
    if (!await widget.setup.apply(letter) && mounted) setState(() => _error = 'Не удалось сохранить настройку');
  }

  Widget _round(Tokens t, double size, AppIcon icon, double glyph, {Color? background, Color? color}) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: background ?? t.sideBg, shape: BoxShape.circle),
        child: Ic(icon, size: glyph, color: color ?? t.text2),
      );

  Widget _option(Tokens t, Drive d) {
    final selected = d.letter == _selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          _pop.hide();
          setState(() => _selected = d.letter);
        },
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: selected ? t.accentSoft : null, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            _round(t, 28, _driveIcon(d.kind), 14, background: selected ? t.accentFill : cardColor(t), color: selected ? Colors.white : null),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _text('${d.letter}: — ${d.volume.isEmpty ? d.kindLabel : d.volume}', uiText(12.5, 600, t.text, line: 16), clip: true),
                _text('${d.letter}:\\Electron', uiText(10.5, 400, t.muted, line: 14), clip: true),
              ]),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              decoration: BoxDecoration(color: d.kind == 'network' ? t.accentSoft : cardColor(t), borderRadius: BorderRadius.circular(8)),
              child: _text(d.kindLabel, uiText(9.5, 700, d.kind == 'network' ? t.accentInk : t.text2, line: 16)),
            ),
            if (selected) ...[const SizedBox(width: 10), Ic(_check, size: 14, color: t.accentInk)],
          ]),
        ),
      ),
    );
  }

  Widget _picker(Tokens t) {
    final d = _drives.where((d) => d.letter == _selected).firstOrNull;
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _pop,
        overlayChildBuilder: (context) => Stack(children: [
          Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _pop.hide)),
          CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.bottomLeft,
            offset: const Offset(0, 6),
            child: Align(
              alignment: Alignment.topLeft,
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  width: 396,
                  constraints: const BoxConstraints(maxHeight: 230),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
                  child: _drives.isEmpty
                      ? Padding(padding: const EdgeInsets.all(14), child: Center(heightFactor: 1, child: _text('Дисков не найдено', uiText(11.5, 400, t.muted, line: 15))))
                      : SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final d in _drives) _option(t, d)])),
                ),
              ),
            ),
          ),
        ]),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => setState(_pop.toggle),
            child: Container(
              height: 44,
              padding: const EdgeInsets.only(left: 12, right: 10),
              decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                _round(t, 26, d == null ? _folder : _driveIcon(d.kind), 13),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _text(d != null ? '${d.letter}: — ${d.volume.isEmpty ? d.kindLabel : d.volume}' : (_drives.isEmpty ? 'Дисков не найдено' : 'Выберите диск'),
                        uiText(12.5, d == null ? 500 : 600, d == null ? t.muted : t.text, line: 16), clip: true),
                    if (d != null) _text(d.kindLabel, uiText(11, 400, t.muted, line: 14)),
                  ]),
                ),
                Ic(_chevron, size: 14, color: t.muted),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final current = widget.setup.current;
    return Container(
      width: 440,
      padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
      decoration: modalCard(t),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _round(t, 36, haShield, 22, background: t.accentSoft, color: t.accentInk),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _text('Высокая доступность', uiText(15, 700, t.text, line: 19)),
              const SizedBox(height: 1),
              _text('Вход на любом вашем компьютере без пароля', uiText(12, 400, t.text2, line: 16)),
            ]),
          ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(12)),
                child: Ic(_cross, size: 18, color: t.text2),
              ),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 15),
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: _text(
                'Настройки и ключ входа хранятся на выбранном диске в папке Electron\\ваше имя в Windows. На другом компьютере включите режим с тем же диском, и приложение само войдёт в вашу учётную запись. Пароль и токен на диск не попадают. В этом режиме в клиенте одна учётная запись.',
                uiText(13, 400, t.muted, line: 22)),
            ),
            if (current != null) ...[
              const SizedBox(height: 16),
              Container(
                height: 41,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  const Ic(_check, size: 15, color: Color(0xFF22C55E)),
                  const SizedBox(width: 5),
                  Text.rich(
                    TextSpan(style: uiText(13, 400, t.text, line: 17), children: [
                      const TextSpan(text: 'Активен · '),
                      TextSpan(text: '$current:\\Electron', style: const TextStyle(fontWeight: FontWeight.w700, fontVariations: [FontVariation('wght', 700)])),
                    ]),
                    textScaler: TextScaler.noScaling,
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 16),
            _text('ДИСК ДЛЯ ХРАНЕНИЯ ДАННЫХ', uiText(11, 700, t.muted, line: 14).copyWith(letterSpacing: .66)),
            const SizedBox(height: 8),
            _picker(t),
            const SizedBox(height: 8),
            Container(
              height: 33,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Ic(_folder, size: 13, color: t.muted),
                const SizedBox(width: 7),
                _text(_selected == null ? '…\\Electron' : '$_selected:\\Electron',
                    TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Consolas', 'DejaVu Sans Mono'], fontSize: 12.5, color: t.text)),
              ]),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: _text(_error!, uiText(12, 400, t.danger, line: 16))),
          ]),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Row(children: [
            if (current != null) SettingsButton('Отключить', icon: _disable, kind: ButtonKind.dangerFill, onTap: () => _save(null)),
            const Spacer(),
            SettingsButton('Отмена', onTap: () => Navigator.of(context).pop()),
            const SizedBox(width: 8),
            SettingsButton('Применить', icon: _apply, kind: ButtonKind.solid, onTap: () {
              if (_selected case final letter?) _save(letter);
            }),
          ]),
        ),
      ]),
    );
  }
}
