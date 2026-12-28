// На обычном экране картинка, вставшая между пикселями, расплывается: двигаем её на целый пиксель.
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// На сколько сдвинуть рисунок, чтобы [box] встал ровно по пикселям экрана.
/// Повёрнутый или растянутый (анимация) не двигаем.
Offset pixelSnap(RenderBox box, double dpr) {
  final m = box.getTransformTo(null).storage;
  if (m[0] != 1 || m[5] != 1 || m[1] != 0 || m[4] != 0) return Offset.zero;
  double snap(double v) => (v * dpr).roundToDouble() / dpr - v;
  return Offset(snap(m[12]), snap(m[13]));
}

class PixelSnap extends SingleChildRenderObjectWidget {
  const PixelSnap({super.key, required this.dpr, required super.child});

  final double dpr;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPixelSnap(dpr);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderPixelSnap).dpr = dpr;
}

class _RenderPixelSnap extends RenderProxyBox {
  _RenderPixelSnap(this._dpr);

  double _dpr;
  set dpr(double value) {
    if (value == _dpr) return;
    _dpr = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) => super.paint(context, offset + pixelSnap(this, _dpr));
}
