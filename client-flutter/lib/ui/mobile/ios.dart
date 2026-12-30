// Общие приёмы iOS для телефонного интерфейса: листы снизу вместо окон, системные меню и подтверждения,
// отклик на касание и тактильный щелчок. Всё, что на компьютере открывается у указателя или карточкой
// посередине, на телефоне идёт отсюда.
import 'panel.dart';
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDatePicker, CupertinoDatePickerMode, CupertinoSheetRoute, CupertinoSheetTransition, CupertinoTheme, showCupertinoDialog, showCupertinoModalPopup;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/icons.dart';
import '../design/tokens.dart';
import '../settings/kit.dart' show IosGrouped;
import 'glass.dart';
import 'native.dart';
import 'symbols.dart';

/// Лёгкий щелчок: выбор из меню, переключение, смахивание до действия.
void tick() => unawaited(HapticFeedback.selectionClick());

/// Ощутимый толчок: открылось меню по долгому нажатию.
void bump() => unawaited(HapticFeedback.mediumImpact());

/// Спрятать клавиатуру.
void hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

/// Нажимаемая область: пока палец на ней, она подсвечена, как строка в iOS.
class Press extends StatefulWidget {
  const Press({super.key, required this.child, this.onTap, this.onLongPress, this.color, this.radius = BorderRadius.zero, this.dim = false});

  final Widget child;
  final VoidCallback? onTap, onLongPress;

  /// Фон в покое; без него — прозрачный.
  final Color? color;
  final BorderRadius radius;

  /// Для значков и текста-кнопок: не подсвечивать фон, а приглушать, как кнопки в шапке.
  final bool dim;

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  var _down = false;

  void _set(bool value) {
    if (_down != value && mounted) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _set(false);
              bump();
              widget.onLongPress!();
            },
      // Кнопки (значки, капсулы) чуть сжимаются и приглушаются, отпущенные — пружинят
      child: widget.dim
          ? AnimatedScale(
              scale: _down ? .93 : 1,
              duration: Duration(milliseconds: _down ? 90 : 380),
              curve: _down ? Curves.easeOut : Curves.easeOutBack,
              child: AnimatedOpacity(duration: Duration(milliseconds: _down ? 0 : 220), opacity: _down ? .45 : 1, child: widget.child),
            )
          : AnimatedContainer(
              duration: Duration(milliseconds: _down ? 0 : 300),
              decoration: BoxDecoration(
                  color: _down ? Color.alphaBlend(t.text.withValues(alpha: t.dark ? .1 : .08), widget.color ?? t.sideBg) : widget.color, borderRadius: widget.radius),
              child: widget.child,
            ),
    );
  }
}

/// Кнопка шапки: круг из стекла 44 точки; внутри [GlassGroup] — без своего круга.
class NavButton extends StatelessWidget {
  const NavButton(this.icon, {super.key, required this.onTap, this.size = 22, this.color, this.child, this.symbol, this.title});

  final AppIcon icon;
  final VoidCallback onTap;
  final double size;
  final Color? color;
  final Widget? child;

  /// Что показать системе, когда вместо [icon] своё содержимое ([child]): значок или пара букв.
  final String? symbol, title;

  /// Как эту кнопку показать системе.
  // Один кегль на все кнопки шапки, как у системных: широкие значки (камера) иначе выглядят крупнее соседей
  Map<String, Object?> get spec => {'symbol': title == null ? symbol ?? symbolOf(icon) : null, 'title': title, 'size': 16, 'color': color?.toARGB32()};

  @override
  Widget build(BuildContext context) {
    if (nativeUi && !GlassGroup.of(context) && (child == null || symbol != null || title != null)) {
      return SizedBox(
        width: 44,
        height: 44,
        child: NativePart('app/buttons', touch: true, params: {'dark': Tokens.of(context).dark, 'items': [spec]}, onEvent: (_, _) => onTap()),
      );
    }
    final grouped = GlassGroup.of(context);
    final face = SizedBox(
        width: grouped ? 40 : 44, height: 44, child: Center(child: child ?? Ic(icon, size: size, color: color ?? Tokens.of(context).text)));
    return grouped ? Press(dim: true, onTap: onTap, child: face) : GlassButton(onTap: onTap, child: face);
  }
}

/// Пункт системного меню.
class SheetAction {
  const SheetAction(this.label, this.run, {this.icon, this.danger = false, this.checked = false}) : children = null;

  /// Пункт с вложенным меню.
  const SheetAction.menu(this.label, List<SheetAction> this.children, {this.icon})
      : run = _nothing,
        danger = false,
        checked = false;

  final String label;
  final AppIcon? icon;
  final bool danger, checked;
  final FutureOr<void> Function() run;
  final List<SheetAction>? children;

  static void _nothing() {}
}

/// Системное меню iOS; false — на этой системе так нельзя.
Future<bool> _systemMenu(BuildContext context, List<SheetAction> actions, String? title) async {
  final leaves = <SheetAction>[];
  List<Map<String, Object?>> items(List<SheetAction> list) => [
        for (final a in list)
          {
            'label': a.label,
            'symbol': a.icon == null ? null : symbolOf(a.icon!),
            'danger': a.danger,
            'checked': a.checked,
            if (a.children != null) 'children': items(a.children!) else 'id': (leaves..add(a)).length - 1,
          },
      ];
  final picked = await nativeMenu(items(actions), title: title, dark: Tokens.of(context).dark);
  if (picked == null) return false;
  if (picked >= 0) {
    tick();
    await leaves[picked].run();
  }
  return true;
}

/// Меню снизу: действия на стеклянной карточке и отдельной капсулой «Отмена».
Future<void> showActions(BuildContext context, List<SheetAction> actions, {String? title, String? message}) async {
  hideKeyboard();
  if (nativeUi && await _systemMenu(context, actions, title ?? message)) return;
  if (!context.mounted) return;
  final picked = await Navigator.of(context, rootNavigator: true).push<SheetAction>(_MenuRoute<SheetAction>(
    builder: (context) {
      final t = Tokens.of(context);
      final media = MediaQuery.of(context);
      Widget row(SheetAction a) => Press(
            radius: BorderRadius.circular(26),
            color: const Color(0x00000000),
            onTap: () => Navigator.of(context).pop(a),
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(children: [
                  if (a.icon != null) ...[Ic(a.icon!, size: 22, color: a.danger ? t.danger : t.text), const SizedBox(width: 14)],
                  Expanded(
                    child: Text(a.label,
                        textAlign: a.icon == null ? TextAlign.center : TextAlign.start,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: uiText(17, a.icon == null ? 600 : 400, a.danger ? t.danger : t.text, line: 22),
                        textScaler: TextScaler.noScaling),
                  ),
                  if (a.checked) Ic(AppIcon.check, size: 18, color: t.accentInk),
                ]),
              ),
            ),
          );
      return Padding(
        padding: EdgeInsets.fromLTRB(8, media.padding.top + 8, 8, media.padding.bottom > 0 ? media.padding.bottom - 8 : 8),
        child: Material(
          type: MaterialType.transparency,
          child: Glass(
            radius: kAlertRadius,
            opacity: .9,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null || message != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                    child: Column(children: [
                      if (title != null) Text(title, textAlign: TextAlign.center, style: uiText(13, 600, t.muted, line: 18), textScaler: TextScaler.noScaling),
                      if (message != null) Text(message, textAlign: TextAlign.center, style: uiText(13, 400, t.muted, line: 18), textScaler: TextScaler.noScaling),
                    ]),
                  ),
                Flexible(
                  child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final a in actions) row(a)])),
                ),
                const SizedBox(height: 6),
                Press(
                  radius: BorderRadius.circular(26),
                  color: t.text.withValues(alpha: t.dark ? .1 : .06),
                  onTap: () => Navigator.of(context).pop(),
                  child: SizedBox(height: 52, child: Center(child: Text('Отмена', style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling))),
                ),
              ]),
            ),
          ),
        ),
      );
    },
  ));
  if (picked != null) {
    tick();
    final children = picked.children;
    if (children != null) {
      if (context.mounted) await showActions(context, children, title: picked.label);
    } else {
      await picked.run();
    }
  }
}

/// Меню снизу: выезжает и «распускается» пружиной, уходит быстро.
class _MenuRoute<T> extends PopupRoute<T> {
  _MenuRoute({required this.builder});

  final WidgetBuilder builder;

  @override
  Color get barrierColor => const Color(0x4D000000);

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Отмена';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 240);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final grow = CurvedAnimation(parent: animation, curve: const Cubic(.3, 1.22, .45, 1), reverseCurve: Curves.easeInCubic);
    return Align(
      alignment: Alignment.bottomCenter,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 1.1), end: Offset.zero).animate(grow),
        child: ScaleTransition(scale: Tween<double>(begin: .9, end: 1).animate(grow), alignment: Alignment.bottomCenter, child: builder(context)),
      ),
    );
  }
}

/// Подтверждение. Разрушительное — меню снизу с красной кнопкой, обычное — системное окно.
Future<bool> iosConfirm(BuildContext context, String text, {required String ok, required bool danger}) async {
  hideKeyboard();
  if (danger && nativeUi) {
    return await nativeAlert(message: text, actions: [(label: ok, danger: true)], sheet: true, dark: Tokens.of(context).dark) == 0;
  }
  if (danger) {
    var yes = false;
    await showActions(context, [SheetAction(ok, () => yes = true, danger: true)], message: text);
    return yes;
  }
  return iosAlert(context, text, ok: ok);
}

/// Системное окно iOS 26: заголовок и текст слева, снизу две капсулы. [detail] — моноширинная строка (адрес).
Future<bool> iosAlert(BuildContext context, String text, {required String ok, String? title, String? detail}) async {
  hideKeyboard();
  if (nativeUi) {
    final picked = await nativeAlert(
        title: title, message: detail == null ? text : '$text\n\n$detail', actions: [(label: ok, danger: false)], dark: Tokens.of(context).dark);
    return picked == 0;
  }
  final result = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) {
      final t = Tokens.of(context);
      Widget button(String label, bool value, {bool main = false}) => Expanded(
            child: Press(
              dim: true,
              onTap: () => Navigator.of(context).pop(value),
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: ShapeDecoration(color: main ? t.accentFill : t.text.withValues(alpha: t.dark ? .12 : .07), shape: const StadiumBorder()),
                child: Text(label, maxLines: 1, style: uiText(17, 600, main ? Colors.white : t.text, line: 22), textScaler: TextScaler.noScaling),
              ),
            ),
          );
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(36),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Material(
              type: MaterialType.transparency,
              child: Glass(
                radius: kAlertRadius,
                opacity: .92,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 8, 6, 18),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                        if (title != null) ...[Text(title, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling), const SizedBox(height: 6)],
                        Text(text, style: uiText(title == null ? 17 : 15, 400, t.text, line: title == null ? 23 : 20), textScaler: TextScaler.noScaling),
                        if (detail != null) ...[
                          const SizedBox(height: 10),
                          Text(detail, maxLines: 4, overflow: TextOverflow.ellipsis, style: monoText(13, t.muted, line: 18), textScaler: TextScaler.noScaling),
                        ],
                      ]),
                    ),
                    Row(children: [button('Отмена', false), const SizedBox(width: 10), button(ok, true, main: true)]),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  return result ?? false;
}

/// Лист с большими верхними углами iOS 26 — вместе с тем, что отъезжает под ним.
class _SheetRoute<T> extends CupertinoSheetRoute<T> {
  _SheetRoute({required super.scrollableBuilder}) : super(showDragHandle: true);

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _behind;
}

/// Экран под листом: опускается, уменьшается и темнеет (как у системного листа Flutter, но углы крупные).
Widget? _behind(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, bool allowSnapshotting, Widget? child) {
  if (CupertinoSheetRoute.hasParentSheet(context)) {
    return CupertinoSheetTransition.delegateTransition(context, animation, secondaryAnimation, allowSnapshotting, child);
  }
  final linear = Navigator.of(context).userGestureInProgress;
  final curved = CurvedAnimation(
      parent: secondaryAnimation, curve: linear ? Curves.linear : Curves.linearToEaseOut, reverseCurve: linear ? Curves.linear : Curves.easeInToLinear);
  final slide = curved.drive(Tween<Offset>(begin: Offset.zero, end: const Offset(0, .07)));
  final scale = curved.drive(Tween<double>(begin: 1, end: 1 - .0835));
  final shade = curved.drive(Tween<double>(begin: 0, end: .10));
  // У экрана с вырезом углы и в начале скруглены, как сам телефон
  final device = MediaQuery.viewPaddingOf(context).top * .9;
  final radius = curved.drive(Tween<double>(begin: device > 20 ? device : 0, end: kSheetRadius));
  curved.dispose();
  final over = CupertinoTheme.brightnessOf(context) == Brightness.dark ? const Color(0xFFC8C8C8) : const Color(0xFF000000);
  return Stack(children: [
    AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(statusBarBrightness: Brightness.dark, statusBarIconBrightness: Brightness.light),
      child: SizedBox(height: MediaQuery.sizeOf(context).height * .08, width: double.infinity),
    ),
    SlideTransition(
      position: slide,
      child: ScaleTransition(
        scale: scale,
        // Фильтр при масштабе слил бы слой в картинку — системные части под ним пропали бы
        filterQuality: nativeUi ? null : FilterQuality.medium,
        alignment: Alignment.topCenter,
        child: AnimatedBuilder(
          animation: radius,
          builder: (context, _) => ClipRSuperellipse(
            borderRadius: secondaryAnimation.isDismissed ? BorderRadius.zero : BorderRadius.circular(radius.value),
            child: child == null || secondaryAnimation.isDismissed
                ? child
                : Stack(children: [child, Positioned.fill(child: IgnorePointer(child: FadeTransition(opacity: shade, child: ColoredBox(color: over))))]),
          ),
        ),
      ),
    ),
  ]);
}

/// Лист снизу вместо окна посередине. Обычно — панель по высоте содержимого (или долей экрана [fraction]);
/// [large] — большой лист на весь экран, под которым приложение отъезжает вглубь (профиль, группа).
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder, {bool large = false, double? fraction, bool grouped = false}) {
  hideKeyboard();
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!large) return navigator.push<T>(PanelRoute<T>(builder: builder, fraction: fraction, grouped: grouped));
  return navigator.push<T>(_SheetRoute<T>(
    scrollableBuilder: (context, controller) {
      final media = MediaQuery.of(context);
      return ClipRSuperellipse(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(kSheetRadius)),
        child: Surface(
          radius: kSheetRadius,
          // Большой лист — страница сгруппированных списков, как карточка контакта
          color: Tokens.of(context).surf2,
          child: Padding(
            // Над клавиатурой и над полоской внизу
            padding: EdgeInsets.only(top: 14, bottom: media.viewInsets.bottom > 0 ? media.viewInsets.bottom : media.padding.bottom),
            // Список внутри листа, долистанный до верха, дальше тянет сам лист вниз
            child: PrimaryScrollController(
                controller: controller,
                child: MediaQuery.removePadding(context: context, removeTop: true, removeBottom: true, child: IosGrouped(child: Builder(builder: builder)))),
          ),
        ),
      );
    },
  ));
}

/// Подтверждение в шапке листа, как в iOS 26: цветной круг с галочкой напротив крестика.
class DoneButton extends StatelessWidget {
  const DoneButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Semantics(
      button: true,
      label: 'Готово',
      child: Press(
        dim: true,
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: onTap == null ? .35 : 1,
          child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: ShapeDecoration(color: t.accentFill, shape: const CircleBorder()),
              child: const Ic(AppIcon.check, size: 22, color: Colors.white)),
        ),
      ),
    );
  }
}

/// Отметка выбора в списках iOS: кружок, у выбранного — залитый с галочкой.
class CheckCircle extends StatelessWidget {
  const CheckCircle(this.on, {super.key});

  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: on ? t.accentFill : null, border: on ? null : Border.all(color: t.text.withValues(alpha: .25), width: 1.5)),
      child: on ? const Ic(AppIcon.check, size: 14, color: Colors.white) : null,
    );
  }
}

/// Выбор времени системным колесом; минуты от полуночи, null — закрыли без выбора.
Future<int?> pickTime(BuildContext context, int minutes, {required String title}) {
  var value = minutes;
  return showCupertinoModalPopup<int>(
    context: context,
    builder: (context) {
      final t = Tokens.of(context);
      final bottom = MediaQuery.paddingOf(context).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, bottom > 0 ? bottom - 8 : 8),
        child: Material(
          type: MaterialType.transparency,
          child: Glass(
            radius: kAlertRadius,
            opacity: .94,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  const SizedBox(width: 44),
                  Expanded(child: Text(title, textAlign: TextAlign.center, style: uiText(17, 600, t.text, line: 22), textScaler: TextScaler.noScaling)),
                  DoneButton(onTap: () => Navigator.of(context).pop(value)),
                ]),
                SizedBox(
                  height: 200,
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.time,
                    use24hFormat: true,
                    initialDateTime: DateTime(2000, 1, 1, minutes ~/ 60, minutes % 60),
                    onDateTimeChanged: (d) => value = d.hour * 60 + d.minute,
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    },
  );
}
