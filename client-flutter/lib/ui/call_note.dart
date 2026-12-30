// Записи о звонках в переписке: не пузырь, а блок посередине. Звонки подряд сворачиваются в один и раскрываются нажатием.
// Нажатие на запись перезванивает тем же видом звонка. То же в веб- и мобильной версии (public/shared/callnote.js).
import '../platform/mobile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/conversation.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

/// Длительность словами: «10 с», «1 мин 5 с», «1 ч 2 мин».
String callDuration(int seconds) {
  final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = seconds % 60;
  if (h > 0) return '$h ч $m мин';
  return m > 0 ? '$m мин $s с' : '$s с';
}

/// Длительность цифрами: «0:50», «1:02:03».
String callClock(int seconds) {
  final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = '${seconds % 60}'.padLeft(2, '0');
  return h > 0 ? '$h:${'$m'.padLeft(2, '0')}:$s' : '$m:$s';
}

/// Что написать о звонке тому, кто смотрит: [mine] — звонил он сам. [bad] — выделить красным.
({String title, String note, bool bad}) callLabels(CallInfo call, {required bool mine}) {
  final kind = call.video ? 'видеозвонок' : 'аудиозвонок', capital = call.video ? 'Видеозвонок' : 'Аудиозвонок';
  if (call.group) return (title: 'Групповой $kind', note: callDuration(call.duration), bad: false);
  return switch (call.result) {
    'cancelled' => mine
        ? (title: 'Отменённый $kind', note: 'не дождались ответа', bad: false)
        : (title: 'Пропущенный $kind', note: 'перезвонить', bad: true),
    'missed' => mine
        ? (title: '$capital без ответа', note: 'не ответили', bad: false)
        : (title: 'Пропущенный $kind', note: 'перезвонить', bad: true),
    'declined' => (title: 'Отклонённый $kind', note: mine ? 'собеседник отклонил' : 'вы отклонили', bad: mine),
    _ => (title: '${mine ? 'Исходящий' : 'Входящий'} $kind', note: callDuration(call.duration), bad: false),
  };
}

String _time(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}';
}

const _width = 300.0;

/// Звонки, шедшие подряд. Один — карточка; несколько — шапка «Звонки: N» и список по нажатию.
class CallBlock extends StatelessWidget {
  const CallBlock({
    super.key,
    required this.calls,
    required this.myId,
    this.open = false,
    this.onToggle,
    this.onCall,
    this.onMenu,
    this.rowKey,
    this.cardKey,
    this.highlighted,
    this.hidden,
  });

  final List<Message> calls;
  final int myId;
  final bool open;
  final VoidCallback? onToggle;
  /// Перезвонить: true — видеозвонок. null — позвонить отсюда нельзя.
  final ValueChanged<bool>? onCall;
  final ValueChanged<Message>? onMenu;
  /// Ключи строк раскрытого списка (по ним лента находит сообщение) и того, что выделяет меню.
  final Key? Function(Message)? rowKey, cardKey;
  /// Сообщение, к которому перешли, и то, что сейчас нарисовано копией над затемнением.
  final int? highlighted, hidden;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _width),
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), border: Border.all(color: t.line)),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: calls.length == 1 ? _single(calls.first) : _pack(context, t),
            ),
          ),
        ),
      ),
    );
  }

  Widget _single(Message m) => KeyedSubtree(
        key: cardKey?.call(m),
        child: Opacity(
          opacity: hidden == m.id ? 0 : 1,
          child: CallCard(message: m, mine: m.senderId == myId, highlighted: highlighted == m.id, onCall: onCall, onMenu: onMenu),
        ),
      );

  Widget _pack(BuildContext context, Tokens t) {
    final last = calls.last, call = last.call!;
    final talk = calls.fold(0, (sum, m) => sum + m.call!.duration);
    final from = _time(calls.first.sentAt), to = _time(last.sentAt);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Press(
        key: ValueKey('calls-${calls.first.id}'),
        onTap: onToggle,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          _Circle(icon: call.video ? AppIcon.video : AppIcon.phone, bad: false),
          const SizedBox(width: 10),
          Expanded(
            child: _Lines(
              title: 'Звонки: ${calls.length}',
              sub: '${from == to ? from : '$from–$to'}${talk > 0 ? ' · разговор ${callDuration(talk)}' : ''}',
              color: t.text,
            ),
          ),
          AnimatedRotation(
            turns: open ? .5 : 0,
            duration: const Duration(milliseconds: 180),
            child: Ic(AppIcon.down, size: 18, color: t.text2),
          ),
        ]),
      ),
      if (open)
        DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: t.line))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final m in calls)
              KeyedSubtree(
                key: rowKey?.call(m),
                child: KeyedSubtree(
                  key: cardKey?.call(m),
                  child: Opacity(
                    opacity: hidden == m.id ? 0 : 1,
                    child: CallLine(message: m, mine: m.senderId == myId, highlighted: highlighted == m.id, onCall: onCall, onMenu: onMenu),
                  ),
                ),
              ),
          ]),
        ),
    ]);
  }
}

/// Один звонок крупно: значок, что это был за звонок, время и длительность.
class CallCard extends StatelessWidget {
  const CallCard({super.key, required this.message, required this.mine, this.highlighted = false, this.onCall, this.onMenu});

  final Message message;
  final bool mine, highlighted;
  final ValueChanged<bool>? onCall;
  final ValueChanged<Message>? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final call = message.call!, label = callLabels(call, mine: mine);
    return _Press(
      onTap: onCall == null ? null : () => onCall!(call.video),
      onMenu: onMenu == null ? null : () => onMenu!(message),
      highlighted: highlighted,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(children: [
        _Circle(icon: call.video ? AppIcon.video : AppIcon.phone, bad: label.bad),
        const SizedBox(width: 10),
        Expanded(
          child: _Lines(
            title: label.title,
            sub: '${_time(message.sentAt)} · ${label.note}',
            color: label.bad ? t.danger : t.text,
          ),
        ),
        _Reactions(message),
      ]),
    );
  }
}

/// Строка раскрытого списка.
class CallLine extends StatelessWidget {
  const CallLine({super.key, required this.message, required this.mine, this.highlighted = false, this.onCall, this.onMenu});

  final Message message;
  final bool mine, highlighted;
  final ValueChanged<bool>? onCall;
  final ValueChanged<Message>? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final call = message.call!, label = callLabels(call, mine: mine);
    final color = label.bad ? t.danger : t.text2;
    // В группе направления нет: там значок вида звонка
    final icon = call.group ? (call.video ? AppIcon.video : AppIcon.phone) : (mine ? AppIcon.callOut : AppIcon.callIn);
    return _Press(
      onTap: onCall == null ? null : () => onCall!(call.video),
      onMenu: onMenu == null ? null : () => onMenu!(message),
      highlighted: highlighted,
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      child: Row(children: [
        Ic(icon, size: 13, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text('${label.title}${call.result == 'ok' ? ' · ${callClock(call.duration)}' : ''}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12.5, 400, color, line: 17), textScaler: TextScaler.noScaling),
        ),
        _Reactions(message),
        const SizedBox(width: 8),
        Text(_time(message.sentAt), style: uiText(11, 400, color.withValues(alpha: .6), line: 15), textScaler: TextScaler.noScaling),
      ]),
    );
  }
}

class _Circle extends StatelessWidget {
  const _Circle({required this.icon, required this.bad});

  final AppIcon icon;
  final bool bad;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: (bad ? t.danger : t.accent).withValues(alpha: t.dark ? .16 : .12)),
      child: Ic(icon, size: 15, color: bad ? t.danger : t.accentInk),
    );
  }
}

class _Lines extends StatelessWidget {
  const _Lines({required this.title, required this.sub, required this.color});

  final String title, sub;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(14, 600, color, line: 19), textScaler: TextScaler.noScaling),
      const SizedBox(height: 1),
      Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12, 400, t.text.withValues(alpha: .66), line: 16), textScaler: TextScaler.noScaling),
    ]);
  }
}

class _Reactions extends StatelessWidget {
  const _Reactions(this.message);

  final Message message;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final reactions = message.reactions;
    if (reactions.isEmpty) return const SizedBox.shrink();
    final style = uiText(12, 600, t.text2, line: 16);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Text.rich(
        TextSpan(children: emojiSpans([for (final r in reactions) '${r.emoji}${r.count > 1 ? ' ${r.count}' : ''}'].join(' '), style)),
        textScaler: TextScaler.noScaling,
      ),
    );
  }
}

/// Нажимаемая строка блока: щелчок (и Enter с клавиатуры), правая кнопка или Ctrl+щелчок — меню сообщения.
class _Press extends StatelessWidget {
  const _Press({super.key, required this.child, required this.padding, this.onTap, this.onMenu, this.highlighted = false});

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap, onMenu;
  final bool highlighted;

  bool get _control => defaultTargetPlatform == TargetPlatform.macOS && HardwareKeyboard.instance.isControlPressed;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return GestureDetector(
      onLongPress: isMobile ? onMenu : null,
      child: Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton || _control) onMenu?.call();
      },
      child: Hover(
        onTap: onTap == null
            ? null
            : () {
                if (!_control) onTap!();
              },
        cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        builder: (context, hovered) => ColoredBox(
          color: highlighted ? t.accentSoft : (hovered && onTap != null ? t.surf2 : Colors.transparent),
          child: Padding(padding: padding, child: child),
        ),
      ),
    ),
    );
  }
}
