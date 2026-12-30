// Настоящие части iOS (ios/Runner/Native.swift): стекло, панель вкладок, переключатель, кнопки шапки,
// меню и подтверждения. Там, где их нет (проверки, телефонный вид в окне на компьютере), остаётся своя
// отрисовка.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/icons.dart';

/// Есть ли системные части.
final bool nativeUi = Platform.isIOS;

/// Основа страницы, открывающейся поверх другой. Без неё Flutter во время перехода теряет нарисованное там, где под
/// страницей лежит системная часть прежней (панель вкладок): вместо содержимого — пустота.
class NativeBase extends StatelessWidget {
  const NativeBase({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!nativeUi) return child;
    // Основа идёт первой: и фон страницы, и всё на нём рисуются уже над ней
    return Stack(fit: StackFit.expand, children: [const NativePart('app/anchor', params: {}), child]);
  }
}

/// Часть экрана средствами iOS. [params] пересылаются при каждом изменении; [onEvent] — нажатия и выбор.
/// Без [touch] касания проходят сквозь неё к Flutter.
class NativePart extends StatefulWidget {
  const NativePart(this.type, {super.key, required this.params, this.onEvent, this.touch = false});

  final String type;
  final Map<String, Object?> params;
  final void Function(String event, Object? value)? onEvent;
  final bool touch;

  @override
  State<NativePart> createState() => _NativePartState();
}

class _NativePartState extends State<NativePart> {
  MethodChannel? _channel;
  late String _sent = jsonEncode(widget.params);

  static final _claim = <Factory<OneSequenceGestureRecognizer>>{Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)};

  void _created(int id) {
    _channel = MethodChannel('app/native/$id')
      ..setMethodCallHandler((call) async {
        widget.onEvent?.call(call.method, call.arguments);
      });
    // Пока создавалась, настройки могли смениться
    if (_sent != jsonEncode(widget.params)) _send();
  }

  void _send() {
    _sent = jsonEncode(widget.params);
    _channel?.invokeMethod<void>('update', widget.params);
  }

  @override
  void didUpdateWidget(NativePart old) {
    super.didUpdateWidget(old);
    if (_channel != null && _sent != jsonEncode(widget.params)) _send();
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = UiKitView(
      viewType: widget.type,
      creationParams: widget.params,
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: _created,
      hitTestBehavior: widget.touch ? PlatformViewHitTestBehavior.opaque : PlatformViewHitTestBehavior.transparent,
      gestureRecognizers: widget.touch ? _claim : null,
    );
    return widget.touch ? view : IgnorePointer(child: view);
  }
}

// MARK: - системные значки

/// Размер, в котором значки берутся у системы; показываются уменьшенными.
const _source = 40.0;
final _symbols = <String, ({ui.Image image, double width, double height})>{};

/// Взять картинки всех значков до первого кадра: иначе каждый впервые появлялся бы с задержкой в кадр.
Future<void> loadSymbols(Set<String> names) async {
  if (!nativeUi) return;
  final all = await _channel.invokeListMethod<Map<Object?, Object?>>('symbols', {'names': names.toList(), 'size': _source, 'scale': 3.0});
  for (final one in all ?? const <Map<Object?, Object?>>[]) {
    final codec = await ui.instantiateImageCodec(one['data']! as Uint8List);
    final frame = await codec.getNextFrame();
    _symbols[one['name']! as String] = (image: frame.image, width: (one['width']! as num).toDouble(), height: (one['height']! as num).toDouble());
  }
}

/// Системный значок [name] на месте своего значка стороной [size]; null — такого нет. Пропорции у значков свои,
/// как в системе, поэтому широкие чуть выходят за квадрат, не сдвигая соседей.
Widget? symbolImage(String name, {required double size, required Color color}) {
  final symbol = _symbols[name];
  if (symbol == null) return null;
  final k = size * .8 / _source;
  // Рамка снимает и наименьший размер: с ним значок растягивался бы до квадрата, и узкие становились широкими
  return OverflowBox(
    minWidth: 0,
    minHeight: 0,
    maxWidth: double.infinity,
    maxHeight: double.infinity,
    child: RawImage(
      image: symbol.image,
      width: symbol.width * k,
      height: symbol.height * k,
      fit: BoxFit.fill,
      color: color,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
    ),
  );
}

/// Значок, названный по системному имени ([name]); где системы нет — свой [fallback].
class SfSymbol extends StatelessWidget {
  const SfSymbol(this.name, this.fallback, {super.key, required this.color, this.size = 22});

  final String? name;
  final AppIcon fallback;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size * 1.4,
        height: size * 1.25,
        child: Center(child: SizedBox.square(dimension: size, child: (name == null ? null : symbolImage(name!, size: size, color: color)) ?? Ic(fallback, size: size, color: color))),
      );
}

// MARK: - меню и подтверждения

const _channel = MethodChannel('app/native');
var _touch = Offset.zero;

/// Запоминать место последнего касания: у него открываются системные меню.
void trackTouches() {
  if (!nativeUi) return;
  GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
    if (event is PointerDownEvent) _touch = event.position;
  });
}

List<double> get _anchor => [_touch.dx - 22, _touch.dy - 22, 44, 44];

/// Системное меню. [items] — словари label, symbol, id, danger, checked, children. Ответ: номер выбранного,
/// -1 — закрыли без выбора, null — так открыть нельзя (старая система).
Future<int?> nativeMenu(List<Map<String, Object?>> items, {String? title, required bool dark}) =>
    _channel.invokeMethod<int>('menu', {'items': items, 'title': title, 'dark': dark, 'anchor': _anchor});

/// Системное окно или подтверждение у места касания ([sheet]). Ответ — номер кнопки из [actions], -1 — отмена.
Future<int> nativeAlert({String? title, String? message, required List<({String label, bool danger})> actions, bool sheet = false, required bool dark}) async =>
    await _channel.invokeMethod<int>('alert', {
      'title': title,
      'message': message,
      'sheet': sheet,
      'dark': dark,
      'anchor': _anchor,
      'actions': [for (final a in actions) {'label': a.label, 'danger': a.danger}],
    }) ??
    -1;
