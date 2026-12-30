// Раздел «Данные»: что клиент сохранил на этом компьютере, сколько это занимает и как это очистить.
import '../../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/media_cache.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../dialogs.dart';
import 'kit.dart';

const _photo = AppIcon('<rect width="18" height="18" x="3" y="3" rx="2" ry="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/>');
const _gif = AppIcon('<rect x="2" y="5" width="20" height="14" rx="3"/><path d="M9 10H7a1 1 0 0 0-1 1v2a1 1 0 0 0 1 1h2v-2"/><path d="M12 10v4"/><path d="M18 10h-3v4"/><path d="M15 12h2"/>');
const _other = AppIcon('<circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/><circle cx="5" cy="12" r="1"/>');

const _kinds = <MediaKind, (String, Color, AppIcon)>{
  MediaKind.photo: ('Фото', Color(0xFF3B82F6), _photo),
  MediaKind.video: ('Видео', Color(0xFF8B5CF6), AppIcon.video),
  MediaKind.gif: ('GIF', Color(0xFFF59E0B), _gif),
  MediaKind.audio: ('Аудио', Color(0xFF10B981), AppIcon.mic),
  MediaKind.other: ('Прочее', Color(0xFF94A3B8), _other),
};

/// «312 МБ», «1,4 ГБ»; мелочь — в килобайтах.
String sizeText(int bytes) {
  const kb = 1024, mb = 1024 * kb, gb = 1024 * mb;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(bytes % gb == 0 ? 0 : 1).replaceAll('.', ',')} ГБ';
  if (bytes >= mb) return '${(bytes / mb).round()} МБ';
  return bytes == 0 ? '0 МБ' : '${(bytes / kb).ceil()} КБ';
}

String _plural(int n, String one, String few, String many) {
  final last = n % 10, two = n % 100;
  if (last == 1 && two != 11) return one;
  return last >= 2 && last <= 4 && (two < 12 || two > 14) ? few : many;
}

/// Подпись под видом: сколько файлов и сколько они занимают.
String kindText(MediaKind kind, ({int files, int small, int bytes}) s) {
  if (s.bytes == 0) return 'Пока пусто';
  final size = sizeText(s.bytes);
  String count(String one, String few, String many) => '${s.files} ${_plural(s.files, one, few, many)} · $size';
  return switch (kind) {
    MediaKind.photo => s.files == 0 ? 'Только превью · $size' : count('фото', 'фото', 'фото'),
    MediaKind.video => s.files == 0 ? 'Только превью · $size' : count('ролик', 'ролика', 'роликов'),
    MediaKind.gif => count('гифка', 'гифки', 'гифок'),
    MediaKind.audio => count('запись', 'записи', 'записей'),
    MediaKind.other => 'Аватарки и картинки ссылок · $size',
  };
}

class DataPane extends StatelessWidget {
  const DataPane({super.key});

  // Картинки, что уже в памяти, тоже забываются: иначе «очищено», а они на экране из прежнего
  void _clear([MediaKind? kind]) {
    media.clear(kind);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: media, builder: (context, _) => _pane(context));

  Widget _pane(BuildContext context) {
    final t = Tokens.of(context);
    Text text(String value, TextStyle style) => Text(value, style: style, textScaler: TextScaler.noScaling);
    final total = media.total, limit = media.limit;
    final stats = {for (final kind in MediaKind.values) kind: media.stats(kind)};

    final summary = SettingsCard(children: [
      Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            text(sizeText(total), uiText(28, 700, t.text, line: 34)),
            const SizedBox(width: 8),
            text('из ${sizeText(limit)}', uiText(13, 400, t.text2, line: 17)),
            const Spacer(),
            text('Занято ${(total * 100 / limit).round()} %', uiText(12, 400, t.muted, line: 16)),
          ]),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 12,
              color: t.surf2,
              child: LayoutBuilder(
                builder: (context, box) => Row(children: [
                  for (final kind in MediaKind.values)
                    if (stats[kind]!.bytes > 0)
                      // Даже малую долю видно
                      Container(
                        width: (box.maxWidth * stats[kind]!.bytes / limit).clamp(3, box.maxWidth).toDouble(),
                        margin: const EdgeInsets.only(right: 2),
                        color: _kinds[kind]!.$2,
                      ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    ]);

    Widget row(MediaKind kind) {
      final (name, color, icon) = _kinds[kind]!;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: color.withValues(alpha: t.dark ? .22 : .14), borderRadius: BorderRadius.circular(12)),
            child: Center(child: Ic(icon, size: 18, color: color)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              text(name, isMobile ? uiText(17, 400, t.text, line: 22) : uiText(13.5, 600, t.text, line: 18)),
              text(kindText(kind, stats[kind]!), isMobile ? uiText(13, 400, t.muted, line: 17) : uiText(12, 400, t.text2, line: 16)),
            ]),
          ),
          SettingsButton('Очистить', key: ValueKey('clear-${kind.name}'), small: true, onTap: stats[kind]!.bytes == 0 ? null : () => _clear(kind)),
        ]),
      );
    }

    Widget group(String title, List<Widget> rows) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [GroupTitle(title), SettingsCard(children: rows)]);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      summary,
      const SizedBox(height: 18),
      group('По типам', [for (final kind in MediaKind.values) row(kind)]),
      const SizedBox(height: 18),
      group('Хранилище', [
        SettingsRow(
          title: 'Предел кэша',
          about: 'Когда место кончается, удаляется то, что дольше всего не открывали',
          trailing: Segmented<int>(
            itemWidth: 60,
            items: [for (final size in MediaCache.limits) (size, segmentLabel(sizeText(size)), null)],
            value: limit,
            onChanged: (value) => media.limit = value,
          ),
        ),
        SettingsRow(
          title: 'Очистить весь кэш',
          about: 'Переписка и файлы на сервере останутся',
          trailing: SettingsButton('Очистить всё', key: const ValueKey('clear-all'), kind: ButtonKind.danger, icon: AppIcon.trash, onTap: total == 0
              ? null
              : () async {
                  if (await confirmDialog(context, 'Очистить весь кэш? Файлы, уже удалённые с сервера по сроку хранения, скачать заново не получится.', ok: 'Очистить')) _clear();
                }),
        ),
      ]),
      const SizedBox(height: 10),
      const SettingsHint('Файлы секретных чатов на диск не сохраняются. Скачанное в «Загрузки» здесь не считается и не удаляется.'),
    ]);
  }
}
