// Запись голосового в поле ввода (voice.css): строка записи, замок над кнопкой, подсказка и сама кнопка.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/recording.dart';
import 'attachments.dart' show voiceTime;
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

/// Чем пишется голос; проверка без человека подставляет свой, чтобы не спрашивать доступ к микрофону.
Microphone Function() voiceMicrophone = SystemMicrophone.new;

Color dangerBg(Tokens t) => Color.lerp(t.sideBg, t.danger, t.dark ? .14 : .11)!;

/// Строка записи поверх поля: время и «Влево — отмена», после закрепления — корзина и живая волна.
class RecordBar extends StatefulWidget {
  const RecordBar(this.recording, {super.key});

  final VoiceRecording recording;

  @override
  State<RecordBar> createState() => _RecordBarState();
}

class _RecordBarState extends State<RecordBar> with TickerProviderStateMixin {
  late final _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
  late final _nudge = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _blink.dispose();
    _nudge.dispose();
    super.dispose();
  }

  // 0 → 1 → 0 за один круг, с плавными краями
  double _swing(double v) => (1 - cos(v * 2 * pi)) / 2;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final r = widget.recording;
    final hintColor = r.willCancel ? t.danger : t.text2;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(children: [
        if (r.locked) ...[
          Hover(
            onTap: r.cancel,
            builder: (context, hovered) => Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered ? dangerBg(t) : Colors.transparent, shape: BoxShape.circle),
              child: Ic(AppIcon.trash, size: 19, color: t.danger),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Padding(
          padding: EdgeInsets.only(left: r.locked ? 2 : 12, right: 4),
          child: FadeTransition(
            opacity: _blink.drive(Animatable<double>.fromCallback((v) => 1 - .65 * _swing(v))),
            child: Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(color: t.danger, shape: BoxShape.circle, boxShadow: [BoxShadow(color: dangerBg(t), spreadRadius: r.level * 7)]),
            ),
          ),
        ),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 40),
          child: Text(voiceTime(r.seconds),
              style: uiText(15, 600, t.text, line: 19).copyWith(fontFeatures: const [FontFeature.tabularFigures()]), textScaler: TextScaler.noScaling),
        ),
        const SizedBox(width: 6),
        if (r.locked)
          Expanded(child: SizedBox(height: 34, child: CustomPaint(painter: _LiveWave(List.of(r.samples), t.accentInk))))
        else
          Expanded(
            child: Transform.translate(
              offset: Offset(r.dx * .55, 0),
              child: ClipRect(
                child: Opacity(
                  opacity: max(.2, min(1, 1 + r.dx / 150)),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Row(children: [
                      AnimatedBuilder(
                        animation: _nudge,
                        builder: (context, child) => Transform.translate(offset: Offset(-4 * _swing(_nudge.value), 0), child: child),
                        child: Ic(AppIcon.chevronLeft, size: 16, color: hintColor),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(r.willCancel ? 'Отпустите для отмены' : 'Влево — отмена',
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.clip,
                            style: uiText(13.5, r.willCancel ? 600 : 400, hintColor, line: 18),
                            textScaler: TextScaler.noScaling),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// Живая волна: свежие отсчёты справа, пока их мало — точки
class _LiveWave extends CustomPainter {
  _LiveWave(this.samples, this.color);

  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0, gap = 3.0;
    final n = ((size.width + gap) / (bar + gap)).floor();
    final off = size.width - (n * (bar + gap) - gap);
    final paint = Paint();
    for (var i = 0; i < n; i++) {
      final k = samples.length - n + i;
      final h = k < 0 ? 3.0 : max(4.0, min(1.0, samples[k] * 1.15) * size.height * .95);
      paint.color = color.withValues(alpha: k < 0 ? .25 : 1);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(off + i * (bar + gap), (size.height - h) / 2, bar, h), const Radius.circular(1.5)), paint);
    }
  }

  @override
  bool shouldRepaint(_LiveWave old) => true;
}

/// Замок над кнопкой: тянуть вверх, чтобы закрепить запись.
class LockPill extends StatefulWidget {
  const LockPill(this.recording, {super.key});

  final VoiceRecording recording;

  @override
  State<LockPill> createState() => _LockPillState();
}

class _LockPillState extends State<LockPill> with SingleTickerProviderStateMixin {
  late final _rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final r = widget.recording;
    final on = r.holding && !r.locked;
    // Пока замка не видно, стрелка не крутится
    if (on && !_rise.isAnimating) _rise.repeat();
    if (!on) _rise.stop();
    final color = r.lockProgress >= 1 ? t.accentInk : t.text2;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 250),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: const Cubic(.32, .72, 0, 1),
          transform: on ? Matrix4.identity() : (Matrix4.translationValues(2, 29, 0)..scaleByDouble(.9, .9, 1, 1)),
          width: 44,
          height: 100,
          decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            Positioned(left: 0, right: 0, bottom: 0, height: 100 * r.lockProgress, child: ColoredBox(color: t.accentSoft)),
            Positioned(top: 13, left: 13, child: Ic(AppIcon.lock, size: 18, color: color)),
            Positioned(
              bottom: 11,
              left: 14,
              child: AnimatedBuilder(
                animation: _rise,
                builder: (context, child) => Transform.translate(offset: Offset(0, -2 * (1 - cos(_rise.value * 2 * pi))), child: child),
                child: Ic(AppIcon.chevronUp, size: 16, color: color),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Удерживаемая кнопка микрофона: увеличена, тянется за указателем, вокруг — кольцо по громкости.
class HeldMic extends StatelessWidget {
  const HeldMic(this.recording, {super.key});

  final VoiceRecording recording;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final r = recording;
    final base = r.willCancel ? t.danger : t.accentFill;
    final ring = r.willCancel ? 12.0 : 5 + r.level * 26;
    return Transform.translate(
      offset: Offset(r.dx * .5, r.dy * .5),
      child: Transform.scale(
        scale: 1.32,
        // Кольцо — отдельным слоем: у CSS скругление растёт вместе с ним, у BoxShadow — нет
        child: SizedBox(
          width: 48,
          height: 48,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: -ring,
              top: -ring,
              right: -ring,
              bottom: -ring,
              child: DecoratedBox(
                decoration: BoxDecoration(color: r.willCancel ? dangerBg(t) : t.accent.withValues(alpha: .2), borderRadius: BorderRadius.circular(12 + ring)),
              ),
            ),
            Positioned.fill(
              child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [base, r.willCancel ? Color.lerp(t.danger, Colors.black, .3)! : base],
            ),
            boxShadow: r.willCancel ? null : [cssShadow(0, 10, 28, t.accentFill.withValues(alpha: .45))],
          ),
          child: const Ic(AppIcon.mic, size: 21, color: Colors.white),
        ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Значок корзины, мелькающий при отмене записи.
class CancelFlash extends StatelessWidget {
  const CancelFlash(this.count, {super.key});

  /// Сколько отмен уже было: от нуля ничего не показывается.
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final t = Tokens.of(context);
    return IgnorePointer(
      child: Center(
        child: TweenAnimationBuilder<double>(
          key: ValueKey(count),
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 600),
          builder: (context, v, child) {
            final opacity = v < .35 ? v / .35 : (v < .7 ? 1.0 : (1 - v) / .3);
            final scale = v < .35 ? .3 + .95 * v / .35 : (v < .55 ? 1.25 - .25 * (v - .35) / .2 : 1 - .1 * max(0.0, v - .7) / .3);
            final turn = v < .35 || v > .9 ? 0.0 : (v < .55 ? -10 * (v - .35) / .2 : (v < .7 ? -10 + 18 * (v - .55) / .15 : 8 * (.9 - v) / .2));
            return Opacity(opacity: opacity.clamp(0, 1), child: Transform.rotate(angle: turn * pi / 180, child: Transform.scale(scale: scale, child: child)));
          },
          child: Ic(AppIcon.trash, size: 22, color: t.danger),
        ),
      ),
    );
  }
}

/// Подсказка над кнопкой («Слишком короткое — запись не отправлена»).
class VoiceHint extends StatelessWidget {
  const VoiceHint(this.text, {super.key, required this.on});

  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 250),
        child: AnimatedSlide(
          offset: Offset(0, on ? 0 : .3),
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutBack,
          child: Center(
            child: text.isEmpty
                ? const SizedBox.shrink()
                : Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(17), boxShadow: t.popShadow),
                    child: Center(
                      widthFactor: 1,
                      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(12.5, 600, t.text, line: 16), textScaler: TextScaler.noScaling),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
