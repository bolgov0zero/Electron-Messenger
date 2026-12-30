// «Внешний вид» на iPhone: сверху живой образец — экран самого приложения из тех же элементов
// (стеклянная шапка, поле ввода, панель вкладок), под ним настройки группами, как в «Экране и яркости» iOS.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSlider;
import 'package:material_ui/material_ui.dart';

import '../../core/appearance.dart';
import '../chat_row.dart' show UnreadBadge;
import '../chat_states.dart' show ChatPattern;
import '../design/avatar.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../settings/kit.dart';
import 'glass.dart';
import 'ios.dart';
import 'tab_bar.dart';

class AppearanceIos extends StatefulWidget {
  const AppearanceIos({super.key});

  @override
  State<AppearanceIos> createState() => _AppearanceIosState();
}

enum _Screen { chat, list }

const _sizes = [('small', 'Мелкий'), ('medium', 'Обычный'), ('large', 'Крупный')];

class _AppearanceIosState extends State<AppearanceIos> {
  var _screen = _Screen.chat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: appearance, builder: (context, _) => _page(context));

  Widget _page(BuildContext context) {
    final t = Tokens.of(context);
    final a = appearance;
    final safe = MediaQuery.paddingOf(context);
    final sizeAt = _sizes.indexWhere((e) => e.$1 == a.textSize).clamp(0, 2);
    Widget section(String title, Widget child, {String? hint}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        GroupTitle(title),
        child,
        if (hint != null) ...[const SizedBox(height: 8), SettingsHint(hint)],
      ],
    );
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: EdgeInsets.fromLTRB(16, safe.top + 8, 16, safe.bottom + 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Segments<_Screen>(items: const [(_Screen.chat, 'Переписка'), (_Screen.list, 'Список чатов')], value: _screen, onChanged: (v) => setState(() => _screen = v)),
          const SizedBox(height: 14),
          _Phone(screen: _screen),
          section(
            'Тема',
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final choice in ThemeChoice.values) Expanded(child: _theme(t, choice))],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [for (final id in accents.keys) _accent(t, id)]),
                ),
              ],
            ),
            hint: 'Цвет акцента: ${accents[a.accent]!.name.toLowerCase()}.',
          ),
          section(
            'Размер текста',
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Text('А', style: uiText(13, 500, t.text, line: 18), textScaler: TextScaler.noScaling),
                      const SizedBox(width: 12),
                      Expanded(
                        child: CupertinoSlider(
                          value: sizeAt.toDouble(),
                          max: 2,
                          divisions: 2,
                          activeColor: t.accentFill,
                          onChanged: (v) {
                            final next = _sizes[v.round()].$1;
                            if (next == a.textSize) return;
                            tick();
                            setState(() => _screen = _Screen.chat);
                            a.change(textSize: next);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text('А', style: uiText(22, 500, t.text, line: 28), textScaler: TextScaler.noScaling),
                    ],
                  ),
                ),
              ],
            ),
            hint: '${_sizes[sizeAt].$2} текст сообщений.',
          ),
          section(
            'Узор переписки',
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final width = (box.maxWidth - 20) / 3;
                      return Wrap(spacing: 10, runSpacing: 10, children: [for (final entry in chatPatterns.entries) _pattern(t, entry.key, entry.value, width)]);
                    },
                  ),
                ),
                if (a.pattern.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Segments<int>(
                      items: const [(1, 'Едва'), (2, 'Заметно'), (3, 'Ярко')],
                      value: a.patternLevel,
                      onChanged: (v) {
                        setState(() => _screen = _Screen.chat);
                        a.change(patternLevel: v);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Тема — маленький телефон в этих цветах, под ним название и кружок выбора
  Widget _theme(Tokens t, ThemeChoice choice) {
    final on = appearance.theme == choice;
    final light = Tokens.withAccent(false, appearance.accent), dark = Tokens.withAccent(true, appearance.accent);
    final picture = switch (choice) {
      ThemeChoice.light => _MiniPhone(light),
      ThemeChoice.navy => _MiniPhone(dark),
      ThemeChoice.system => Stack(
        fit: StackFit.expand,
        children: [
          _MiniPhone(light),
          ClipPath(clipper: const _Half(), child: _MiniPhone(dark)),
        ],
      ),
    };
    return Semantics(
      button: true,
      selected: on,
      child: Press(
        dim: true,
        onTap: () {
          tick();
          appearance.change(theme: choice);
        },
        child: Column(
          children: [
            SizedBox(
              width: 70,
              height: 128,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.text.withValues(alpha: .16)),
                ),
                child: picture,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              choice == ThemeChoice.system ? 'Система' : (choice == ThemeChoice.navy ? 'Тёмная' : 'Светлая'),
              style: uiText(15, 400, t.text, line: 20),
              textScaler: TextScaler.noScaling,
            ),
            const SizedBox(height: 8),
            CheckCircle(on),
          ],
        ),
      ),
    );
  }

  Widget _accent(Tokens t, String id) {
    final accent = accents[id]!;
    final color = Color(t.dark ? accent.dark : accent.light);
    final on = appearance.accent == id;
    return Semantics(
      label: accent.name,
      button: true,
      selected: on,
      child: Press(
        dim: true,
        onTap: () {
          tick();
          appearance.change(accent: id);
        },
        child: Container(
          width: 44,
          height: 44,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: on ? color : color.withValues(alpha: 0), width: 2.5),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
        ),
      ),
    );
  }

  Widget _pattern(Tokens t, String id, String name, double width) {
    final on = appearance.pattern == id;
    return Press(
      dim: true,
      onTap: () {
        tick();
        setState(() => _screen = _Screen.chat);
        appearance.change(pattern: id);
      },
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            Container(
              width: width,
              height: width,
              clipBehavior: Clip.antiAlias,
              decoration: ShapeDecoration(
                color: t.chatBg,
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(20)),
              ),
              foregroundDecoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: on ? t.accentInk : t.text.withValues(alpha: .1), width: on ? 2.5 : 1),
                ),
              ),
              child: id.isEmpty
                  ? Center(child: Ic(AppIcon.ban, size: 24, color: t.muted))
                  : Image.asset(
                      'assets/patterns/$id.png',
                      scale: 960 / 340,
                      repeat: ImageRepeat.repeat,
                      alignment: Alignment.topLeft,
                      fit: BoxFit.none,
                      color: t.text.withValues(alpha: .35),
                      colorBlendMode: BlendMode.srcIn,
                    ),
            ),
            const SizedBox(height: 6),
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(13, on ? 600 : 400, on ? t.accentInk : t.text, line: 17), textScaler: TextScaler.noScaling),
          ],
        ),
      ),
    );
  }
}

/// Правая нижняя часть по диагонали («Как в системе»).
class _Half extends CustomClipper<Path> {
  const _Half();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_Half old) => false;
}

/// Телефон в миниатюре: заголовок, поиск, строки и панель вкладок.
class _MiniPhone extends StatelessWidget {
  const _MiniPhone(this.t);

  final Tokens t;

  @override
  Widget build(BuildContext context) {
    Widget bar(double width, double height, Color color) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2)),
    );
    final ink = t.text.withValues(alpha: .7), soft = t.text.withValues(alpha: .14);
    return ColoredBox(
      color: t.sideBg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 7, 7, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(alignment: Alignment.topCenter, child: bar(20, 6, const Color(0xFF000000))),
            const SizedBox(height: 8),
            bar(26, 6, ink),
            const SizedBox(height: 5),
            bar(double.infinity, 8, soft),
            for (var i = 0; i < 3; i++) ...[
              const SizedBox(height: 7),
              Row(
                children: [
                  bar(12, 12, t.accentFill.withValues(alpha: i == 1 ? .5 : .9)),
                  const SizedBox(width: 4),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(i == 1 ? 22 : 30, 3, ink), const SizedBox(height: 3), bar(36, 3, soft)]),
                ],
              ),
            ],
            const Spacer(),
            Center(
              child: Container(
                width: 44,
                height: 12,
                decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(6)),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [bar(5, 5, t.accentInk), bar(5, 5, ink), bar(5, 5, ink)]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Образец в натуральную величину: те же стеклянные элементы, что и в приложении.
class _Phone extends StatelessWidget {
  const _Phone({required this.screen});

  final _Screen screen;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final shape = BorderRadius.circular(40);
    return IgnorePointer(
      child: Container(
        height: 470,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: screen == _Screen.chat ? t.chatBg : t.sideBg, borderRadius: shape),
        foregroundDecoration: BoxDecoration(
          borderRadius: shape,
          border: Border.all(color: t.text.withValues(alpha: .14)),
        ),
        child: screen == _Screen.chat ? _chat(t) : _list(t),
      ),
    );
  }

  Widget _round(Tokens t, AppIcon icon, {double size = 22}) => Glass(
    child: SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Ic(icon, size: size, color: t.text),
      ),
    ),
  );

  Widget _chat(Tokens t) {
    final f = appearance.textFactor;
    final text = uiText(14.5 * f, 400, t.text, line: 20.3 * f);
    Widget bubble(bool mine, String body, String time) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 270),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 6),
        decoration: BoxDecoration(
          color: mine ? t.accentFill : t.bubbleBg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(mine ? 18 : 5),
            bottomRight: Radius.circular(mine ? 5 : 18),
          ),
          boxShadow: mine ? null : t.bubbleShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                body,
                style: text.copyWith(color: mine ? Colors.white : t.text),
                textScaler: TextScaler.noScaling,
              ),
            ),
            const SizedBox(width: 8),
            Text(time, style: uiText(12, 400, (mine ? Colors.white : t.text).withValues(alpha: .65), line: 16), textScaler: TextScaler.noScaling),
            if (mine) ...[const SizedBox(width: 3), const Ic(AppIcon.tickDouble, size: 13, height: 6.5, color: Colors.white)],
          ],
        ),
      ),
    );
    return Stack(
      children: [
        if (appearance.pattern.isNotEmpty) const Positioned.fill(child: ChatPattern()),
        Positioned(
          left: 10,
          right: 10,
          bottom: 68,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                  decoration: BoxDecoration(color: t.chip, borderRadius: BorderRadius.circular(99)),
                  child: Text('Сегодня', style: uiText(12, 600, t.text2, line: 17), textScaler: TextScaler.noScaling),
                ),
              ),
              const SizedBox(height: 4),
              bubble(false, 'Созвон переносим на 15:30', '14:18'),
              bubble(true, 'Отлично, успеваю', '14:19'),
              bubble(false, 'Тогда в переговорке на втором этаже', '14:20'),
              bubble(true, 'Договорились, скину повестку', '14:21'),
            ],
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: Row(
            children: [
              _round(t, AppIcon.back, size: 25),
              Expanded(
                child: Center(
                  child: Glass(
                    child: SizedBox(
                      height: 44,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Мария Иванова', style: uiText(16, 600, t.text, line: 20), textScaler: TextScaler.noScaling),
                            Text('в сети', style: uiText(12, 400, t.accentInk, line: 15), textScaler: TextScaler.noScaling),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _round(t, AppIcon.phone, size: 21),
            ],
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Row(
            children: [
              _round(t, AppIcon.attach, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Glass(
                  child: SizedBox(
                    height: 44,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text('Сообщение…', style: uiText(17, 400, t.muted, line: 22), textScaler: TextScaler.noScaling),
                          ),
                          Ic(AppIcon.smile, size: 19, color: t.text2),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _round(t, AppIcon.mic, size: 21),
            ],
          ),
        ),
      ],
    );
  }

  Widget _list(Tokens t) {
    Widget row(String letters, String color, String name, String last, String time, {int unread = 0}) => SizedBox(
      height: 72,
      child: Row(
        children: [
          const SizedBox(width: 16),
          Avatar(size: 52, fontSize: 18, letters: letters, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: t.line, width: .5)),
              ),
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(name, maxLines: 1, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling),
                        ),
                        Text(time, style: uiText(15, 400, unread > 0 ? t.accentInk : t.muted, line: 20), textScaler: TextScaler.noScaling),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(last, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(15, 400, t.muted, line: 20), textScaler: TextScaler.noScaling),
                        ),
                        if (unread > 0) UnreadBadge(label: '$unread'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    Glass(
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(child: Ic(AppIcon.folder, size: 20, color: t.accentInk)),
                      ),
                    ),
                    const Spacer(),
                    _round(t, AppIcon.edit),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Text('Чаты', style: uiText(34, 700, t.text, line: 41), textScaler: TextScaler.noScaling),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: ShapeDecoration(
                    color: t.text.withValues(alpha: t.dark ? .1 : .06),
                    shape: const StadiumBorder(),
                  ),
                  child: Row(
                    children: [
                      Ic(AppIcon.search, size: 16, color: t.muted),
                      const SizedBox(width: 8),
                      Text('Поиск', style: uiText(17, 400, t.muted, line: 22), textScaler: TextScaler.noScaling),
                    ],
                  ),
                ),
              ),
              row('МИ', 'blue', 'Мария Иванова', 'Договорились, скину повестку', '14:21'),
              row('ОР', 'green', 'Отдел разработки', 'Павел: сборка готова', '13:05', unread: 3),
              row('АП', 'orange', 'Андрей Петров', 'Отправил договор', 'вт'),
            ],
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 12,
          child: Center(
            child: GlassTabBar(
              preview: true,
              index: 0,
              onTap: _nothing,
              items: [TabItem(AppIcon.bubble, 'Чаты', badge: 3), TabItem(AppIcon.people, 'Контакты'), TabItem(AppIcon.settings, 'Настройки')],
            ),
          ),
        ),
      ],
    );
  }
}

void _nothing(int _) {}
