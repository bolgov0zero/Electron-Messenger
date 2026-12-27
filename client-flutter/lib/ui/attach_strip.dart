// Полоса приложенных файлов над полем (#image-preview-bar) и подсветка окна при перетаскивании (#drag-overlay).
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/uploads.dart';
import 'design/controls.dart';
import 'design/emoji.dart' show Line;
import 'design/icons.dart';
import 'design/tokens.dart';

const _fileIcon = AppIcon('<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/>');
const _plusIcon = AppIcon('<path d="M12 5v14"/><path d="M5 12h14"/>');
const _crossIcon = AppIcon('<path d="M18 6 6 18"/><path d="m6 6 12 12"/>', stroke: 3.2);
const _imageIcon = AppIcon(
    '<rect width="18" height="18" x="3" y="3" rx="2" ry="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/>',
    stroke: 1.5);

class AttachStrip extends StatelessWidget {
  const AttachStrip({super.key, required this.uploads, required this.onAdd});

  final Uploads uploads;
  final VoidCallback onAdd;

  Widget _item(Tokens t, Upload upload, BuildContext context) {
    final source = upload.source;
    final density = MediaQuery.devicePixelRatioOf(context);
    final cache = (56 * density * 2).round();
    Widget file() => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Ic(_fileIcon, size: 22, color: t.accent),
          const SizedBox(height: 2),
          SizedBox(
            width: 52,
            child: Text(upload.name.length > 14 ? upload.name.substring(upload.name.length - 14) : upload.name,
                style: uiText(9, 400, t.muted, line: 12), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, textScaler: TextScaler.noScaling),
          ),
        ]);
    Widget thumb() {
      final provider = source.bytes != null ? MemoryImage(source.bytes!) as ImageProvider : FileImage(File(source.path!));
      return Image(image: ResizeImage(provider, width: cache), fit: BoxFit.cover, errorBuilder: (_, _, _) => file());
    }

    return Tooltip(
      message: upload.name,
      waitDuration: const Duration(milliseconds: 600),
      child: SizedBox(
        width: 56,
        height: 56,
        child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ColoredBox(color: t.surf2, child: upload.isImage && !upload.secret ? thumb() : file()),
          ),
          if (upload.state != UploadState.done)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ColoredBox(
                color: const Color(0x73000000),
                child: Stack(children: [
                  Center(
                    child: Text(upload.state == UploadState.processing ? '…' : '${upload.percent}%',
                        style: uiText(11, 600, Colors.white, line: 14), textScaler: TextScaler.noScaling),
                  ),
                  Positioned(left: 0, bottom: 0, height: 3, width: 56 * upload.percent / 100, child: const ColoredBox(color: Colors.white)),
                ]),
              ),
            ),
          Positioned(
            right: -5,
            top: -5,
            width: 18,
            height: 18,
            child: Semantics(
              button: true,
              label: 'Убрать',
              child: Hover(
                onTap: () => uploads.remove(upload.id),
                builder: (context, hovered) => DecoratedBox(
                  decoration: BoxDecoration(color: t.text, borderRadius: BorderRadius.circular(8)),
                  child: Center(child: Ic(_crossIcon, size: 10, color: t.appBg)),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return Container(
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(12)),
      child: Stack(children: [
        Positioned(left: 7, top: 7, bottom: 7, width: 3, child: DecoratedBox(decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(2)))),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Line(uploads.title, uiText(12, 700, t.accent, line: 16)),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(0, 6, 6, 2),
                  child: Row(children: [
                    for (final (i, upload) in uploads.items.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _item(t, upload, context),
                    ],
                    if (uploads.items.length < maxAttach && uploads.sealedFor == null) ...[
                      const SizedBox(width: 8),
                      Semantics(
                        button: true,
                        label: 'Добавить ещё',
                        child: Hover(
                          onTap: onAdd,
                          builder: (context, hovered) => CustomPaint(
                            foregroundPainter: _Dashed(t.line),
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(color: hovered ? t.hover : null, borderRadius: BorderRadius.circular(9)),
                              child: Center(child: Ic(_plusIcon, size: 22, color: t.accent)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: 'Убрать вложение',
              child: Hover(
                onTap: uploads.clear,
                builder: (context, hovered) => Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: t.surf2, borderRadius: BorderRadius.circular(12)),
                  child: Ic(AppIcon.close, size: 18, color: hovered ? t.text : t.text2),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Пунктирная рамка.
class _Dashed extends CustomPainter {
  _Dashed(this.color, {this.width = 1.5, this.radius = 9, this.dash = 4.5});

  final Color color;
  final double width, radius, dash;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(width / 2), Radius.circular(radius)));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += dash * 2) {
        canvas.drawPath(metric.extractPath(at, at + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed old) => old.color != color;
}

/// Подсветка всего окна, пока над ним тащат файлы.
class DropHint extends StatelessWidget {
  const DropHint({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Tokens.of(context);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: CustomPaint(
          foregroundPainter: _Dashed(t.accent, width: 3, radius: 22, dash: 6),
          child: DecoratedBox(
            decoration: BoxDecoration(color: t.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(22)),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 26),
                decoration: BoxDecoration(color: t.sideBg, borderRadius: BorderRadius.circular(22), boxShadow: t.popShadow),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Ic(_imageIcon, size: 48, color: t.accentInk),
                  const SizedBox(height: 12),
                  Text('Отпустите для отправки', style: uiText(15, 600, t.accentInk, line: 19), textScaler: TextScaler.noScaling),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
