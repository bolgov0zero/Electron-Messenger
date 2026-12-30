// Меню сообщения, как в клиенте (showCtxMenu, placeMsgCtx, msglift.js): переписка затемняется, само сообщение
// поднимается над затемнением, над ним капсула реакций, под ним меню. Размеры сняты с нынешнего клиента.
import 'mobile/native.dart';
import 'mobile/glass.dart';
import 'mobile/ios.dart';
import 'dart:ui' show ImageFilter;
import '../platform/mobile.dart';
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/account_session.dart';
import '../core/format.dart';
import 'design/avatar.dart';
import 'design/controls.dart';
import 'design/emoji.dart';
import 'design/icons.dart';
import 'design/tokens.dart';
import 'emoji_picker.dart';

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
  const ReadState({required this.direct, required this.read, required this.delivered, required this.total, required this.info, this.changes, this.reload});

  final bool direct;
  final int read, delivered, total;
  /// Кто читал — запрашивается при открытии меню.
  final Future<Map<String, dynamic>?> info;
  /// Кто-то получил или прочитал, пока меню открыто: список перечитывается.
  final Stream<void>? changes;
  final Future<Map<String, dynamic>?> Function()? reload;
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
    required this.account,
    required this.onReact,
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
  final AccountSession account;
  final ValueChanged<String> onReact;
}

class MessageMenu extends StatefulWidget {
  const MessageMenu({super.key, required this.data, required this.onClosed});

  final MessageMenuData data;
  final VoidCallback onClosed;

  @override
  State<MessageMenu> createState() => MessageMenuState();
}

class MessageMenuState extends State<MessageMenu> with TickerProviderStateMixin {
  // На телефоне строки меню и реакции крупнее: под палец
  static final _minWidth = isMobile ? 250.0 : 192.0, _capsuleWidth = isMobile ? 342.0 : 293.0, _capsuleHeight = isMobile ? 52.0 : 46.0;
  static const _gap = 6.0, _pickerWidth = 312.0, _pickerHeight = 352.0;

  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: 400))..forward();
  late final _close = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  var _closing = false;
  // Капсула развёрнута в полную панель смайлов
  var _expanded = false;
  // Семь частых берутся при открытии меню
  late final _quick = widget.data.account.frequentEmojis(7);

  /// Телефон: все смайлы — панелью снизу, как из строки ввода; меню сообщения закрывается.
  void _allEmoji() {
    final host = Navigator.of(context, rootNavigator: true).context;
    final react = data.onReact, account = data.account;
    close();
    unawaited(showSheet<void>(
      host,
      fraction: .4,
      (sheet) => EmojiPicker(
        account: account,
        autofocus: false,
        footer: false,
        onPick: (emoji) {
          Navigator.of(sheet).pop();
          react(emoji);
        },
      ),
    ));
  }

  /// Развернуть капсулу в панель смайлов (для снимка без человека).
  void expand() => setState(() => _expanded = true);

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

  /// Телефон: переписка под меню не только темнеет, но и размывается — как в «Сообщениях».
  Widget _blurred(Widget child, double amount) {
    if (!isMobile) return child;
    if (!nativeUi) return BackdropFilter(filter: ImageFilter.blur(sigmaX: 12 * amount, sigmaY: 12 * amount), child: child);
    // Размытие Flutter ложится на системное стекло прямоугольниками — здесь размывает сама система
    return Stack(fit: StackFit.expand, children: [
      NativePart('app/edge', params: {'solid': 1.0, 'strength': _closing ? 0.0 : 1.0, 'animate': true, 'thin': true, 'dark': Tokens.of(context).dark}),
      child,
    ]);
  }

  double _menuHeight() {
    final d = data;
    final pins = d.pinActions.length + (d.read != null ? 1 : 0);
    final buttons = d.actions.length + pins + d.dangerActions.length;
    final separators = (pins > 0 ? 1 : 0) + (d.dangerActions.isNotEmpty ? 1 : 0);
    return 10 + buttons * (isMobile ? 44.0 : 34.0) + separators * 7 + 23 + (buttons + separators);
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
    final capsuleLeft = fit(d.mine ? d.bubble.right - _capsuleWidth : d.bubble.left, _capsuleWidth);

    return AnimatedBuilder(
      animation: Listenable.merge([_open, _close]),
      builder: (context, _) {
        final open = _open.value, close = _close.value;
        // Затемнение: .25 с появление; уход быстрее — всё закрытие за .2 с
        final double scrim = _closing ? 1 - close : (open * 400 / 250).clamp(0.0, 1.0);
        final move = const Cubic(.32, .72, 0, 1).transform(_closing ? close : min(open * 400 / 380, 1.0));
        final offset = _closing ? -shift * move : -shift * (1 - move);
        final pop = _closing
            ? 1 - .4 * Curves.easeIn.transform(min(close * 200 / 140, 1.0))
            : .6 + .4 * const Cubic(.22, 1, .36, 1).transform(open);
        final double fade = _closing ? 1 - (close * 200 / 140).clamp(0.0, 1.0) : (open * 400 / 200).clamp(0.0, 1.0);
        final base = t.dark ? const Color(0x80000000) : const Color(0x52281C10);

        // Системное стекло прозрачностью не гасится: там, где оно есть, карточки только растут и сжимаются
        Widget popped(Widget child, Alignment origin) =>
            Opacity(opacity: nativeUi ? (_closing && close > .6 ? 0 : 1) : fade, child: Transform.scale(scale: pop, alignment: origin, child: child));

        // Капсула и её тень стоят на одном месте, но рисуются порознь: тень — под сообщением, капсула — над всем
        Widget atCapsule(Widget child) => AnimatedPositioned(
              duration: const Duration(milliseconds: 300),
              curve: const Cubic(.22, 1, .36, 1),
              left: _expanded ? fit(d.mine ? d.bubble.right - _pickerWidth : d.bubble.left, _pickerWidth) : capsuleLeft,
              top: _expanded
                  ? max(_gap, min(bubbleTop - _capsuleHeight - _gap, window.height - _gap - _pickerHeight))
                  : bubbleTop - _capsuleHeight - _gap,
              child: popped(child, d.mine ? Alignment.bottomRight : Alignment.bottomLeft),
            );

        // Material нужен тексту в слое поверх окна: без него Flutter подчёркивает его жёлтым
        return Material(
          type: MaterialType.transparency,
          child: IgnorePointer(
          ignoring: _closing,
          child: Stack(children: [
            // Нажатие мимо меню закрывает его; вне карточки чата нажатие проходит дальше
            Positioned.fill(child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => this.close())),
            // Телефон: переписка занимает весь экран — затемняется он целиком, без скруглений карточки
            Positioned.fromRect(
              rect: isMobile ? Offset.zero & window : d.panel,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => this.close(),
                child: _blurred(
                  DecoratedBox(
                    decoration: BoxDecoration(color: base.withValues(alpha: base.a * .8 * scrim), borderRadius: isMobile ? null : BorderRadius.circular(22)),
                  ),
                  scrim,
                ),
              ),
            ),
            // Развёрнутая панель лежит поверх сообщения: тогда тень у неё своя
            if (!isMobile) atCapsule(IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: _expanded ? 0 : 1,
                child: Container(
                  width: _capsuleWidth,
                  height: _capsuleHeight,
                  decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
                ),
              ),
            )),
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
            Positioned.fill(
              // Ширина меню — по самой длинной строке, поэтому место считается после раскладки
              child: CustomSingleChildLayout(
                delegate: _MenuPlace(edge: d.mine ? d.bubble.right : d.bubble.left, mine: d.mine, top: bubbleBottom + _gap),
                // Пока капсула развёрнута, меню не мешает
                child: IgnorePointer(
                  ignoring: _expanded,
                  child: Opacity(opacity: _expanded ? 0 : 1, child: popped(_Menu(data: d, opening: _open), d.mine ? Alignment.topRight : Alignment.topLeft)),
                ),
              ),
            ),
            atCapsule(_capsule(t)),
          ]),
          ),
        );
      },
    );
  }

  Widget _capsule(Tokens t) => Listener(
        // Нажатие внутри капсулы меню не закрывает
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: const Cubic(.22, 1, .36, 1),
          width: _expanded ? _pickerWidth : _capsuleWidth,
          height: _expanded ? _pickerHeight : _capsuleHeight,
          // На телефоне обрезает само стекло
          clipBehavior: isMobile ? Clip.none : Clip.antiAlias,
          // Тень свёрнутой капсулы рисуется отдельно, под сообщением
          decoration: isMobile ? null : BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: _expanded ? t.popShadow : const []),
          child: _glass(_expanded
              ? OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: _pickerWidth,
                  maxWidth: _pickerWidth,
                  minHeight: _pickerHeight,
                  maxHeight: _pickerHeight,
                  // Без нижней полосы и оттенка кожи: реакция ставится как есть
                  child: EmojiPicker(account: data.account, footer: false, onPick: data.onReact),
                )
              : OverflowBox(
                  alignment: Alignment.topLeft,
                  maxWidth: _capsuleWidth,
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: _quickRow(t)),
                )),
        ),
      );

  // Телефон: капсула реакций и развёрнутый набор — на стекле
  Widget _glass(Widget child) => isMobile ? Glass(radius: kMenuRadius, opacity: .92, child: Material(type: MaterialType.transparency, child: child)) : child;

  Widget _quickRow(Tokens t) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final emoji in _quick) ...[
          Hover(
            onTap: () {
              data.account.trackEmoji(emoji);
              data.onReact(emoji);
            },
            builder: (context, hovered) => Container(
              width: isMobile ? 40 : 34,
              height: isMobile ? 40 : 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: data.reacted.contains(emoji) ? t.accentSoft : (hovered ? t.hover : null),
                borderRadius: BorderRadius.circular(isMobile ? 20 : 11),
              ),
              child: Text.rich(TextSpan(children: emojiSpans(emoji, uiText(isMobile ? 27 : 20, 400, t.text, line: isMobile ? 32 : 20))), textScaler: TextScaler.noScaling),
            ),
          ),
          const SizedBox(width: 1),
        ],
        const SizedBox(width: 2),
        Hover(
          onTap: isMobile ? _allEmoji : () => setState(() => _expanded = true),
          builder: (context, hovered) => Container(
            width: isMobile ? 40 : 34,
            height: isMobile ? 40 : 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(isMobile ? 20 : 11)),
            child: Ic(AppIcon.more_, size: 18, color: hovered ? t.text : t.muted),
          ),
        ),
      ]);
}

// Меню у пузыря: у своего — от правого края влево, у чужого — от левого, не вылезая из окна
class _MenuPlace extends SingleChildLayoutDelegate {
  const _MenuPlace({required this.edge, required this.mine, required this.top});

  final double edge, top;
  final bool mine;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  // Место считается по наименьшей ширине: выросшее после ответа «кто прочитал» меню растёт вправо, как в клиенте
  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
      max(MessageMenuState._gap, min(mine ? edge - MessageMenuState._minWidth : edge, size.width - childSize.width - MessageMenuState._gap)), top);

  @override
  bool shouldRelayout(_MenuPlace old) => old.edge != edge || old.top != top || old.mine != mine;
}

// Вложенное меню начинается у своей строки, но не уходит ниже основного
class _SubPlace extends SingleChildLayoutDelegate {
  const _SubPlace(this.from);

  final double from;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(minWidth: constraints.maxWidth, maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(0, max(0.0, min(from, size.height - childSize.height)));

  @override
  bool shouldRelayout(_SubPlace old) => old.from != from;
}

class _Menu extends StatefulWidget {
  const _Menu({required this.data, required this.opening});

  final MessageMenuData data;

  /// Анимация появления меню.
  final Animation<double> opening;

  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> with SingleTickerProviderStateMixin {
  /// Телефон: вложенное меню «кто прочитал» — 0 свёрнуто, 1 раскрыто.
  late final _sub = AnimationController(vsync: this, duration: const Duration(milliseconds: 380), reverseDuration: const Duration(milliseconds: 280));
  final _card = GlobalKey(), _readRow = GlobalKey();
  /// Где в меню стоит строка «Прочитано»: из неё вырастает вложенное меню.
  var _from = 0.0;
  Map<String, dynamic>? _info;
  var _loaded = false;
  /// Курсор на пункте «Прочитано».
  var _over = false;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    widget.opening.addStatusListener(_opened);
    widget.data.read?.info.then(_show);
    _changes = widget.data.read?.changes?.listen((_) => widget.data.read?.reload?.call().then(_show));
  }

  @override
  void dispose() {
    widget.opening.removeStatusListener(_opened);
    unawaited(_changes?.cancel());
    _sub.dispose();
    super.dispose();
  }

  void _expand() {
    final card = _card.currentContext?.findRenderObject(), row = _readRow.currentContext?.findRenderObject();
    if (card is! RenderBox || row is! RenderBox) return;
    _from = row.localToGlobal(Offset.zero, ancestor: card).dy;
    tick();
    setState(() => _over = true);
    _sub.forward();
  }

  void _collapse() {
    tick();
    _sub.reverse().then((_) {
      if (mounted) setState(() => _over = false);
    });
  }

  void _opened(AnimationStatus status) {
    if (mounted && _over && status == AnimationStatus.completed) setState(() {});
  }

  void _show(Map<String, dynamic>? value) {
    // Неудавшееся обновление уже показанный список не стирает
    if (!mounted || (value == null && _info != null)) return;
    setState(() {
      _info = value;
      _loaded = true;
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
    final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final (i, row) in rows.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 1), child: row),
    ]);
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: MessageMenuState._minWidth),
        child: IntrinsicWidth(child: isMobile ? _layers(t, column) : _shell(t, column)),
      ),
    );
  }

  /// Телефон: вложенное меню, как у системных меню iOS («В папку»): основное остаётся на месте, отступает
  /// и гаснет, а из строки поверх него вырастает своя карточка; шапка с галочкой вниз сворачивает её.
  Widget _layers(Tokens t, Widget column) {
    const curve = Cubic(.32, .72, 0, 1);
    final state = widget.data.read;
    return AnimatedBuilder(
      animation: _sub,
      builder: (context, _) {
        final v = curve.transform(_sub.value);
        return Stack(key: _card, clipBehavior: Clip.none, children: [
          Transform.scale(
            scale: 1 - .05 * v,
            alignment: Alignment.topCenter,
            child: _shell(t, Opacity(opacity: 1 - .6 * v, child: column)),
          ),
          if (_over && state != null) ...[
            // Нажатие по отступившему меню сворачивает вложенное
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _collapse)),
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _SubPlace(_from - 5),
                child: _shell(t, _readSub(t, state, v)),
              ),
            ),
          ],
        ]);
      },
    );
  }

  Widget _readSub(Tokens t, ReadState state, double v) {
    final head = _readHead(state);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Press(
        radius: BorderRadius.circular(21),
        color: const Color(0x00000000),
        onTap: _collapse,
        child: _row(t,
            active: false,
            icon: head.icon,
            label: Text(head.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling),
            trailing: Transform.rotate(angle: (v - 1) * pi / 2, child: Ic(AppIcon.chevron, size: 16, color: t.text))),
      ),
      ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: v,
          child: Opacity(
            opacity: v,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              _separator(t),
              _readers(t, state, head.readers, head.delivered),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _shell(Tokens t, Widget child) => isMobile
      ? Glass(radius: kMenuRadius, opacity: .9, child: Padding(padding: const EdgeInsets.all(5), child: child))
      : Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
          child: child);

  Widget _separator(Tokens t) => Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), color: t.line.withValues(alpha: t.dark ? .1 : .09));

  Widget _row(Tokens t, {required Widget icon, required Widget label, Widget? trailing, required bool active, Color? hover}) => Container(
        height: isMobile ? 44 : 34,
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 16 : 10),
        decoration: BoxDecoration(color: active ? (hover ?? t.hover) : null, borderRadius: BorderRadius.circular(isMobile ? 21 : 12)),
        // В меню iOS 26, как и здесь, значок слева
        child: Row(children: [icon, SizedBox(width: isMobile ? 14 : 10), Expanded(child: label), if (trailing != null) ...[const SizedBox(width: 10), trailing]]),
      );

  Widget _item(Tokens t, MenuAction a) {
    Widget row(bool active) => _row(t,
        active: active,
        hover: a.danger ? Color.alphaBlend(t.danger.withValues(alpha: t.dark ? .14 : .11), t.sideBg) : null,
        icon: Ic(a.icon, size: isMobile ? 21 : 16, color: a.danger ? t.danger : (isMobile ? t.text : t.accentInk)),
        label: Text(a.label,
            style: isMobile ? uiText(17, 400, a.danger ? t.danger : t.text, line: 22) : uiText(13, 500, a.danger ? t.danger : t.text, line: 17),
            textScaler: TextScaler.noScaling));
    if (isMobile) {
      return Press(
          radius: BorderRadius.circular(21),
          color: const Color(0x00000000),
          onTap: () {
            tick();
            a.onTap();
          },
          child: row(false));
    }
    return Hover(onTap: a.onTap, builder: (context, hovered) => row(hovered));
  }

  // Подпись и значок — по тому, сколько получили и прочитали (ctxReadLabel)
  ({Widget icon, String text, String label, String count, List<Map<String, dynamic>> readers, int delivered, bool flat}) _readHead(ReadState state) {
    final t = Tokens.of(context);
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
    Widget tick(AppIcon icon, Color color) => Ic(icon, size: isMobile ? 21 : 16, color: color);
    final icon = flat
        ? tick(AppIcon.notDelivered, t.accentInk)
        : all
            ? tick(AppIcon.read, blue)
            : read > 0
                ? Stack(children: [tick(AppIcon.readSecond, t.accentInk), tick(AppIcon.readFirst, blue)])
                : tick(AppIcon.read, t.accentInk);

    final text = isMobile && count.isNotEmpty ? '$label $count${state.direct ? '' : '/$delivered'}' : label;
    return (icon: icon, text: text, label: label, count: count, readers: readers, delivered: delivered, flat: flat);
  }

  Widget _read(Tokens t, ReadState state) {
    const blue = Color(0xFF3EA6FF);
    final head = _readHead(state);
    final (:icon, :label, :count, :readers, :delivered, :flat) = (icon: head.icon, label: head.label, count: head.count, readers: head.readers, delivered: head.delivered, flat: head.flat);

    // Пока меню выезжает, пункты проезжают под неподвижным курсором: список открывается, когда оно встало
    final fly = _over && !flat && widget.opening.isCompleted;

    if (isMobile) {
      // Под раскрытым вложенным меню своя строка не видна: вместо неё — его шапка
      return Opacity(
        key: _readRow,
        opacity: _over ? 0 : 1,
        child: Press(
          radius: BorderRadius.circular(21),
          color: const Color(0x00000000),
          onTap: flat ? null : _expand,
          child: _row(t,
              active: false,
              icon: icon,
              label: Text(head.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 400, t.text, line: 22), textScaler: TextScaler.noScaling),
              trailing: flat ? null : Ic(AppIcon.next, size: 14, color: t.muted)),
        ),
      );
    }

    return MouseRegion(
      cursor: flat ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Stack(clipBehavior: Clip.none, children: [
        _row(
          t,
          active: _over && !flat,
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
        if (fly)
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
    final width = box == null || !box.hasSize ? MessageMenuState._minWidth : box.size.width;
    final right = box == null || !box.hasSize ? 0.0 : box.localToGlobal(Offset.zero).dx + width;
    return right + 190 < MediaQuery.sizeOf(context).width ? width - 12 : -187.0;
  }

  static String _when(int seconds) {
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000), now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final time = '${two(d.hour)}:${two(d.minute)}';
    return d.year == now.year && d.month == now.month && d.day == now.day ? time : '${two(d.day)}.${two(d.month)} $time';
  }

  Widget _readers(Tokens t, ReadState state, List<Map<String, dynamic>> readers, int delivered) {
    final muted = isMobile ? uiText(13, 400, t.muted, line: 17) : uiText(11, 400, t.muted, line: 14);
    return Container(
      width: isMobile ? null : 184,
      padding: const EdgeInsets.all(5),
      decoration: isMobile ? null : BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(16), boxShadow: t.popShadow),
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
