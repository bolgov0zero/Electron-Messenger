// «Внешний вид» (csPaneAppearance): тема и акцент, размер текста и масштаб, узор переписки и живой образец.
import 'package:material_ui/material_ui.dart';

import '../../core/appearance.dart';
import '../chat_states.dart';
import '../design/controls.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import 'kit.dart';

class AppearancePane extends StatelessWidget {
  const AppearancePane({super.key});

  Widget _row(Widget left, Widget right) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 12, 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(children: [Expanded(child: left), const SizedBox(width: 10), right]),
        ),
      );

  Widget _title(Tokens t, String text) => Text(text, style: uiText(13.5, 600, t.text, line: 18), textScaler: TextScaler.noScaling);

  Widget _group(Tokens t, String title, Widget card) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 5),
          child: Text(title.toUpperCase(), style: uiText(12, 700, t.muted, line: 16, spacing: .5), textScaler: TextScaler.noScaling),
        ),
        card,
      ]);

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final a = appearance;
    Widget Function(Color) aa(double size) => (color) => Text('Aa', style: uiText(size, 600, color, line: 18), textScaler: TextScaler.noScaling);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _group(
        t,
        'Тема и цвет',
        SettingsCard(children: [
          _row(
              _title(t, 'Тема'),
              Segmented<ThemeChoice>(value: a.theme, onChanged: (v) => a.change(theme: v), itemWidth: 124, items: [
                (ThemeChoice.system, segmentLabel('Система', AppIcon.monitor), null),
                (ThemeChoice.light, segmentLabel('Светлая', AppIcon.sun), null),
                (ThemeChoice.navy, segmentLabel('Тёмно-синяя', AppIcon.moonFill), null),
              ])),
          _row(
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              _title(t, 'Акцент'),
              Text(accents[a.accent]!.name, style: uiText(12, 400, t.text2, line: 16), textScaler: TextScaler.noScaling),
            ]),
            Row(mainAxisSize: MainAxisSize.min, children: [
              for (final entry in accents.entries)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Hover(
                    key: ValueKey('accent-${entry.key}'),
                    onTap: () => a.change(accent: entry.key),
                    builder: (context, hovered) => Semantics(
                      label: entry.value.name,
                      child: Container(
                        width: 30,
                        height: 30,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle, border: a.accent == entry.key ? Border.all(color: Color(t.dark ? entry.value.dark : entry.value.light), width: 2) : null),
                        child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Color(t.dark ? entry.value.dark : entry.value.light))),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      _group(
        t,
        'Текст и масштаб',
        SettingsCard(children: [
          _row(
              _title(t, 'Размер текста'),
              Segmented<String>(value: a.textSize, onChanged: (v) => a.change(textSize: v), items: [
                ('small', aa(12), 'Мелкий'),
                ('medium', aa(14), 'Обычный'),
                ('large', aa(17), 'Крупный'),
              ])),
          _row(
              _title(t, 'Масштаб'),
              Segmented<int>(value: a.scale, onChanged: (v) => a.change(scale: v), items: [for (final v in const [80, 90, 100]) (v, segmentLabel('$v%'), null)])),
        ]),
      ),
      const SizedBox(height: 10),
      _group(
        t,
        'Узор переписки',
        SettingsCard(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(builder: (context, box) {
              final width = (box.maxWidth - 16) / 3;
              return Wrap(spacing: 8, runSpacing: 8, children: [for (final entry in chatPatterns.entries) _tile(t, entry.key, entry.value, width)]);
            }),
          ),
          _row(
              _title(t, 'Заметность'),
              Segmented<int>(value: a.patternLevel, enabled: a.pattern.isNotEmpty, onChanged: (v) => a.change(patternLevel: v), items: [
                (1, segmentLabel('Едва'), 'Едва заметный узор'),
                (2, segmentLabel('Заметно'), null),
                (3, segmentLabel('Ярко'), null),
              ])),
        ]),
      ),
      const SizedBox(height: 20),
      const _Sample(),
    ]);
  }

  // Плитка выбора: сам узор служит образцом
  Widget _tile(Tokens t, String id, String name, double width) {
    final on = appearance.pattern == id;
    return Hover(
      key: ValueKey('pattern-$id'),
      onTap: () => appearance.change(pattern: id),
      builder: (context, hovered) => Container(
        width: width,
        height: 68,
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: on ? Border.all(color: t.accentInk, width: 2) : null),
        decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(10)),
        child: Stack(children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 45,
            child: id.isEmpty
                ? Center(child: Ic(AppIcon.ban, size: 18, color: t.muted))
                : ClipRect(child: _Swatch(id: id)),
          ),
          Positioned(left: 8, bottom: 5, child: Text(name, style: uiText(12, 600, on ? t.accentInk : t.text2, line: 15), textScaler: TextScaler.noScaling)),
        ]),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.id});

  final String id;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Image.asset('assets/patterns/$id.png',
        scale: 960 / 340, repeat: ImageRepeat.repeat, alignment: Alignment.topLeft, fit: BoxFit.none, color: t.text.withValues(alpha: .35), colorBlendMode: BlendMode.srcIn);
  }
}

/// Образец переписки: так выглядят выбранные тема, цвет, узор и размер текста.
class _Sample extends StatelessWidget {
  const _Sample();

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final f = appearance.textFactor;
    final text = uiText(14.5 * f, 400, t.text, line: 20.3 * f);
    Widget icon(AppIcon i) => SizedBox(width: 32, height: 32, child: Center(child: Ic(i, size: 17, color: t.text2)));
    Widget message(bool mine, String body, String time, {String? who, bool ticks = false}) => Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 500),
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 5),
            decoration: BoxDecoration(
              color: mine ? t.accentFill : t.bubbleBg,
              borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(12), topRight: const Radius.circular(12), bottomLeft: Radius.circular(mine ? 12 : 5), bottomRight: Radius.circular(mine ? 5 : 12)),
              boxShadow: t.bubbleShadow,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (who != null) Text(who, style: uiText(12.2 * f, 700, t.accentInk, line: 16 * f), textScaler: TextScaler.noScaling),
              Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Flexible(child: Text(body, style: text.copyWith(color: mine ? Colors.white : t.text), textScaler: TextScaler.noScaling)),
                const SizedBox(width: 10),
                Text(time, style: uiText(12, 400, (mine ? Colors.white : t.text).withValues(alpha: .7), line: 16), textScaler: TextScaler.noScaling),
                if (ticks) ...[const SizedBox(width: 3), const Ic(AppIcon.tickDouble, size: 13, height: 6.5, color: Colors.white)],
              ]),
            ]),
          ),
        );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: t.chatBg, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 56,
          color: t.sideBg,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: t.accentSoft, shape: BoxShape.circle),
              child: Center(child: Text('МИ', style: uiText(13, 700, t.accentInk, line: 17), textScaler: TextScaler.noScaling)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Мария Иванова', style: uiText(14, 700, t.text, line: 18), textScaler: TextScaler.noScaling),
                Text('в сети', style: uiText(12, 400, t.accentInk, line: 15), textScaler: TextScaler.noScaling),
              ]),
            ),
            icon(AppIcon.search),
            const SizedBox(width: 10),
            icon(AppIcon.phone),
          ]),
        ),
        Stack(children: [
          if (appearance.pattern.isNotEmpty) const Positioned.fill(child: ClipRect(child: ChatPattern())),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  decoration: BoxDecoration(color: t.chip, borderRadius: BorderRadius.circular(8)),
                  child: Text('Сегодня', style: uiText(12, 600, t.text2, line: 16), textScaler: TextScaler.noScaling),
                ),
              ),
              message(false, 'Созвон переносим на 15:30', '14:18', who: 'Мария'),
              message(true, 'Отлично, успеваю', '14:19', ticks: true),
              message(false, 'Тогда в 15:30 в переговорке на втором этаже', '14:20', who: 'Мария'),
              message(true, 'Договорились, скину повестку заранее', '14:21'),
            ]),
          ),
        ]),
        Container(
          height: 58,
          color: t.sideBg,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            icon(AppIcon.paperclip),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 38,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                child: Text('Сообщение', style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: t.accentFill, borderRadius: BorderRadius.circular(12)),
              child: const Center(child: Ic(AppIcon.send, size: 17, color: Colors.white)),
            ),
          ]),
        ),
      ]),
    );
  }
}
