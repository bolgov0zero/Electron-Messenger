// Разделы настроек в боковой панели (.cs-nav): значок в квадрате, название и текущее значение под ним.
import '../../platform/mobile.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/flag.dart';
import '../../core/update.dart';
import '../../core/account_session.dart';
import '../../core/appearance.dart';
import '../../core/media_cache.dart';
import '../design/motion.dart';
import '../design/controls.dart';
import '../design/emoji.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../nav.dart';
import 'data_pane.dart';
import 'kit.dart';

const _icons = {
  SettingsSection.profile: AppIcon.csUser,
  SettingsSection.general: AppIcon.csGear,
  SettingsSection.appearance: AppIcon.csPalette,
  SettingsSection.blocks: AppIcon.ban,
  SettingsSection.modules: AppIcon.puzzle,
  SettingsSection.calls: AppIcon.phone,
  SettingsSection.folders: AppIcon.folder,
  SettingsSection.data: AppIcon.csData,
  SettingsSection.update: AppIcon.csUpdate,
};

class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.account, required this.nav});

  final AccountSession account;
  final Nav nav;

  String _meta(SettingsSection s) {
    switch (s) {
      case SettingsSection.profile:
        return '@${account.session?.username ?? ''}';
      case SettingsSection.general:
        return account.soundEnabled ? 'звук включён' : 'без звука';
      case SettingsSection.appearance:
        return '${appearance.theme.label} · ${accents[appearance.accent]!.name.toLowerCase()}';
      case SettingsSection.blocks:
        return account.blocked.isEmpty ? 'никого нет' : 'заблокировано: ${account.blocked.length}';
      case SettingsSection.modules:
        final list = account.modules;
        if (list.isEmpty) return 'нет доступных';
        final on = list.where((m) => account.preference('module-${m['key']}') == true).length;
        return on > 0 ? 'включено: $on' : 'доступно: ${list.length}';
      case SettingsSection.calls:
        final p = account.calls.prefs;
        bool on(String key) => flag(p[key]);
        if (!on('enabled')) return 'выключены';
        final kinds = [if (on('audio')) 'аудио', if (on('video')) 'видео', if (on('fed')) 'другие серверы'].join(' · ');
        return kinds.isEmpty ? 'выключены' : kinds;
      case SettingsSection.folders:
        return account.folders.isEmpty ? 'папки чатов' : '${account.folders.length} ${_plural(account.folders.length, 'папка', 'папки', 'папок')}';
      case SettingsSection.data:
        return media.total == 0 ? 'кэш пуст' : 'кэш: ${sizeText(media.total)}';
      case SettingsSection.update:
        final release = Updater.current?.available;
        return release != null ? 'есть версия ${release.version}' : 'версия $clientVersion';
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: Listenable.merge([Updater.current, media]), builder: (context, _) => _list(context));

  Widget _list(BuildContext context) {
    final t = Tokens.of(context);
    Widget item(SettingsSection s) {
      // На телефоне раздел открывается поверх списка: выбранного в списке нет
      final active = !isMobile && nav.section == s;
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Hover(
          key: ValueKey('settings-${s.name}'),
          onTap: () => nav.settings(s),
          builder: (context, hovered) => SlideTarget(
            id: s,
            child: Container(
            height: 50,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: active ? t.accentFill : cardColor(t), borderRadius: BorderRadius.circular(12)),
                child: Center(child: Ic(_icons[s]!, size: 18, color: active ? Colors.white : t.text2)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Line(s.label, uiText(13.5, 600, active ? t.text : t.text2, line: 17)),
                  Line(_meta(s), uiText(11.5, 400, active ? t.text : t.text2, line: 15)),
                ]),
              ),
              if (s == SettingsSection.update && Updater.current?.available != null)
                Container(width: 8, height: 8, margin: const EdgeInsets.only(left: 8), decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)),
            ]),
          ),
          ),
        ),
      );
    }

    // Подпись стоит у нижнего края панели, разделы прокручиваются над ней
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: SlideSelection(
            selected: isMobile ? null : nav.section,
            decoration: BoxDecoration(color: t.sel, borderRadius: BorderRadius.circular(16), boxShadow: t.selShadow),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // Звонки: раздел виден, только когда на сервере они включены
              for (final s in SettingsSection.values) if (s != SettingsSection.calls || account.calls.enabled) item(s),
            ]),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 9),
        child: Text.rich(
          TextSpan(style: uiText(11.5, 400, t.muted, line: 15), children: [
            const TextSpan(text: 'w/'),
            const WidgetSpan(child: SizedBox(width: 5)),
            ...emojiSpans('❤️', uiText(12, 400, t.muted, line: 15)),
            const WidgetSpan(child: SizedBox(width: 5)),
            const TextSpan(text: 'by bolgov0zero'),
          ]),
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
        ),
      ),
    ]);
  }
}

String _plural(int n, String one, String few, String many) => n % 10 == 1 && n % 100 != 11 ? one : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? few : many;
