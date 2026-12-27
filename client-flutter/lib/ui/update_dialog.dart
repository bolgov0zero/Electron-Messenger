// Окна обновления: «Доступно обновление» (#modal-update) и «Дистанционное обновление» (#modal-force-update).
import 'package:material_ui/material_ui.dart';

import '../core/update.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'dialogs.dart';
import 'settings/kit.dart';

Widget _bar(Tokens t, int percent) => ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: Color.lerp(t.sideBg, t.text, .12)!),
          AnimatedFractionallySizedBox(
            duration: const Duration(milliseconds: 300),
            alignment: Alignment.centerLeft,
            widthFactor: percent.clamp(0, 100) / 100,
            child: DecoratedBox(decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(4))),
          ),
        ]),
      ),
    );

Widget _icon(Tokens t, double size, double radius) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(radius)),
      child: Ic(AppIcon.csUpdate, size: size / 2, color: t.accentInk),
    );

Text _text(String text, TextStyle style, {TextAlign? align}) => Text(text, style: style, textAlign: align, textScaler: TextScaler.noScaling);

Future<void> updateDialog(BuildContext context, Updater updater) => showModal(context, (context) {
      final t = Tokens.of(context);
      return ListenableBuilder(
        listenable: updater,
        builder: (context, _) {
          final release = updater.available;
          final progress = updater.progress;
          final error = updater.error;
          // Во время загрузки и установки вторую не начать
          final running = progress != null && error == null;
          return Container(
            width: 440,
            padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
            decoration: modalCard(t),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                _icon(t, 44, 14),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _text('Доступно обновление', uiText(15, 700, t.text, line: 22)),
                    _text(release == null ? '' : 'v${release.version}', uiText(12, 500, t.text2, line: 16)),
                  ]),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 17, right: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _text('ЧТО НОВОГО', uiText(11, 700, t.muted, line: 14).copyWith(letterSpacing: .88)),
                  const SizedBox(height: 9),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(16)),
                    child: SingleChildScrollView(child: _text(release == null || release.notes.isEmpty ? 'Нет описания' : release.notes, uiText(13, 400, t.text2, line: 20))),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 12),
                    _bar(t, progress),
                    const SizedBox(height: 7),
                    _text(error != null ? 'Ошибка: $error' : (progress == 0 ? 'Загрузка…' : 'Загрузка $progress%'),
                        uiText(12, 400, t.text2, line: 16).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  ],
                ]),
              ),
              const SizedBox(height: 21),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                SettingsButton(progress == null ? 'Пропустить' : 'Закрыть', onTap: () {
                  if (progress == null) updater.skip();
                  Navigator.of(context).pop();
                }),
                const SizedBox(width: 8),
                IgnorePointer(
                  ignoring: running || release == null,
                  child: Opacity(
                    opacity: running || release == null ? .6 : 1,
                    child: SettingsButton('Обновить и перезапустить', icon: AppIcon.csUpdate, kind: ButtonKind.solid, onTap: updater.install),
                  ),
                ),
              ]),
            ]),
          );
        },
      );
    });

/// Окно не закрывается, пока идёт установка; после ошибки — щелчком мимо.
Future<void> forcedUpdateDialog(BuildContext context, Updater updater) => showGeneralDialog<void>(
      context: context,
      barrierColor: Tokens.of(context).dark ? const Color(0x80000000) : const Color(0x52281C10),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => ListenableBuilder(
        listenable: updater,
        builder: (context, _) {
          final t = Tokens.of(context);
          return PopScope(
            canPop: updater.forcedFailed,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: updater.forcedFailed ? () => Navigator.of(context).pop() : null,
              child: Center(
                child: Material(
                  type: MaterialType.transparency,
                  child: Container(
                    width: 360,
                    padding: const EdgeInsets.fromLTRB(28, 30, 28, 27),
                    decoration: modalCard(t),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Center(child: _icon(t, 56, 16)),
                      const SizedBox(height: 14),
                      _text('Дистанционное обновление', uiText(16, 700, t.text, line: 22), align: TextAlign.center),
                      const SizedBox(height: 4),
                      _text(updater.forcedText, uiText(13, 400, t.text2, line: 18), align: TextAlign.center),
                      const SizedBox(height: 17),
                      _bar(t, updater.forcedPercent),
                      const SizedBox(height: 8),
                      _text('${updater.forcedPercent}%', uiText(12, 400, t.text2, line: 16), align: TextAlign.center),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      transitionBuilder: (context, animation, _, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: const Cubic(.22, 1, .36, 1)), child: child),
    );
