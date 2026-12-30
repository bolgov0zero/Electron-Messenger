// Состояния переписки: заготовки при загрузке, плашка запрета, приглашение и подсказка о счётчике.
import '../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../core/appearance.dart';
import '../core/models.dart';
import 'design/controls.dart';
import 'design/icons.dart';
import 'design/tokens.dart';

/// Кнопка-таблетка: основная (акцент) или вторичная.
class PillButton extends StatelessWidget {
  const PillButton(this.label, {super.key, required this.onTap, this.primary = false, this.background});

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        height: isMobile ? 44 : 36,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: primary ? Color.alphaBlend(Colors.white.withValues(alpha: hovered ? .08 : 0), t.accentFill) : (background ?? (hovered ? t.sel : t.hover)),
          borderRadius: BorderRadius.circular(isMobile ? 22 : 12),
        ),
        child: Center(widthFactor: 1, child: Text(label, style: uiText(isMobile ? 17 : 13, 600, primary ? Colors.white : t.text, line: 17), textScaler: TextScaler.noScaling)),
      ),
    );
  }
}

/// Серые заготовки пузырей, пока грузится история (.skeleton-wrap).
class FeedSkeleton extends StatefulWidget {
  const FeedSkeleton({super.key});

  @override
  State<FeedSkeleton> createState() => _FeedSkeletonState();
}

class _FeedSkeletonState extends State<FeedSkeleton> with SingleTickerProviderStateMixin {
  late final _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return AnimatedBuilder(
      animation: _shimmer,
      builder: (context, _) {
        // Блик бежит по каждой заготовке: background-size 200 % и сдвиг от 200 % до -200 %
        final shift = 2 - 4 * _shimmer.value;
        final gradient = LinearGradient(begin: Alignment(shift - 1, 0), end: Alignment(shift + 1, 0), colors: [t.hover, t.line, t.hover], tileMode: TileMode.repeated);
        Widget block(double width, double height, double radius) =>
            Container(width: width, height: height, decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(radius)));
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(children: [
            for (final (i, width) in const [200.0, 280.0, 160.0, 240.0, 120.0].indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  textDirection: i.isEven ? TextDirection.ltr : TextDirection.rtl,
                  children: [block(28, 28, 14), const SizedBox(width: 8), block(width, 44, 18)],
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// Плашка вместо поля ввода (.ro-banner).
class LockedBar extends StatelessWidget {
  const LockedBar(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      // На телефоне плашка уже лежит на стеклянной карточке
      decoration: isMobile ? null : BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Ic(AppIcon.lock, size: 16, color: t.muted),
        const SizedBox(width: 8),
        Flexible(child: Text(text, textAlign: TextAlign.center, style: uiText(13.5, 500, t.text2, line: 18), textScaler: TextScaler.noScaling)),
      ]),
    );
  }
}

/// Приглашение в группу другого сервера (.inv-bar).
class InviteBar extends StatelessWidget {
  const InviteBar({super.key, required this.chat, required this.onAccept, required this.onDecline});

  final Chat chat;
  final VoidCallback onAccept, onDecline;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final from = chat.invite?['from_name'] as String?;
    final kind = chat.type == 'room' ? 'комнату' : 'группу';
    final text = uiText(13.5, 400, t.text2, line: 19);
    if (isMobile) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(
            '${from != null && from.isNotEmpty ? '$from приглашает вас в $kind' : 'Вас приглашают в $kind'}. Пока вы не вступили, участников и сообщений не видно.',
            textAlign: TextAlign.center,
            style: uiText(15, 400, t.text, line: 20),
            textScaler: TextScaler.noScaling),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: PillButton('Отклонить', onTap: onDecline, background: t.text.withValues(alpha: .07))),
          const SizedBox(width: 10),
          Expanded(child: PillButton('Вступить', primary: true, onTap: onAccept)),
        ]),
      ]);
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: Text.rich(
            TextSpan(style: text, children: [
              if (from != null && from.isNotEmpty) ...[
                TextSpan(text: from, style: text.copyWith(color: t.text, fontWeight: FontWeight.w700, fontVariations: const [FontVariation('wght', 700)])),
                TextSpan(text: ' приглашает вас в $kind'),
              ] else
                TextSpan(text: 'Вас приглашают в $kind'),
              const TextSpan(text: '. Пока вы не вступили, участников и сообщений не видно.'),
            ]),
            textScaler: TextScaler.noScaling,
          ),
        ),
        const SizedBox(width: 14),
        PillButton('Отклонить', onTap: onDecline, background: t.sideBg),
        const SizedBox(width: 8),
        PillButton('Вступить', primary: true, onTap: onAccept),
      ]),
    );
  }
}

/// Подсказка в поле ввода о сообщениях без ответа (.dm-bar).
class SoftNote extends StatelessWidget {
  const SoftNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: Color.alphaBlend(t.text.withValues(alpha: .07), t.surf2), borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Ic(AppIcon.lock, size: 14, color: t.muted)),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: uiText(12.5, 400, t.text2, line: 17), textScaler: TextScaler.noScaling)),
      ]),
    );
  }
}

/// Узор фона переписки: плитка 680 точек, рисунок красится цветом темы с прозрачностью по степени заметности.
class ChatPattern extends StatelessWidget {
  const ChatPattern({super.key, this.pattern, this.level, this.tile = 680});

  /// По умолчанию — выбранные в настройках.
  final String? pattern;
  final int? level;
  final double tile;

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    final id = pattern ?? appearance.pattern;
    final alpha = (t.dark ? patternAlpha.dark : patternAlpha.light)[(level ?? appearance.patternLevel) - 1];
    final ink = (t.dark ? const Color(0xFFFFFFFF) : const Color(0xFF111318)).withValues(alpha: alpha);
    return IgnorePointer(
      child: Image.asset(
        'assets/patterns/$id.png',
        // Ширина картинки 960 точек, на экране плитка занимает [tile]
        scale: 960 / tile,
        repeat: ImageRepeat.repeat,
        alignment: Alignment.topLeft,
        fit: BoxFit.none,
        color: ink,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }
}
