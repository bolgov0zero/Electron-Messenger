// Образец в «Внешнем виде»: маленький список чатов, который сам открывает и закрывает темы выбранным переходом.
// Переход здесь тот же самый, что в боковой панели, — только строки ненастоящие.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/appearance.dart';
import '../../core/format.dart';
import '../chat_row.dart';
import '../design/avatar.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../sidebar.dart' show SectionLabel;
import '../topics_motion.dart';
import 'kit.dart';

const _room = 'Уведомления';
const _topics = ['Межсетевой экран', 'Общие уведомления', 'Резервные копии', 'Перезагрузка', 'Доступность'];

class TopicsPreview extends StatefulWidget {
  const TopicsPreview({super.key});

  @override
  State<TopicsPreview> createState() => _TopicsPreviewState();
}

class _TopicsPreviewState extends State<TopicsPreview> {
  var _open = false;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  // Повтор сам по себе; с «уменьшить движение» — только по кнопке
  void _schedule() {
    _timer?.cancel();
    if (reduceMotion(context)) return;
    _timer = Timer.periodic(const Duration(milliseconds: 2200), (_) => setState(() => _open = !_open));
  }

  void _toggle() {
    setState(() => _open = !_open);
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final motion = appearance.topicsMotion;
    final unfold = motion == TopicsMotion.unfold;
    return Column(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
      Container(
        height: 520,
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: dividerColor(t))),
        decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16)),
        // Нажимается только кнопка под образцом: строки здесь для вида
        child: IgnorePointer(
          child: TopicsStage(
            motion: motion,
            room: _open && !unfold ? 1 : null,
            chatsHead: (column) => _head(t, column),
            chats: _chats(t, motion),
            topicsHead: (_) => _roomHead(t),
            topics: (_) => _topicList(t, motion == TopicsMotion.column),
          ),
        ),
      ),
      const SizedBox(height: 10),
      SettingsButton(_open ? 'Назад к чатам' : 'Открыть темы', key: const ValueKey('preview-toggle'), kind: ButtonKind.soft, onTap: _toggle),
    ]);
  }

  Widget _head(Tokens t, double column) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          LayoutBuilder(
            builder: (context, box) => Container(
              width: box.maxWidth + (48 - box.maxWidth) * column,
              height: 40,
              padding: const EdgeInsets.only(left: 15),
              decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Ic(AppIcon.search, size: 14, color: t.text2),
                const SizedBox(width: 8),
                Expanded(
                  child: Opacity(
                    opacity: 1 - motionSpan(column, 0, .4),
                    child: Text('Поиск чатов...', maxLines: 1, softWrap: false, style: uiText(13, 400, t.muted, line: 17), textScaler: TextScaler.noScaling),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Opacity(
            opacity: 1 - motionSpan(column, 0, .5),
            child: Container(
              height: 32,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                for (final (i, label) in const ['Все', 'Новые', 'Личные', 'Группы'].indexed)
                  Expanded(
                    child: Container(
                      alignment: Alignment.center,
                      decoration: i == 0 ? BoxDecoration(color: t.dark ? const Color(0xFF2D353F) : t.sideBg, borderRadius: BorderRadius.circular(11)) : null,
                      child: Text(label, style: uiText(12, 600, i == 0 ? t.text : t.text2, line: 15), textScaler: TextScaler.noScaling),
                    ),
                  ),
              ]),
            ),
          ),
        ]),
      );

  Widget _chats(Tokens t, TopicsMotion motion) {
    final unfold = motion == TopicsMotion.unfold;
    final open = _open && (unfold || motion == TopicsMotion.column);
    final rows = <Widget>[
      const SectionLabel(label: 'Комнаты', count: 2),
      const _ChatLine('Дизайн', 'Ирина: макет готов', 'orange', room: true),
      _ChatLine(_room, 'Zabbix: Проблема решена', 'orange', room: true, active: open),
      if (unfold) Unfold(open: open, children: [for (final name in _topics.take(4)) _UnfoldLine(name)]),
      const SectionLabel(label: 'Все чаты', count: 5),
      const _ChatLine('Анна Смирнова', 'Вы: увидимся завтра', 'green', unread: 2),
      const _ChatLine('Павел Орлов', 'Отчёт отправил', 'purple'),
      const _ChatLine('Мария Волкова', 'Спасибо!', 'blue'),
      const _ChatLine('Отдел продаж', 'Игорь: счёт готов', 'orange', unread: 5),
      const _ChatLine('Игорь Белов', 'До связи', 'blue'),
    ];
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, row) in rows.indexed) CascadeRow(index: i, child: row),
      ]),
    );
  }

  Widget _roomHead(Tokens t) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
            child: Ic(AppIcon.back, size: 17, color: t.text),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(_room, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(15, 700, t.text, line: 19), textScaler: TextScaler.noScaling),
              Text('${_topics.length} тем', style: uiText(12, 500, t.text2, line: 15), textScaler: TextScaler.noScaling),
            ]),
          ),
        ]),
      );

  Widget _topicList(Tokens t, bool column) {
    final rows = <Widget>[
      if (!column) const SectionLabel(label: 'Темы', count: 5),
      for (final name in _topics) _TopicLine(name, column: column),
    ];
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, row) in rows.indexed) CascadeRow(index: i, child: row),
      ]),
    );
  }
}

Widget _line(String text, TextStyle style) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style, textScaler: TextScaler.noScaling);

class _ChatLine extends StatelessWidget {
  const _ChatLine(this.title, this.preview, this.color, {this.room = false, this.active = false, this.unread = 0});

  final String title, preview, color;
  final bool room, active;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final column = ChatColumn.of(context);
    return SizedBox(
      height: 66,
      child: Stack(children: [
        if (active) Positioned.fill(top: 1, bottom: 1, child: Opacity(opacity: 1 - column, child: DecoratedBox(decoration: rowPill(t)))),
        if (active && column > 0)
          Positioned(left: 0, top: 17, width: 3, height: 32, child: ColoredBox(color: t.accent.withValues(alpha: column))),
        Positioned(
          left: 12,
          top: 9,
          child: Avatar(size: 48, letters: initials(title), color: color, radius: room ? 16 : null, icon: room ? const Ic(AppIcon.house, size: 18, color: Colors.white) : null),
        ),
        if (unread > 0 && column > 0) Positioned(left: 40, top: 39, child: Opacity(opacity: motionSpan(column, .4, 1), child: UnreadBadge(label: '$unread'))),
        Positioned(
          left: 72,
          right: 12,
          top: 0,
          bottom: 0,
          child: Opacity(
            opacity: 1 - motionSpan(column, 0, .6),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _line(title, uiText(14.5, 600, t.text, line: 19)),
              const SizedBox(height: 2),
              Row(children: [
                Expanded(child: _line(preview, uiText(13, 400, t.text2, line: 17))),
                if (unread > 0) UnreadBadge(label: '$unread'),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _TopicLine extends StatelessWidget {
  const _TopicLine(this.name, {required this.column});

  final String name;
  final bool column;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final size = column ? 18.0 : 48.0;
    final avatar = Avatar(size: size, letters: '#', color: avatarColorName(0, name), fontSize: column ? 11 : 22);
    if (column) {
      return SizedBox(
        height: 74,
        child: Stack(children: [
          Positioned(left: 8, top: 9, child: avatar),
          Positioned(left: 34, right: 0, bottom: 0, child: Container(height: 1, color: dividerColor(t))),
          Positioned(
            left: 34,
            right: 6,
            top: 8,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              _line(name, uiText(14, 600, t.text, line: 19)),
              _line('Бот уведомлений', uiText(13, 500, t.text, line: 17)),
              _line('Проблема решена', uiText(13, 400, t.muted, line: 17)),
            ]),
          ),
        ]),
      );
    }
    return SizedBox(
      height: 66,
      child: Stack(children: [
        Positioned(left: 12, top: 9, child: avatar),
        Positioned(
          left: 72,
          right: 12,
          top: 0,
          bottom: 0,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _line(name, uiText(14.5, 600, t.text, line: 19)),
            const SizedBox(height: 2),
            _line('Zabbix: Проблема решена', uiText(13, 400, t.text2, line: 17)),
          ]),
        ),
      ]),
    );
  }
}

class _UnfoldLine extends StatelessWidget {
  const _UnfoldLine(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return SizedBox(
      height: 48,
      child: Stack(children: [
        Positioned(left: 52, top: 8, child: Avatar(size: 32, letters: '#', color: avatarColorName(0, name), fontSize: 15)),
        Positioned(left: 94, right: 12, top: 14, child: _line(name, uiText(14, 600, t.text, line: 19))),
      ]),
    );
  }
}
