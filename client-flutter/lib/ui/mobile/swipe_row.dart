// Строка списка с действиями по смахиванию, как в «Почте» и «Сообщениях» iOS: кнопки во всю высоту строки,
// длинное смахивание сразу выполняет крайнее действие.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/account_session.dart';
import '../../core/models.dart';
import '../chat_menu.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import 'ios.dart';

class SwipeAction {
  const SwipeAction(this.icon, this.label, this.color, this.run);

  final AppIcon icon;
  final String label;
  final Color color;
  final VoidCallback run;
}

/// Действия строки чата: слева — прочитать и закрепить, справа — удалить (или выйти), без звука и остальное.
(List<SwipeAction>, List<SwipeAction>) chatSwipeActions(BuildContext context, AccountSession account, Chat chat) {
  final t = Tokens.of(context);
  void offline(Future<bool> done) => unawaited(done.then((ok) {
        if (!ok && context.mounted) showActionToast(context, 'Нет связи с сервером');
      }));
  final unread = account.unreadOf(chat);
  final room = chat.type == 'room', group = chat.type == 'group';
  final actions = chatActions(context, account, chat);
  final leave = actions.where((a) => a.icon == AppIcon.trash || a.icon == AppIcon.leave).firstOrNull;
  return (
    [
      if (unread.unread > 0 || unread.mentions > 0) SwipeAction(AppIcon.read, 'Прочитать', t.accentFill, () => offline(account.markChatRead(chat))),
      if (!room) SwipeAction(AppIcon.pin, chat.pinned ? 'Открепить' : 'Закрепить', const Color(0xFFFF9F0A), () => offline(account.togglePin(chat.id))),
    ],
    [
      // Крайнее справа — то, что выполнит длинное смахивание
      SwipeAction(AppIcon.more, 'Ещё', const Color(0xFF8E8E93), () => showChatMenu(context, account, chat, Offset.zero)),
      SwipeAction(chat.muted ? AppIcon.bell : AppIcon.bellOff, chat.muted ? 'Звук' : 'Без звука', const Color(0xFF5E5CE6),
          () => chat.muted ? unawaited(account.unmute(chat.id)) : unawaited(showMuteSheet(context, account, chat))),
      if (leave != null) SwipeAction(leave.icon!, group && leave.icon == AppIcon.leave ? 'Выйти' : 'Удалить', t.danger, () => unawaited(Future.sync(leave.run))),
    ],
  );
}

class SwipeRow extends StatefulWidget {
  const SwipeRow({super.key, required this.actions, required this.child, this.background});

  /// Фон строки, пока она сдвинута; без него — фон списка.
  final Color? background;

  /// Считаются при смахивании: от состояния чата зависят подписи.
  final (List<SwipeAction>, List<SwipeAction>) Function() actions;
  final Widget child;

  /// Закрыть открытую строку (список прокрутили, открыли чат).
  static void closeAll() => _opened.value = null;

  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

/// Открытой остаётся одна строка.
final _opened = ValueNotifier<Object?>(null);

class _SwipeRowState extends State<SwipeRow> with SingleTickerProviderStateMixin {
  static const _button = 74.0;

  late final _offset = AnimationController.unbounded(vsync: this, value: 0);
  var _width = 0.0;

  /// Палец уже дотянул до «выполнить сразу».
  var _full = false;

  @override
  void initState() {
    super.initState();
    _opened.addListener(_other);
  }

  @override
  void dispose() {
    _opened.removeListener(_other);
    _offset.dispose();
    super.dispose();
  }

  void _other() {
    if (_opened.value != this && _offset.value != 0) _move(0);
  }

  void _move(double to) => _offset.animateTo(to, duration: const Duration(milliseconds: 280), curve: const Cubic(.32, .72, 0, 1));

  void _drag(DragUpdateDetails details) {
    final (left, right) = widget.actions();
    var x = _offset.value + details.delta.dx;
    if (left.isEmpty && x > 0) x = 0;
    if (right.isEmpty && x < 0) x = 0;
    _offset.value = x.clamp(-_width, _width);
    final full = x.abs() > _width * .6;
    if (full != _full) {
      _full = full;
      bump();
    }
    _opened.value = this;
  }

  void _end(DragEndDetails details) {
    final (left, right) = widget.actions();
    final x = _offset.value;
    if (_full) {
      _full = false;
      _move(0);
      // Длинное смахивание: крайнее действие той стороны
      (x > 0 ? left.first : right.last).run();
      return;
    }
    final projected = x + (details.primaryVelocity ?? 0) * .12;
    final to = projected > 40 && left.isNotEmpty ? _button * left.length : (projected < -40 && right.isNotEmpty ? -_button * right.length : 0.0);
    _move(to);
  }

  Widget _side(List<SwipeAction> actions, double width, {required bool left}) {
    final muted = Tokens.of(context).muted;
    // При длинном смахивании крайняя кнопка занимает всё место
    final main = left ? actions.first : actions.last;
    Widget button(SwipeAction action, double w) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            tick();
            _move(0);
            action.run();
          },
          child: SizedBox(
            width: w,
            child: w < 24
                ? null
                // Капсула растягивается вместе с местом: при длинном смахивании — на всю ширину
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(
                        height: 40,
                        alignment: left && _full ? Alignment.centerRight : (_full ? Alignment.centerLeft : Alignment.center),
                        padding: EdgeInsets.symmetric(horizontal: _full ? 20 : 0),
                        decoration: ShapeDecoration(color: action.color, shape: const StadiumBorder()),
                        child: w < 40 ? null : Ic(action.icon, size: 21, color: Colors.white),
                      ),
                      const SizedBox(height: 3),
                      Text(action.label,
                          maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: uiText(11, 500, muted, line: 13), textScaler: TextScaler.noScaling),
                    ]),
                  ),
          ),
        );
    if (_full) return button(main, width);
    return Row(mainAxisSize: MainAxisSize.min, children: [for (final action in actions) button(action, width / actions.length)]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        _width = box.maxWidth;
        final back = widget.background ?? Tokens.of(context).sideBg;
        return GestureDetector(
          onHorizontalDragUpdate: _drag,
          onHorizontalDragEnd: _end,
          child: AnimatedBuilder(
            animation: _offset,
            builder: (context, _) {
              // Строение строки постоянно: перестройка на ходу обрывала бы жест
              final x = _offset.value;
              final (left, right) = x == 0 ? (const <SwipeAction>[], const <SwipeAction>[]) : widget.actions();
              return Stack(fit: StackFit.passthrough, children: [
                if (x != 0) Positioned(
                    top: 0,
                    bottom: 0,
                    left: x > 0 ? 0 : null,
                    right: x < 0 ? 0 : null,
                    width: x.abs(),
                    child: x > 0 ? _side(left, x, left: true) : _side(right, -x, left: false)),
                // Под строкой нужен свой фон, иначе кнопки просвечивали бы
                KeyedSubtree(key: const ValueKey('row'), child: Transform.translate(offset: Offset(x, 0), child: ColoredBox(color: x == 0 ? const Color(0x00000000) : back, child: widget.child))),
              ]);
            },
          ),
        );
      });
}
