// Проба ленты: окно в 320 сообщений с фото, догрузка истории вверх без скачка, время кадров.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class _Msg {
  _Msg(this.id, this.text, this.mine, this.image);
  final int id;
  final String text;
  final bool mine;
  final int? image;
}

final _words = 'созвон переносим на половину четвёртого отчёт готов посмотри пожалуйста до вечера спасибо ссылка в чате 👍 🔥'.split(' ');

_Msg _make(int id) {
  final r = Random(id);
  final text = List.generate(1 + r.nextInt(30), (_) => _words[r.nextInt(_words.length)]).join(' ');
  return _Msg(id, text, r.nextInt(3) == 0, r.nextInt(6) == 0 ? r.nextInt(8) : null);
}

/// Картинки настоящие (PNG), чтобы в замер попадало их декодирование.
Future<List<MemoryImage>> _makeImages() async {
  final out = <MemoryImage>[];
  for (var i = 0; i < 8; i++) {
    final w = 720, h = 400 + i * 60;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = HSLColor.fromAHSL(1, i * 45, .55, .55).toColor());
    final r = Random(i);
    for (var k = 0; k < 400; k++) {
      canvas.drawCircle(Offset(r.nextDouble() * w, r.nextDouble() * h), 4 + r.nextDouble() * 30, Paint()..color = Colors.white.withValues(alpha: r.nextDouble() * .25));
    }
    final image = await recorder.endRecording().toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    out.add(MemoryImage(data!.buffer.asUint8List()));
    image.dispose();
  }
  return out;
}

class FeedProbe extends StatefulWidget {
  const FeedProbe({super.key});

  @override
  State<FeedProbe> createState() => _FeedProbeState();
}

class _FeedProbeState extends State<FeedProbe> {
  static const _window = 320, _page = 50;

  final _scroll = ScrollController();
  // Лента перевёрнута: нулевой элемент — самое новое сообщение, догрузка добавляет в конец и ничего не сдвигает
  final _messages = <_Msg>[for (var id = 10000; id > 10000 - _page; id--) _make(id)];
  List<MemoryImage>? _images;
  final _frames = <double>[];
  String _stats = '';
  bool _auto = false;

  @override
  void initState() {
    super.initState();
    _makeImages().then((v) {
      if (!mounted) return;
      setState(() => _images = v);
      // Замер без участия человека
      if (Platform.environment['PROBE_AUTO'] == '1') Future<void>.delayed(const Duration(seconds: 1), _run);
      if (Platform.environment['PROBE_STEADY'] == '1') Future<void>.delayed(const Duration(seconds: 2), _steady);
    });
    _scroll.addListener(_loadMore);
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_auto) return;
    _frames.addAll(timings.map((t) => t.totalSpan.inMicroseconds / 1000));
  }

  void _loadMore() {
    if (_scroll.position.maxScrollExtent - _scroll.offset > 1400 || _messages.length >= _window * 3) return;
    final oldest = _messages.last.id;
    setState(() => _messages.addAll([for (var id = oldest - 1; id > oldest - 1 - _page; id--) _make(id)]));
  }

  /// Прокручивает историю вверх сама и считает, сколько кадров не уложилось в 16,7 мс.
  Future<void> _run() async {
    _frames.clear();
    setState(() => _auto = true);
    for (var i = 0; i < 60 && mounted; i++) {
      final target = min(_scroll.offset + 900, _scroll.position.maxScrollExtent);
      await _scroll.animateTo(target, duration: const Duration(milliseconds: 150), curve: Curves.linear);
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200)); // последние замеры приходят с задержкой
    if (!mounted) return;
    final sorted = [..._frames]..sort();
    String at(double q) => sorted.isEmpty ? '—' : sorted[((sorted.length - 1) * q).round()].toStringAsFixed(1);
    final slow = sorted.where((v) => v > 16.7).length;
    setState(() {
      _auto = false;
      _stats = 'кадров ${sorted.length}, медиана ${at(.5)} мс, 99-й ${at(.99)} мс, дольше 16,7 мс: $slow; загружено ${_messages.length}';
    });
    stdout.writeln('PROBE_FEED $_stats');
  }

  /// Для сравнения с нынешним клиентом: 9 секунд вверх с постоянной скоростью 3000 px/с, интервалы между кадрами.
  /// Тот же алгоритм выполняется в клиенте через requestAnimationFrame.
  Future<void> _steady() async {
    const length = Duration(seconds: 9), speed = 3000.0;
    final intervals = <double>[];
    final done = Completer<void>();
    Duration? start, previous;
    var stalled = 0;
    void step(Duration now) {
      if (!mounted) return done.complete();
      start ??= now;
      if (previous != null) {
        final ms = (now - previous!).inMicroseconds / 1000;
        intervals.add(ms);
        final target = _scroll.offset + speed * ms / 1000;
        if (target > _scroll.position.maxScrollExtent) stalled++;
        _scroll.jumpTo(min(target, _scroll.position.maxScrollExtent));
      }
      previous = now;
      if (now - start! >= length) return done.complete();
      SchedulerBinding.instance.scheduleFrameCallback(step);
    }

    SchedulerBinding.instance.scheduleFrameCallback(step);
    await done.future;
    final sorted = [...intervals]..sort();
    String at(double q) => sorted.isEmpty ? '—' : sorted[((sorted.length - 1) * q).round()].toStringAsFixed(1);
    stdout.writeln('PROBE_STEADY кадров ${sorted.length}, в секунду ${(sorted.length / length.inSeconds).toStringAsFixed(1)}, '
        'интервал: медиана ${at(.5)} мс, 99-й ${at(.99)} мс; упор в край: $stalled; пройдено ${_scroll.offset.round()} px, загружено ${_messages.length}');
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = _images;
    if (images == null) return const Center(child: CircularProgressIndicator());
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          FilledButton(onPressed: _auto ? null : _run, child: const Text('Прокрутить и замерить')),
          const SizedBox(width: 12),
          Expanded(child: Text(_stats)),
        ]),
      ),
      Expanded(
        // Выделение внутри одного сообщения, как в нынешнем клиенте
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          padding: const EdgeInsets.all(12),
          itemCount: _messages.length,
          itemBuilder: (context, i) {
            final m = _messages[i];
            return Align(
              alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: m.mine ? scheme.primaryContainer : scheme.surface, borderRadius: BorderRadius.circular(14)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (m.image != null)
                    // Место под картинку известно заранее, как в клиенте: лента не прыгает при загрузке
                    AspectRatio(aspectRatio: 720 / (400 + m.image! * 60), child: Image(image: images[m.image!], fit: BoxFit.cover, gaplessPlayback: true)),
                  SelectionArea(child: Text(m.text)),
                  Text('№ ${m.id}', style: Theme.of(context).textTheme.labelSmall),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }
}
