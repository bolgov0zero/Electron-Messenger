// Окно разговора на телефоне — «Мой вариант» из макета docs/ios-call-mockup: как в Telegram, а группа — плитками.
part of 'call_window.dart';

/// Фон разговора и входящего без видео.
const callGradient = BoxDecoration(
  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A7BD5), Color(0xFF5B3FA8), Color(0xFF1F2A44)], stops: [0, .55, 1]),
);

/// Высота ряда кнопок с подписями и отступа под ним.
const _phoneControlsHeight = 108.0;

class PhoneCallView extends StatefulWidget {
  const PhoneCallView({super.key, required this.engine, required this.colors, this.onMinimize});

  final CallEngine engine;
  final CallColors colors;
  final VoidCallback? onMinimize;

  @override
  State<PhoneCallView> createState() => _PhoneCallViewState();
}

class _PhoneCallViewState extends State<PhoneCallView> {
  /// Касание по видео прячет шапку и кнопки.
  var _hidden = false;

  CallEngine get engine => widget.engine;
  CallColors get colors => widget.colors;

  List<({String id, String name, VideoTrack track})> _screens() => [
        for (final p in engine.room?.remoteParticipants.values ?? const <RemoteParticipant>[])
          if (CallEngine.videoOf(p, TrackSource.screenShareVideo) case final track?) (id: p.identity, name: p.name.isEmpty ? 'Участник' : p.name, track: track),
      ];

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context);
    final screens = _screens();
    final grid = engine.group || screens.isNotEmpty;
    final list = engine.participants;
    final other = grid ? null : engine.room?.remoteParticipants.values.firstOrNull;
    final remote = other == null ? null : CallEngine.videoOf(other, TrackSource.screenShareVideo) ?? CallEngine.videoOf(other, TrackSource.camera);
    // Без видео прятать нечего: в аудиозвонке кнопки всегда на месте
    final hidden = _hidden && (grid || remote != null);
    final name = engine.peerName.isEmpty ? (engine.group ? 'Группа' : 'Звонок') : engine.peerName;
    final add = flag(engine.init?['canAdd']) && engine.phase == 'live';
    void toggle() => setState(() => _hidden = !_hidden);

    return ColoredBox(
      color: const Color(0xFF0D1217),
      child: LayoutBuilder(
        builder: (context, box) {
          final below = inset.bottom + _phoneControlsHeight;
          return Stack(children: [
            // Фон: видео собеседника, плитки всех участников или имя на цветном
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: toggle,
                child: grid
                    ? const SizedBox.expand()
                    : remote != null
                        ? (engine.remoteScreen
                            ? VideoTrackRenderer(remote, key: ValueKey(remote.sid), fit: VideoViewFit.contain, autoCenter: false)
                            : _CameraView(remote, key: ValueKey(remote.sid)))
                        : DecoratedBox(decoration: callGradient, child: _who(name)),
              ),
            ),
            if (grid)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                left: 6,
                right: 6,
                top: inset.top + (hidden ? 4 : 64),
                bottom: hidden ? inset.bottom + 4 : below + 4,
                child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: toggle, child: _grid(list, screens)),
              ),
            // Затемнение под подписями, когда за ними видео
            if (remote != null) ...[
              _shade(hidden, top: true, height: inset.top + 150),
              _shade(hidden, top: false, height: below + 70),
            ],
            if (!grid && engine.cam && engine.room != null)
              Positioned(
                left: 0,
                right: 0,
                top: inset.top + 48,
                bottom: below,
                child: LayoutBuilder(
                  builder: (context, area) => Stack(children: [
                    SelfView(
                      key: const ValueKey('self-view'),
                      area: area.biggest,
                      colors: colors,
                      track: CallEngine.videoOf(engine.room!.localParticipant!, TrackSource.camera),
                      mirror: !engine.rearCamera,
                      onFlip: () => unawaited(engine.flipCamera()),
                    ),
                  ]),
                ),
              ),
            // Шапка
            Positioned(
              left: 0,
              right: 0,
              top: inset.top + 4,
              child: _chrome(
                hidden,
                const Offset(0, -.3),
                Column(children: [
                  SizedBox(
                    height: 52,
                    child: Stack(children: [
                      if (grid)
                        Positioned.fill(
                          left: 92,
                          right: 92,
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            _text(name, 17, 700),
                            _text('${list.length} ${_people(list.length)} · ${engine.status}', 13, 500, faded: true),
                          ]),
                        ),
                      if (widget.onMinimize != null)
                        Positioned(
                          left: 8,
                          top: 0,
                          bottom: 0,
                          child: Semantics(
                            button: true,
                            label: 'Свернуть',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onMinimize,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Ic(AppIcon.back, size: 20, color: Colors.white),
                                  const SizedBox(width: 2),
                                  _text('Чаты', 17, 500),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      if (add)
                        Positioned(
                          right: 14,
                          top: 5,
                          child: Semantics(
                            button: true,
                            label: 'Добавить',
                            child: _Press(
                              color: const Color(0x33FFFFFF),
                              radius: 21,
                              brighten: true,
                              onTap: engine.askPeople,
                              child: const SizedBox(width: 42, height: 42, child: Center(child: Ic(addPersonIcon, size: 21, color: Colors.white))),
                            ),
                          ),
                        ),
                    ]),
                  ),
                  // С видео имя наверху; без видео оно под фотографией
                  if (!grid && remote != null) ...[
                    const SizedBox(height: 4),
                    _text(name, 27, 700),
                    _text(engine.status, 15, 500, faded: true),
                  ],
                ]),
              ),
            ),
            // Кнопки
            Positioned(left: 8, right: 8, bottom: inset.bottom + 10, child: _chrome(hidden, const Offset(0, .3), _controls())),
            // Над кнопками: сверху имя и фотография
            if (engine.note.isNotEmpty)
              Positioned(
                left: 24,
                right: 24,
                bottom: (hidden ? inset.bottom : below) + 16,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    decoration: BoxDecoration(color: colors.vpanel, borderRadius: BorderRadius.circular(24)),
                    child: Text(engine.note, style: uiText(13, 600, Colors.white), textAlign: TextAlign.center),
                  ),
                ),
              ),
            if (engine.link && engine.owner && engine.waiting.isNotEmpty) Positioned(top: inset.top + 64, right: 10, child: _Waiting(engine, colors, box.maxHeight / 2)),
            if (engine.people != null) Positioned.fill(child: _PeopleSheet(engine, colors)),
            if (engine.sources != null) Positioned.fill(child: _ScreenPicker(engine, colors)),
          ]);
        },
      ),
    );
  }

  static String _people(int n) => n % 10 == 1 && n % 100 != 11 ? 'участник' : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? 'участника' : 'участников');

  Widget _text(String text, double size, int weight, {bool faded = false}) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      textScaler: TextScaler.noScaling,
      style: tabular(uiText(size, weight, faded ? const Color(0xC0FFFFFF) : Colors.white, line: (size * 1.3).roundToDouble()))
          .copyWith(shadows: const [Shadow(color: Color(0x66000000), blurRadius: 8, offset: Offset(0, 1))]));

  Widget _chrome(bool hidden, Offset away, Widget child) => IgnorePointer(
        ignoring: hidden,
        child: AnimatedSlide(
          offset: hidden ? away : Offset.zero,
          duration: const Duration(milliseconds: 250),
          child: AnimatedOpacity(opacity: hidden ? 0 : 1, duration: const Duration(milliseconds: 250), child: child),
        ),
      );

  Widget _shade(bool hidden, {required bool top, required double height}) => Positioned(
        left: 0,
        right: 0,
        top: top ? 0 : null,
        bottom: top ? null : 0,
        height: height,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: hidden ? 0 : 1,
            duration: const Duration(milliseconds: 250),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                  end: top ? Alignment.bottomCenter : Alignment.topCenter,
                  colors: const [Color(0xA6000000), Color(0x00000000)],
                ),
              ),
            ),
          ),
        ),
      );

  /// Без видео: фотография с расходящимися кругами, под ней имя и время.
  Widget _who(String name) => Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 60),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            PulsingAvatar(name: name, hue: hueOf(engine.peerId), photo: engine.photoOf(engine.peerId)),
            const SizedBox(height: 44),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: _text(name, 28, 700)),
            const SizedBox(height: 4),
            _text(engine.status, 15, 500, faded: true),
          ]),
        ),
      );

  Widget _controls() {
    Widget circle(AppIcon icon, String label, VoidCallback onTap, {bool on = false, Color? color, double turn = 0}) => Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            button: true,
            label: label,
            child: _Press(
              color: color ?? (on ? Colors.white : const Color(0x33FFFFFF)),
              radius: 32,
              brighten: true,
              onTap: onTap,
              child: SizedBox(width: 64, height: 64, child: Center(child: Transform.rotate(angle: turn, child: Ic(icon, size: 27, color: on ? const Color(0xFF1C1C1E) : Colors.white)))),
            ),
          ),
          const SizedBox(height: 6),
          _text(label, 12, 500),
        ]);
    return Row(mainAxisAlignment: MainAxisAlignment.spaceAround, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _SpeakerButton(colors: colors, video: engine.cam, builder: (on, toggle) => circle(speakerIcon, 'Динамик', toggle, on: on)),
      circle(engine.cam ? AppIcon.video : camOffIcon, 'Видео', () => engine.setCamera(!engine.cam), on: engine.cam),
      circle(engine.mic ? AppIcon.mic : micOffIcon, engine.mic ? 'Звук' : 'Выключен', () => engine.setMicrophone(!engine.mic), on: !engine.mic),
      circle(AppIcon.phone, 'Завершить', engine.askEnd, color: const Color(0xFFFF3B30), turn: 135 * pi / 180),
    ]);
  }

  // ── Плитки ──

  Widget _grid(List<Participant> list, List<({String id, String name, VideoTrack track})> screens) {
    if (screens.isNotEmpty) {
      final main = screens.where((s) => s.id == engine.screenPick).firstOrNull ?? screens.last;
      return Column(children: [
        SizedBox(
          height: 120,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final p in list) Padding(padding: const EdgeInsets.only(right: 6), child: SizedBox(width: 92, child: _person(p, small: true))),
          ]),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: ColoredBox(
              color: Colors.black,
              child: Stack(fit: StackFit.expand, children: [
                VideoTrackRenderer(main.track, key: ValueKey(main.track.sid), fit: VideoViewFit.contain, autoCenter: false),
                Positioned(left: 10, bottom: 10, child: _NameChip(colors: colors, name: '${main.name} · экран')),
              ]),
            ),
          ),
        ),
      ]);
    }
    final tiles = [for (final p in list) _person(p), for (final u in engine.pending) _pending(u)];
    if (tiles.isEmpty) return const SizedBox.expand();
    // Телефон держат вертикально: двое — друг под другом, дальше по два и по три в ряд
    final columns = tiles.length <= 2 ? 1 : (tiles.length <= 6 ? 2 : 3);
    final rows = (tiles.length / columns).ceil();
    return Column(children: [
      for (var r = 0; r < rows; r++) ...[
        if (r > 0) const SizedBox(height: 6),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var c = 0; c < columns && r * columns + c < tiles.length; c++) ...[
              if (c > 0) const SizedBox(width: 6),
              Expanded(child: tiles[r * columns + c]),
            ],
          ]),
        ),
      ],
    ]);
  }

  Widget _person(Participant p, {bool small = false}) {
    final self = p == engine.room?.localParticipant;
    final track = CallEngine.videoOf(p, TrackSource.camera);
    final microphone = p.getTrackPublicationBySource(TrackSource.microphone);
    final guest = RegExp(r'^g\d').hasMatch(p.identity);
    final uid = guest ? 0 : int.tryParse(p.identity.replaceFirst(RegExp(r'^\D+'), '')) ?? 0;
    final name = self ? 'Вы' : (p.name.isEmpty ? 'Участник' : p.name);
    return _Tile(
      radius: small ? 14 : 22,
      ring: engine.speaking.contains(p.identity) ? const Color(0xFF34C759) : null,
      kick: engine.link && engine.owner && !self && RegExp(r'^[gu]\d+$').hasMatch(p.identity) ? () => engine.linkAction('kick', {'key': p.identity}) : null,
      colors: colors,
      child: LayoutBuilder(
        builder: (context, box) => Stack(fit: StackFit.expand, children: [
          if (track != null)
            // Проигрыватель своей камеры сам ловит касания — они нужны плитке
            IgnorePointer(child: _CameraView(track, key: ValueKey(track.sid), mirror: self && !engine.rearCamera, cover: true))
          else
            _Placeholder(hue: hueOf(uid), child: _avatar(name, hueOf(uid), min(min(box.maxWidth, box.maxHeight) * .42, 96), engine.photoOf(uid))),
          Positioned(
            left: small ? 6 : 10,
            bottom: small ? 6 : 10,
            child: _NameChip(colors: colors, name: name, muted: microphone == null || microphone.muted, self: self, guest: guest && !self, kind: small ? _Chip.strip : _Chip.tile),
          ),
          if (self && track != null && !small)
            Positioned(right: 8, bottom: 8, child: _FlipButton(onTap: () => unawaited(engine.flipCamera()))),
        ]),
      ),
    );
  }

  Widget _pending(Map<String, dynamic> u) {
    final name = '${u['name'] ?? ''}', uid = (u['id'] as num?)?.toInt() ?? 0;
    return Opacity(
      opacity: .78,
      child: _Tile(
        radius: 22,
        colors: colors,
        child: LayoutBuilder(
          builder: (context, box) => Stack(fit: StackFit.expand, children: [
            _Placeholder(hue: hueOf(uid), child: _avatar(name, hueOf(uid), min(min(box.maxWidth, box.maxHeight) * .42, 96), engine.photoOf(uid))),
            Positioned(left: 10, bottom: 10, child: _NameChip(colors: colors, name: '$name · звоним…', kind: _Chip.tile)),
          ]),
        ),
      ),
    );
  }
}

Widget _avatar(String name, int hue, double size, String? photo) => Container(
      foregroundDecoration: photoCircle(photo),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [hsl(hue, .62, .52), hsl(hue + 28, .68, .40)]),
        border: Border.all(color: const Color(0x40FFFFFF)),
      ),
      child: Text(initials(name), style: uiText(size * .32, 700, Colors.white, line: (size * .42).roundToDouble()), textScaler: TextScaler.noScaling),
    );

/// Переключение передней и задней камеры — на своём изображении.
class _FlipButton extends StatelessWidget {
  const _FlipButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Переключить камеру',
        child: _Press(
          color: const Color(0x80000000),
          radius: 17,
          brighten: true,
          onTap: onTap,
          child: const SizedBox(width: 34, height: 34, child: Center(child: Ic(flipCameraIcon, size: 18, color: Colors.white))),
        ),
      );
}

/// Фотография (или буквы) с расходящимися кругами.
class PulsingAvatar extends StatefulWidget {
  const PulsingAvatar({super.key, required this.name, required this.hue, this.photo});

  final String name;
  final int hue;
  final String? photo;

  @override
  State<PulsingAvatar> createState() => _PulsingAvatarState();
}

class _PulsingAvatarState extends State<PulsingAvatar> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat();

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 170,
        height: 170,
        child: Stack(clipBehavior: Clip.none, children: [
          for (final shift in const [0.0, .5])
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _wave,
                builder: (context, _) {
                  final t = (_wave.value + shift) % 1.0;
                  return Transform.scale(
                    scale: 1 + .7 * t,
                    child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: .1 * (1 - t)))),
                  );
                },
              ),
            ),
          _avatar(widget.name, widget.hue, 170, widget.photo),
        ]),
      );
}

/// Входящий вызов на телефоне: на весь экран, кнопки внизу.
class PhoneIncoming extends StatelessWidget {
  const PhoneIncoming({super.key, required this.controller});

  final IncomingController controller;

  @override
  Widget build(BuildContext context) {
    final info = controller.info ?? const <String, dynamic>{};
    final name = '${info['name'] ?? ''}';
    final group = controller.group, video = controller.video;
    final sub = group
        ? '${video ? 'Групповой видеозвонок' : 'Групповой аудиозвонок'}\n${info['by'] ?? ''} начал звонок · в нём ${info['count'] ?? 0}'
        : flag(info['conf'])
            ? 'Зовёт в разговор · ${video ? 'видео' : 'аудио'}'
            : 'Входящий ${video ? 'видеозвонок' : 'аудиозвонок'}';
    Widget text(String value, double size, int weight, {bool faded = false}) => Text(value,
        textAlign: TextAlign.center,
        textScaler: TextScaler.noScaling,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: uiText(size, weight, faded ? const Color(0xC0FFFFFF) : Colors.white, line: (size * 1.35).roundToDouble()));
    Widget button(String label, AppIcon icon, String action, Color color, {double turn = 0}) => Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            button: true,
            label: label,
            child: _Press(
              color: color,
              radius: 36,
              brighten: true,
              onTap: () => unawaited(controller.act(action)),
              child: SizedBox(width: 72, height: 72, child: Center(child: Transform.rotate(angle: turn, child: Ic(icon, size: 30, color: Colors.white)))),
            ),
          ),
          const SizedBox(height: 8),
          text(label, 13, 500),
        ]);
    const red = Color(0xFFFF3B30), green = Color(0xFF34C759);
    return DecoratedBox(
      decoration: callGradient,
      child: SafeArea(
        child: Column(children: [
          const Spacer(flex: 3),
          PulsingAvatar(name: name, hue: _hueOfName('${info['color'] ?? ''}'), photo: info['avatar'] as String?),
          const SizedBox(height: 44),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: text(name, 28, 700)),
          const SizedBox(height: 4),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: text(sub, 15, 500, faded: true)),
          const Spacer(flex: 4),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, crossAxisAlignment: CrossAxisAlignment.start, children: [
            button(group ? 'Не сейчас' : 'Отклонить', AppIcon.phone, 'decline', red, turn: 135 * pi / 180),
            if (video) ...[
              button('Только звук', AppIcon.phone, 'accept-audio', const Color(0x33FFFFFF)),
              button(group ? 'С видео' : 'Принять', AppIcon.video, 'accept-video', green),
            ] else
              button(group ? 'Присоединиться' : 'Принять', AppIcon.phone, 'accept-audio', green),
          ]),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  // Цвет кружка с буквами — тот же, что у аватарки собеседника в списке
  static int _hueOfName(String color) => const {'red': 0, 'orange': 30, 'green': 140, 'cyan': 185, 'blue': 215, 'violet': 265, 'pink': 325}[color] ?? 215;
}

/// Добавить в звонок — лист iOS: выезжает снизу, закрывается крестиком, нажатием мимо или протяжкой вниз.
/// Поле поиска само клавиатуру не открывает; с клавиатурой лист поднимается во весь рост.
class _PeopleSheet extends StatefulWidget {
  const _PeopleSheet(this.engine, this.colors);

  final CallEngine engine;
  final CallColors colors;

  @override
  State<_PeopleSheet> createState() => _PeopleSheetState();
}

class _PeopleSheetState extends State<_PeopleSheet> with SingleTickerProviderStateMixin {
  /// Цвета тёмного сгруппированного листа iOS.
  static const _back = Color(0xFF1C1C1E), _cell = Color(0xFF2C2C2E), _faded = Color(0x99EBEBF5), _line = Color(0x52545458);

  late final _shown = AnimationController(vsync: this, duration: const Duration(milliseconds: 340), reverseDuration: const Duration(milliseconds: 220))..forward();
  final _search = TextEditingController();
  final _sheet = GlobalKey();
  var _closing = false;

  @override
  void dispose() {
    _shown.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    FocusManager.instance.primaryFocus?.unfocus();
    await _shown.reverse().orCancel.catchError((Object _) {});
    if (mounted) widget.engine.closePeople();
  }

  // Протяжка за верх листа: он идёт за пальцем
  void _drag(DragUpdateDetails d) {
    final height = _sheet.currentContext?.size?.height ?? 1;
    if (!_closing) _shown.value -= d.delta.dy / height;
  }

  void _drop(DragEndDetails d) {
    if ((d.primaryVelocity ?? 0) > 500 || _shown.value < .6) {
      unawaited(_close());
    } else {
      unawaited(_shown.forward());
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final inRoom = {for (final p in engine.room?.remoteParticipants.values ?? const <RemoteParticipant>[]) p.identity};
    final q = _search.text.trim().toLowerCase();
    final items = [
      for (final u in engine.people ?? const <Map<String, dynamic>>[])
        if (!inRoom.contains('u${u['id']}') && (q.isEmpty || '${u['name']}'.toLowerCase().contains(q))) u,
    ].take(80).toList();
    return LayoutBuilder(builder: (context, box) {
      final full = box.maxHeight - media.padding.top - 10 - keyboard;
      final height = keyboard > 0 ? full : min(full, box.maxHeight * .72);
      return Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: FadeTransition(opacity: _shown, child: const ColoredBox(color: Color(0x66000000))),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          // Лист уходит и под клавиатуру: иначе за её скруглёнными углами виден звонок
          bottom: 0,
          child: SlideTransition(
            position: _shown.drive(Tween(begin: const Offset(0, 1), end: Offset.zero).chain(CurveTween(curve: Curves.easeOutCubic))),
            child: GestureDetector(
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: ClipRSuperellipse(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(38)),
                child: ColoredBox(
                  color: _back,
                  child: ConstrainedBox(
                    key: _sheet,
                    // С клавиатурой высота постоянная: иначе лист прыгал бы за каждой набранной буквой
                    constraints: BoxConstraints(minHeight: keyboard > 0 ? height + keyboard : 0, maxHeight: height + keyboard),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      _header(),
                      Flexible(
                        // Список, долистанный до верха, протяжкой дальше закрывает лист
                        child: NotificationListener<ScrollUpdateNotification>(
                          onNotification: (n) {
                            if (n.dragDetails != null && n.metrics.pixels < -80) unawaited(_close());
                            return false;
                          },
                          child: items.isEmpty ? _empty() : _list(items, keyboard > 0 ? 16 : media.padding.bottom + 8),
                        ),
                      ),
                      SizedBox(height: keyboard),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }

  Widget _header() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: _drag,
        onVerticalDragEnd: _drop,
        child: Column(children: [
          const SizedBox(height: 5),
          Container(width: 36, height: 5, decoration: BoxDecoration(color: const Color(0x4DEBEBF5), borderRadius: BorderRadius.circular(3))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: SizedBox(
              height: 44,
              child: Stack(alignment: Alignment.center, children: [
                Text('Добавить в звонок', style: uiText(17, 600, Colors.white, line: 22), textScaler: TextScaler.noScaling),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    button: true,
                    label: 'Закрыть',
                    child: Press(
                      dim: true,
                      onTap: _close,
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x1FFFFFFF)),
                        child: const Ic(AppIcon.close, size: 17, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: CupertinoTheme(
              data: CupertinoThemeData(brightness: Brightness.dark, primaryColor: widget.colors.accent),
              child: CupertinoSearchTextField(
                controller: _search,
                placeholder: 'Поиск',
                onChanged: (_) => setState(() {}),
                onSuffixTap: () => setState(_search.clear),
                borderRadius: BorderRadius.circular(22),
                backgroundColor: const Color(0x3D767680),
                itemColor: _faded,
                padding: const EdgeInsetsDirectional.fromSTEB(8, 11, 8, 11),
                prefixInsets: const EdgeInsetsDirectional.only(start: 14),
                suffixInsets: const EdgeInsetsDirectional.only(end: 12),
                style: uiText(17, 400, Colors.white, line: 22),
                placeholderStyle: uiText(17, 400, _faded, line: 22),
              ),
            ),
          ),
        ]),
      );

  Widget _empty() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 32, 16, 48),
        child: Center(heightFactor: 1, child: Text('Никого не нашли', style: uiText(17, 400, _faded, line: 22), textScaler: TextScaler.noScaling)),
      );

  /// Сгруппированный список: одна карточка, черта начинается от имени.
  Widget _list(List<Map<String, dynamic>> items, double bottom) => ListView.builder(
        shrinkWrap: true,
        // Свой отступ обязателен: иначе список сам отступает под вырез экрана и над ним зияет пустота
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: items.length,
        itemBuilder: (context, i) {
          final u = items[i], name = '${u['name']}', id = (u['id'] as num?)?.toInt() ?? 0;
          return ClipRSuperellipse(
            borderRadius: BorderRadius.vertical(top: Radius.circular(i == 0 ? 26 : 0), bottom: Radius.circular(i == items.length - 1 ? 26 : 0)),
            child: Press(
              color: _cell,
              onTap: () => widget.engine.addPerson(u),
              child: SizedBox(
                height: 58,
                child: Row(children: [
                  const SizedBox(width: 16),
                  _avatar(name, hueOf(id), 40, widget.engine.photoOf(id)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      height: 58,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(right: 16),
                      decoration: BoxDecoration(border: Border(bottom: i == items.length - 1 ? BorderSide.none : const BorderSide(color: _line, width: .5))),
                      child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: uiText(17, 400, Colors.white, line: 22), textScaler: TextScaler.noScaling),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      );
}
