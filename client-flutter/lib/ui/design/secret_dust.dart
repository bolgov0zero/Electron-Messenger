// Скрытый текст под облачком частиц, как в клиенте (fmt.js, spLoop). Пыль подобрана по записи Telegram: треть точек
// почти стоит, остальные живут 0,2–0,8 с, ползут 1,5–4,5 px/с и возникают в новом месте. Края не режутся: пыль шире
// строки, а прозрачность падает за границей скруглённой «капсулы» вокруг текста.
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

const _padX = 9.0, _padY = 6.0, _soft = 8.0;
const _reveal = Duration(milliseconds: 450);

class SecretDust extends StatefulWidget {
  const SecretDust({super.key, required this.text, required this.style, required this.open, required this.onTap, required this.onRevealed});

  final String text;
  final TextStyle style;
  /// Секрет открывают: пыль гаснет, текст проявляется.
  final bool open;
  final VoidCallback onTap, onRevealed;

  @override
  State<SecretDust> createState() => _SecretDustState();
}

class _SecretDustState extends State<SecretDust> with TickerProviderStateMixin {
  final _cloud = _Cloud();
  late final _fade = AnimationController(vsync: this, duration: _reveal);
  Ticker? _ticker;
  var _last = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // «Уменьшить движение»: пыль рисуется один раз и стоит
    if (reduceMotion(context)) {
      _ticker?.dispose();
      _ticker = null;
    } else {
      _ticker ??= createTicker((elapsed) {
        _cloud.advance((elapsed - _last).inMicroseconds / 1e6);
        _last = elapsed;
      })..start();
    }
  }

  @override
  void didUpdateWidget(SecretDust old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) {
      _fade.forward(from: 0).whenComplete(() {
        if (mounted) widget.onRevealed();
      });
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _fade.dispose();
    _cloud.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.style.color!;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _fade,
          builder: (context, _) => CustomPaint(
            foregroundPainter: _DustPainter(_cloud, color.withValues(alpha: color.a * (1 - _fade.value)), MediaQuery.devicePixelRatioOf(context)),
            child: Text(widget.text, style: widget.style.copyWith(color: color.withValues(alpha: color.a * _fade.value)), textScaler: TextScaler.noScaling),
          ),
        ),
      ),
    );
  }
}

class _Dot {
  _Dot(this.slow);

  final bool slow;
  double x = 0, y = 0, vx = 0, vy = 0, life = 1, age = 0, alpha = 1;
}

/// Частицы одного секрета. Размер текста известен только при отрисовке, поэтому заводятся они там.
class _Cloud extends ChangeNotifier {
  final _random = Random();
  final dots = <_Dot>[];
  Size _size = Size.zero;

  void advance(double seconds) {
    final dt = seconds.clamp(0.0, .05);
    for (final p in dots) {
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.age += dt;
      if (p.age >= p.life || softness(p.x, p.y) < .03) _spawn(p, fresh: false);
    }
    notifyListeners();
  }

  void fit(Size size) {
    if (size == _size) return;
    _size = size;
    dots.clear();
    final count = max(24, (size.width * size.height / 5.2).round());
    for (var i = 0; i < count; i++) {
      final dot = _Dot(_random.nextDouble() < .34);
      _spawn(dot, fresh: true);
      dots.add(dot);
    }
  }

  /// 1 внутри капсулы вокруг текста и плавно до 0 за её краем.
  double softness(double x, double y) {
    final hx = _size.width / 2 + 1, hy = _size.height / 2, r = min(hx, hy);
    final qx = (x - _size.width / 2).abs() - (hx - r), qy = (y - _size.height / 2).abs() - (hy - r);
    final outsideX = max(qx, 0.0), outsideY = max(qy, 0.0);
    final d = sqrt(outsideX * outsideX + outsideY * outsideY) + min(max(qx, qy), 0.0) - r;
    if (d <= 0) return 1;
    final f = 1 - d / _soft;
    return f > 0 ? f * f : 0;
  }

  void _spawn(_Dot p, {required bool fresh}) {
    var tries = 0;
    do {
      p.x = -_padX + _random.nextDouble() * (_size.width + _padX * 2);
      p.y = -_padY + _random.nextDouble() * (_size.height + _padY * 2);
    } while (softness(p.x, p.y) < .3 && tries++ < 40);
    final speed = p.slow ? _random.nextDouble() * .05 : 1.5 + _random.nextDouble() * 3, angle = _random.nextDouble() * 6.283;
    p.vx = cos(angle) * speed;
    p.vy = sin(angle) * speed;
    p.life = p.slow ? 20 + _random.nextDouble() * 30 : .2 + _random.nextDouble() * .6;
    p.age = fresh ? _random.nextDouble() * p.life : 0;
    p.alpha = .55 + _random.nextDouble() * .45;
  }
}

class _DustPainter extends CustomPainter {
  _DustPainter(this.cloud, this.color, this.pixelRatio) : super(repaint: cloud);

  final _Cloud cloud;
  final Color color;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    cloud.fit(size);
    final paint = Paint()..isAntiAlias = false;
    for (final p in cloud.dots) {
      // Точка появляется и гаснет плавно: первые и последние 0,2 с жизни (у короткой — пятая часть)
      final edge = min(.2, p.life * .2), shown = min(1.0, min(p.age / edge, (p.life - p.age) / edge));
      final alpha = color.a * p.alpha * cloud.softness(p.x, p.y) * max(shown, 0.0);
      if (alpha <= 0) continue;
      paint.color = color.withValues(alpha: alpha);
      // По целым пикселям: точки чёткие
      canvas.drawRect(Rect.fromLTWH((p.x * pixelRatio).round() / pixelRatio, (p.y * pixelRatio).round() / pixelRatio, 1, 1), paint);
    }
  }

  @override
  bool shouldRepaint(_DustPainter old) => old.color != color || old.pixelRatio != pixelRatio;
}
