// «Внешний вид»: слева карточки настроек, справа всегда на виду образец — переписка или список чатов
// с выбранным переходом к темам. В узком окне образец встаёт под настройками.
import '../mobile/appearance_ios.dart';
import '../../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/appearance.dart';
import '../chat_states.dart';
import '../design/controls.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import 'kit.dart';
import 'topics_preview.dart';

enum _Preview { chat, list }

/// Ширина колонки образца и ширина, с которой он встаёт справа: в окне 1100 точек разделу достаётся 694.
const _previewWidth = 300.0, _wide = 672.0;

/// Всё, что настраивается здесь, — к значениям нового клиента.
void resetAppearance() => appearance.change(
    theme: ThemeChoice.system, accent: 'teal', textSize: 'medium', scale: 100, pattern: '', patternLevel: 2, topicsMotion: TopicsMotion.slide);

class AppearancePane extends StatefulWidget {
  const AppearancePane({super.key});

  @override
  State<AppearancePane> createState() => _AppearancePaneState();
}

class _AppearancePaneState extends State<AppearancePane> {
  var _preview = _Preview.chat;
  final _previewKey = GlobalKey();
  var _narrow = false;

  @override
  Widget build(BuildContext context) {
    // Телефон: свой вид и свой образец
    if (isMobile) return const AppearanceIos();
    final t = Tokens.of(context);
    return LayoutBuilder(builder: (context, box) {
      final controls = _controls(t);
      final preview = _previewColumn(t);
      final bounded = box.maxHeight.isFinite;
      _narrow = !bounded || box.maxWidth < _wide;
      if (!_narrow) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 28),
              child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: controls)),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: _previewWidth + 16, child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 28), child: preview)),
        ]);
      }
      final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [controls, const SizedBox(height: 16), preview]);
      return bounded ? SingleChildScrollView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 28), child: column) : column;
    });
  }

  // Что менять в образце: щелчок по настройке переписки или списка открывает нужный
  void _show(_Preview value, {bool reveal = false}) {
    setState(() => _preview = value);
    if (!reveal || !_narrow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _previewKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  Widget _previewColumn(Tokens t) => Column(key: _previewKey, crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Segmented<_Preview>(value: _preview, onChanged: _show, itemWidth: 130, items: [
              (_Preview.chat, segmentLabel('Переписка'), null),
              (_Preview.list, segmentLabel('Список чатов'), null),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        if (_preview == _Preview.chat) const _Sample() else TopicsPreview(key: ValueKey(appearance.topicsMotion)),
      ]);

  Widget _card(Tokens t, String title, List<Widget> children, {String? about}) => DecoratedBox(
        decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: uiText(15, 700, t.text, line: 20), textScaler: TextScaler.noScaling),
            if (about != null) ...[const SizedBox(height: 4), Text(about, style: uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling)],
            for (final child in children) ...[const SizedBox(height: 14), child],
          ]),
        ),
      );

  // Название слева, управление справа; не помещаются рядом — в две строки
  Widget _line(Tokens t, String title, Widget control) => SizedBox(
        width: double.infinity,
        child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 8, children: [
          Text(title, style: uiText(13.5, 600, t.text, line: 18), textScaler: TextScaler.noScaling),
          // Совсем узкая карточка переключатель ужимает, а не обрезает
          FittedBox(fit: BoxFit.scaleDown, child: control),
        ]),
      );

  Widget _controls(Tokens t) {
    final a = appearance;
    Widget Function(Color) size(double aa, String label) => (color) => Row(mainAxisSize: MainAxisSize.min, children: [
          Text('Aa', style: uiText(aa, 600, color, line: 18), textScaler: TextScaler.noScaling),
          const SizedBox(width: 6),
          Text(label, style: uiText(12.5, 600, color, line: 16), textScaler: TextScaler.noScaling),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _card(t, 'Тема и цвет', [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, choice) in ThemeChoice.values.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: _theme(t, choice)),
          ],
        ]),
        _accentLine(t),
      ]),
      const SizedBox(height: 14),
      _card(t, 'Текст и масштаб', [
        _line(
          t,
          'Размер текста',
          Segmented<String>(
              value: a.textSize,
              itemWidth: 90,
              onChanged: (v) {
                _show(_Preview.chat);
                a.change(textSize: v);
              },
              items: [
                ('small', size(12, 'Мелкий'), null),
                ('medium', size(14, 'Обычный'), null),
                ('large', size(17, 'Крупный'), null),
              ]),
        ),
          _line(t, 'Масштаб окна',
              Segmented<int>(value: a.scale, itemWidth: 90, onChanged: (v) => a.change(scale: v), items: [for (final v in const [80, 90, 100]) (v, segmentLabel('$v%'), null)])),
      ]),
      const SizedBox(height: 14),
      _card(t, 'Узор переписки', [
        LayoutBuilder(builder: (context, box) {
          final width = (box.maxWidth - 20) / 3;
          return Wrap(spacing: 10, runSpacing: 10, children: [for (final entry in chatPatterns.entries) _tile(t, entry.key, entry.value, width)]);
        }),
        _line(
          t,
          'Заметность',
          Segmented<int>(
              value: a.patternLevel,
              itemWidth: 90,
              enabled: a.pattern.isNotEmpty,
              onChanged: (v) {
                _show(_Preview.chat);
                a.change(patternLevel: v);
              },
              items: [
                (1, segmentLabel('Едва'), 'Едва заметный узор'),
                (2, segmentLabel('Заметно'), null),
                (3, segmentLabel('Ярко'), null),
              ]),
        ),
      ]),
      const SizedBox(height: 14),
      _card(t, 'Открытие тем в комнате', about: 'Как список чатов переходит к темам. Выбранный вариант показан в образце.', [
        LayoutBuilder(builder: (context, box) {
          final columns = box.maxWidth >= 300 ? 2 : 1;
          final width = (box.maxWidth - 10 * (columns - 1)) / columns;
          return Wrap(spacing: 10, runSpacing: 10, children: [for (final motion in TopicsMotion.values) _motion(t, motion, width)]);
        }),
      ]),
    ]);
  }

  // Карточка темы: маленькое окно в этих цветах
  Widget _theme(Tokens t, ThemeChoice choice) {
    final on = appearance.theme == choice;
    final window = switch (choice) {
      ThemeChoice.light => _MiniWindow(Tokens.withAccent(false, appearance.accent)),
      ThemeChoice.navy => _MiniWindow(Tokens.withAccent(true, appearance.accent)),
      // «Как в системе» — пополам по диагонали
      ThemeChoice.system => Stack(fit: StackFit.expand, children: [
          _MiniWindow(Tokens.withAccent(false, appearance.accent)),
          ClipPath(clipper: const _Diagonal(), child: _MiniWindow(Tokens.withAccent(true, appearance.accent))),
        ]),
    };
    final label = choice == ThemeChoice.system ? 'Как в системе' : choice.label;
    return _Choice(
      key: ValueKey('theme-${choice.name}'),
      padding: 4,
      on: on,
      label: label,
      onTap: () => appearance.change(theme: choice),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SizedBox(height: 72, child: ClipRRect(borderRadius: BorderRadius.circular(9), child: window)),
        const SizedBox(height: 8),
        Text(label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12.5, 600, on ? t.text : t.text2, line: 16), textScaler: TextScaler.noScaling),
      ]),
    );
  }

  Widget _accentLine(Tokens t) => SizedBox(
        width: double.infinity,
        child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 8, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Цвет акцента', style: uiText(13.5, 600, t.text, line: 18), textScaler: TextScaler.noScaling),
            Text(accents[appearance.accent]!.name, style: uiText(12, 400, t.text2, line: 16), textScaler: TextScaler.noScaling),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, entry) in accents.entries.indexed)
              Padding(padding: EdgeInsets.only(left: i == 0 ? 0 : 8), child: _accent(t, entry.key)),
          ]),
        ]),
      );

  Widget _accent(Tokens t, String id) {
    final accent = accents[id]!;
    final color = Color(t.dark ? accent.dark : accent.light);
    final on = appearance.accent == id;
    return Hover(
      key: ValueKey('accent-$id'),
      onTap: () => appearance.change(accent: id),
      builder: (context, hovered) => Semantics(
        label: accent.name,
        button: true,
        selected: on,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 42,
          height: 42,
          padding: EdgeInsets.all(hovered && !on ? 4 : 5),
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? color : color.withValues(alpha: 0), width: 2)),
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: on ? const Center(child: Ic(AppIcon.check, size: 15, color: Colors.white)) : null,
          ),
        ),
      ),
    );
  }

  // Плитка выбора: сам узор служит образцом
  Widget _tile(Tokens t, String id, String name, double width) {
    final on = appearance.pattern == id;
    return SizedBox(
      width: width,
      child: Hover(
        key: ValueKey('pattern-$id'),
        onTap: () {
          _show(_Preview.chat);
          appearance.change(pattern: id);
        },
        builder: (context, hovered) => Container(
          height: 84,
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: on ? Border.all(color: t.accentInk, width: 2) : null),
          decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
          child: Stack(children: [
            Positioned.fill(
              child: id.isEmpty ? Align(alignment: const Alignment(0, -.25), child: Ic(AppIcon.ban, size: 20, color: t.muted)) : ClipRect(child: _Swatch(id: id)),
            ),
            Positioned(
              left: 6,
              bottom: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(color: cardColor(t), borderRadius: BorderRadius.circular(8)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Text(name, style: uiText(12, 600, on ? t.accentInk : t.text, line: 15), textScaler: TextScaler.noScaling),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // Карточка перехода: схема, название и что происходит
  Widget _motion(Tokens t, TopicsMotion motion, double width) {
    final on = appearance.topicsMotion == motion;
    return SizedBox(
      width: width,
      child: _Choice(
        key: ValueKey('topics-${motion.name}'),
        on: on,
        label: motion.label,
        onTap: () {
          appearance.change(topicsMotion: motion);
          _show(_Preview.list, reveal: true);
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: 76, child: _Scheme(motion)),
          const SizedBox(height: 8),
          SizedBox(
            height: 20,
            child: Row(children: [
              Expanded(child: Text(motion.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(13.5, 700, t.text, line: 18), textScaler: TextScaler.noScaling)),
              if (motion == TopicsMotion.slide)
                DecoratedBox(
                  decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(7)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    child: Text('по умолчанию', style: uiText(10.5, 600, t.accentInk, line: 14), textScaler: TextScaler.noScaling),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 4),
          SizedBox(height: 48, child: Text(motion.about, maxLines: 3, overflow: TextOverflow.ellipsis, style: uiText(12, 400, t.text2, line: 16), textScaler: TextScaler.noScaling)),
        ]),
      ),
    );
  }
}

/// Выбираемая карточка с рамкой акцента.
class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.on, required this.label, required this.onTap, required this.child, this.padding = 6});

  final bool on;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Semantics(
        label: label,
        button: true,
        selected: on,
        child: AnimatedContainer(
          duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 200),
          padding: EdgeInsets.all(padding),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: hovered && !on ? t.hover : t.hover.withValues(alpha: 0),
            border: Border.all(color: on ? t.accentInk : t.accentInk.withValues(alpha: 0), width: 2),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Окно в миниатюре: боковая панель, строки и два пузыря.
class _MiniWindow extends StatelessWidget {
  const _MiniWindow(this.t);

  final Tokens t;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        Widget bar(double left, double top, double width, double height, Color color) => Positioned(
            left: left, top: top, width: width, height: height, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2.4))));
        final line = t.text.withValues(alpha: .18);
        return ColoredBox(
          color: t.chatBg,
          child: Stack(children: [
            Positioned(left: 0, top: 0, bottom: 0, width: w * .36, child: ColoredBox(color: t.sideBg)),
            for (final (i, width) in const [.24, .24, .18].indexed) bar(w * .06, 12.0 + 14 * i, w * width, 6, line),
            bar(w * .43, 16, w * .34, 14, t.bubbleBg),
            bar(w * .63, 40, w * .30, 14, t.accentFill),
          ]),
        );
      });
}

/// Правая нижняя часть по диагонали.
class _Diagonal extends CustomClipper<Path> {
  const _Diagonal();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(size.width * .38, size.height)
    ..close();

  @override
  bool shouldReclip(_Diagonal old) => false;
}

/// Схема перехода из прямоугольников.
class _Scheme extends StatelessWidget {
  const _Scheme(this.motion);

  final TopicsMotion motion;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final muted = t.muted, accent = t.accent;
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: ColoredBox(
        color: t.surf2,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          final parts = <Widget>[];
          void block(double left, double top, double width, double height, Color color, [double radius = 3]) => parts.add(Positioned(
              left: left, top: top, width: width, height: height, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius)))));
          void row(double left, double top, double width, Color color, [double alpha = 1]) {
            block(left, top, 12, 12, color.withValues(alpha: color.a * alpha), 6);
            block(left + 17, top + 3, width, 5, muted.withValues(alpha: muted.a * alpha));
          }

          switch (motion) {
            case TopicsMotion.slide:
              for (final y in const [10.0, 30.0, 50.0]) {
                row(w * .05, y, w * .22, muted, .45);
              }
              block(w * .38, 0, w * .62, 76, t.sideBg, 0);
              for (final y in const [10.0, 30.0, 50.0]) {
                row(w * .45, y, w * .30, accent);
              }
            case TopicsMotion.cascade:
              row(w * .08, 10, w * .46, accent);
              row(w * .12, 30, w * .46, accent, .6);
              row(w * .16, 50, w * .46, accent, .25);
            case TopicsMotion.unfold:
              row(w * .06, 6, w * .44, muted);
              block(4, 22, w - 8, 18, t.sel, 6);
              row(w * .06, 25, w * .44, accent);
              row(w * .18, 43, w * .34, accent, .7);
              row(w * .18, 59, w * .34, accent, .7);
            case TopicsMotion.column:
              block(40, 0, w - 40, 76, t.sideBg, 0);
              for (final (i, y) in const [8.0, 28.0, 48.0].indexed) {
                block(12, y, 14, 14, i == 1 ? accent : muted, i == 1 ? 5 : 7);
                block(50, y + 2, 6, 6, accent, 2);
                block(62, y + 2, w * .42, 5, t.text2);
                block(62, y + 11, w * .30, 4, muted);
              }
          }
          return Stack(children: parts);
        }),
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
