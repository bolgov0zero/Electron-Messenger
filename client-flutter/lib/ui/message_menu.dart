// Меню сообщения, как в клиенте (showCtxMenu, placeMsgCtx, msglift.js): переписка затемняется, само сообщение
// поднимается над затемнением, над ним капсула реакций, под ним меню. Размеры сняты с нынешнего клиента.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

/// Реакции в капсуле (EMOJIS_DEFAULT_FREQ, первые семь).
const quickReactions = ['👍', '❤️', '😂', '🔥', '😎', '🎉', '😭'];

/// Пункт меню; [color] значка по умолчанию — акцентный.
class MenuAction {
  const MenuAction(this.label, this.icon, this.onTap, {this.danger = false});

  final String label;
  final AppIcon icon;
  final VoidCallback onTap;
  final bool danger;
}

/// Строка «Прочитано» своего сообщения.
class ReadState {
  const ReadState({required this.direct, required this.read, required this.delivered, required this.total, required this.info});

  final bool direct;
  final int read, delivered, total;
  /// Кто читал — запрашивается при открытии меню.
  final Future<Map<String, dynamic>?> info;
}

class MessageMenuData {
  const MessageMenuData({
    required this.panel,
    required this.row,
    required this.bubble,
    required this.mine,
    required this.clone,
    required this.actions,
    required this.pinActions,
    required this.dangerActions,
    required this.caption,
    required this.reacted,
    required this.onReact,
    required this.onMoreReactions,
    this.read,
  });

  /// Прямоугольники в координатах окна: карточка чата, строка сообщения и его пузырь.
  final Rect panel, row, bubble;
  final bool mine;
  final Widget clone;
  /// Три группы меню: ответить и т. п.; закрепить и изменить; удалить.
  final List<MenuAction> actions, pinActions, dangerActions;
  final ReadState? read;
  final String caption;
  final Set<String> reacted;
  final ValueChanged<String> onReact;
  final VoidCallback onMoreReactions;
}

class MessageMenu extends StatefulWidget {
  const MessageMenu({super.key, required this.data, required this.onClosed});

  final MessageMenuData data;
  final VoidCallback onClosed;

  @override
  State<MessageMenu> createState() => MessageMenuState();
}

class MessageMenuState extends State<MessageMenu> with TickerProviderStateMixin {
  static const _width = 192.0, _capsuleWidth = 293.0, _capsuleHeight = 46.0, _gap = 6.0;

  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: 400))..forward();
  late final _close = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  var _closing = false;

  /// Закрыть с обратной анимацией.
  void close() {
    if (_closing) return;
    setState(() => _closing = true);
    _close.forward().whenComplete(widget.onClosed);
  }

  @override
  void dispose() {
    _open.dispose();
    _close.dispose();
    super.dispose();
  }

  MessageMenuData get data => widget.data;

  double _menuHeight() {
    final d = data;
    final pins = d.pinActions.length + (d.read != null ? 1 : 0);
    final buttons = d.actions.length + pins + d.dangerActions.length;
    final separators = (pins > 0 ? 1 : 0) + (d.dangerActions.isNotEmpty ? 1 : 0);
    return 10 + buttons * 34.0 + separators * 7 + 23 + (buttons + separators);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final d = data;
    final window = MediaQuery.sizeOf(context);
    final height = _menuHeight();

    // Где окажется сообщение: если капсуле или меню не хватает места, оно сдвигается
    final minTop = d.panel.top + _gap + _capsuleHeight + _gap;
    final maxBottom = d.panel.bottom - _gap - (_gap + height);
    final double shown = min(d.row.height, max(maxBottom - minTop, 80));
    var top = d.row.top;
    if (top + shown > maxBottom) top = maxBottom - shown;
    if (top < minTop) top = minTop;
    final shift = top - d.row.top;
    final bubbleTop = d.bubble.top + shift;
    final bubbleBottom = min(d.bubble.bottom + shift, top + shown);

    double fit(double left, double width) => max(_gap, min(left, window.width - width - _gap));
    final menuLeft = fit(d.mine ? d.bubble.right - _width : d.bubble.left, _width);
    final capsuleLeft = fit(d.mine ? d.bubble.right - _capsuleWidth : d.bubble.left, _capsuleWidth);

    return AnimatedBuilder(
      animation: Listenable.merge([_open, _close]),
      builder: (context, _) {
        final open = _open.value, close = _close.value;
        // Затемнение: .25 с появление, .35 с уход
        final double scrim = _closing ? 1 - (close * 380 / 350).clamp(0.0, 1.0) : (open * 400 / 250).clamp(0.0, 1.0);
        final move = const Cubic(.32, .72, 0, 1).transform(_closing ? close : min(open * 400 / 380, 1.0));
        final offset = _closing ? -shift * move : -shift * (1 - move);
        final pop = _closing
            ? 1 - .4 * Curves.easeIn.transform(min(close * 380 / 220, 1.0))
            : .6 + .4 * const Cubic(.22, 1, .36, 1).transform(open);
        final double fade = _closing ? 1 - (close * 380 / 220).clamp(0.0, 1.0) : (open * 400 / 200).clamp(0.0, 1.0);
        final base = t.dark ? const Color(0x80000000) : const Color(0x52281C10);

        Widget popped(Widget child, Alignment origin) =>
            Opacity(opacity: fade, child: Transform.scale(scale: pop, alignment: origin, child: child));

        // Material нужен тексту в слое поверх окна: без него Flutter подчёркивает его жёлтым
        return Material(
          type: MaterialType.transparency,
          child: IgnorePointer(
          ignoring: _closing,
          child: Stack(children: [
            // Нажатие мимо меню закрывает его; вне карточки чата нажатие проходит дальше
            Positioned.fill(child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => this.close())),
            Positioned.fromRect(
              rect: d.panel,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => this.close(),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: base.withValues(alpha: base.a * .8 * scrim), borderRadius: BorderRadius.circular(22)),
                ),
              ),
            ),
            Positioned(
              left: d.row.left,
              top: top + offset,
              width: d.row.width,
              height: shown < d.row.height - .5 ? shown : null,
              child: IgnorePointer(
                child: shown < d.row.height - .5
                    ? ClipRect(child: OverflowBox(alignment: Alignment.topCenter, maxHeight: double.infinity, child: d.clone))
                    : d.clone,
              ),
            ),
            Positioned(
              left: capsuleLeft,
              top: bubbleTop - _capsuleHeight - _gap,
              child: popped(_capsule(t), d.mine ? Alignment.bottomRight : Alignment.bottomLeft),
            ),
            Positioned(
              left: menuLeft,
              top: bubbleBottom + _gap,
              child: popped(_Menu(data: d), d.mine ? Alignment.topRight : Alignment.topLeft),
            ),
          ]),
          ),
        );
      },
    );
  }

  Widget _capsule(Tokens t) => Container(
        width: _capsuleWidth,
        height: _capsuleHeight,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
        child: Row(children: [
          for (final emoji in quickReactions) ...[
            Hover(
              onTap: () => data.onReact(emoji),
              builder: (context, hovered) => Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: data.reacted.contains(emoji) ? t.accentSoft : (hovered ? t.hover : null),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text.rich(TextSpan(children: emojiSpans(emoji, uiText(20, 400, t.text, line: 20))), textScaler: TextScaler.noScaling),
              ),
            ),
            const SizedBox(width: 1),
          ],
          const SizedBox(width: 2),
          Hover(
            onTap: data.onMoreReactions,
            builder: (context, hovered) => Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(11)),
              child: Ic(AppIcon.more_, size: 18, color: hovered ? t.text : t.muted),
            ),
          ),
        ]),
      );
}

class _Menu extends StatefulWidget {
  const _Menu({required this.data});

  final MessageMenuData data;

  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> {
  Map<String, dynamic>? _info;
  var _loaded = false;
  var _fly = false;

  @override
  void initState() {
    super.initState();
    widget.data.read?.info.then((value) {
      if (mounted) {
        setState(() {
          _info = value;
          _loaded = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final d = widget.data;
    final rows = <Widget>[
      for (final a in d.actions) _item(t, a),
      if (d.pinActions.isNotEmpty || d.read != null) _separator(t),
      for (final a in d.pinActions) _item(t, a),
      if (d.read != null) _read(t, d.read!),
      if (d.dangerActions.isNotEmpty) _separator(t),
      for (final a in d.dangerActions) _item(t, a),
      // Время отправки под пунктами
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 3),
        child: Text(d.caption, style: tabular(uiText(11, 400, t.muted, line: 14)), textScaler: TextScaler.noScaling),
      ),
    ];
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: MessageMenuState._width,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          for (final (i, row) in rows.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 1), child: row),
        ]),
      ),
    );
  }

  Widget _separator(Tokens t) => Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), color: t.line.withValues(alpha: t.dark ? .1 : .09));

  Widget _row(Tokens t, {required Widget icon, required Widget label, Widget? trailing, required bool active, Color? hover}) => Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: active ? (hover ?? t.hover) : null, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [icon, const SizedBox(width: 10), Expanded(child: label), ?trailing]),
      );

  Widget _item(Tokens t, MenuAction a) => Hover(
        onTap: a.onTap,
        builder: (context, hovered) => _row(t,
            active: hovered,
            hover: a.danger ? Color.alphaBlend(t.danger.withValues(alpha: t.dark ? .14 : .11), t.sideBg) : null,
            icon: Ic(a.icon, size: 16, color: a.danger ? t.danger : t.accentInk),
            label: Text(a.label, style: uiText(13, 500, a.danger ? t.danger : t.text, line: 17), textScaler: TextScaler.noScaling)),
      );

  // Подпись и значок — по тому, сколько получили и прочитали (ctxReadLabel)
  Widget _read(Tokens t, ReadState state) {
    const blue = Color(0xFF3EA6FF);
    var read = state.read, delivered = max(state.delivered, state.read), total = state.total;
    int? readAt;
    final statuses = (_info?['statuses'] as List?)?.cast<Map<String, dynamic>>();
    final readers = <Map<String, dynamic>>[];
    if (statuses != null) {
      readers.addAll(statuses.where((s) => s['read'] == 1 || s['read_at'] != null));
      read = readers.length;
      delivered = max(statuses.length, read);
      readAt = (readers.firstOrNull?['read_at'] as num?)?.toInt();
      if (total == 0) total = statuses.length;
    }
    total = max(total, delivered);
    final all = read > 0 && read >= total;
    final flat = delivered == 0;
    final String label;
    String count = '';
    if (flat) {
      label = 'Не доставлено';
    } else if (state.direct) {
      label = read > 0 ? 'Прочитано' : 'Не прочитано';
      if (read > 0 && readAt != null) count = _when(readAt);
    } else {
      label = all ? 'Прочитали все' : 'Прочитано';
      count = '$read';
    }
    Widget tick(AppIcon icon, Color color) => Ic(icon, size: 16, color: color);
    final icon = flat
        ? tick(AppIcon.notDelivered, t.accentInk)
        : all
            ? tick(AppIcon.read, blue)
            : read > 0
                ? Stack(children: [tick(AppIcon.readSecond, t.accentInk), tick(AppIcon.readFirst, blue)])
                : tick(AppIcon.read, t.accentInk);

    return MouseRegion(
      cursor: flat ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _fly = !flat),
      onExit: (_) => setState(() => _fly = false),
      child: Stack(clipBehavior: Clip.none, children: [
        _row(
          t,
          active: _fly,
          icon: icon,
          label: Text.rich(
            TextSpan(style: uiText(13, 500, t.text, line: 17), children: [
              TextSpan(text: label),
              if (count.isNotEmpty) ...[
                const WidgetSpan(child: SizedBox(width: 5)),
                TextSpan(text: count, style: tabular(uiText(13, 700, blue, line: 17))),
                if (!state.direct) TextSpan(text: '/$delivered', style: tabular(uiText(13, 500, t.muted, line: 17))),
              ],
            ]),
            textScaler: TextScaler.noScaling,
          ),
          trailing: flat ? null : Ic(AppIcon.next, size: 14, color: t.muted),
        ),
        if (_fly)
          Positioned(
            // Карточка со списком — вправо от меню, у края окна — влево
            left: _flyLeft(context),
            top: -7,
            child: _readers(t, state, readers, delivered),
          ),
      ]),
    );
  }

  double _flyLeft(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final right = box == null || !box.hasSize ? 0.0 : box.localToGlobal(Offset.zero).dx + MessageMenuState._width;
    return right + 190 < MediaQuery.sizeOf(context).width ? MessageMenuState._width - 12 : -187.0;
  }

  static String _when(int seconds) {
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000), now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final time = '${two(d.hour)}:${two(d.minute)}';
    return d.year == now.year && d.month == now.month && d.day == now.day ? time : '${two(d.day)}.${two(d.month)} $time';
  }

  Widget _readers(Tokens t, ReadState state, List<Map<String, dynamic>> readers, int delivered) {
    final muted = uiText(11, 400, t.muted, line: 14);
    return Container(
      width: 184,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: t.line))),
          child: Text(state.direct ? 'Прочитал(а)' : 'Прочитали ${readers.length} из $delivered', style: muted, textScaler: TextScaler.noScaling),
        ),
        if (!_loaded)
          Padding(padding: const EdgeInsets.all(8), child: Text('Загрузка…', style: muted, textScaler: TextScaler.noScaling))
        else if (readers.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _info == null
                  ? 'Нет соединения с сервером'
                  : state.direct
                      ? 'Собеседник ещё не открыл сообщение.'
                      : delivered > 0
                          ? 'Пока никто не прочитал. Сообщение получили $delivered.'
                          : 'Сообщение пока никому не доставлено.',
              style: muted,
              textScaler: TextScaler.noScaling,
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final r in readers)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                    child: Row(children: [
                      Avatar(
                        size: 23,
                        fontSize: 9,
                        letters: initials('${r['display_name'] ?? ''}'),
                        color: avatarColorName((r['user_id'] as num?)?.toInt() ?? 0, null),
                        url: null,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Line('${r['display_name'] ?? ''}', uiText(11.5, 500, t.text, line: 15))),
                      if (r['read_at'] != null)
                        Text(_when((r['read_at'] as num).toInt()), style: tabular(uiText(10.5, 400, t.muted, line: 14)), textScaler: TextScaler.noScaling),
                    ]),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}
