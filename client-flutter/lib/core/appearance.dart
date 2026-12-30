// Внешний вид, общий для всех учётных записей этого компьютера: тема, акцент, размер текста, масштаб и узор
// переписки (в нынешнем клиенте — localStorage и настройки окна).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/mobile.dart';

enum ThemeChoice {
  system('Система'),
  light('Светлая'),
  navy('Тёмно-синяя');

  const ThemeChoice(this.label);
  final String label;
}

/// Как список чатов переходит к темам комнаты.
enum TopicsMotion {
  slide('Сдвиг', 'Темы наезжают справа поверх списка'),
  cascade('Каскад', 'Чаты гаснут, темы выезжают по очереди'),
  unfold('Раскрытие', 'Темы открываются под комнатой'),
  column('Колонка чатов', 'Чаты остаются аватарками слева');

  const TopicsMotion(this.label, this.about);
  final String label, about;
}

/// Цвета акцента: (светлая тема, тёмная тема).
const accents = <String, ({String name, int light, int dark})>{
  'teal': (name: 'Бирюзовый', light: 0xFF1DA88C, dark: 0xFF29D6B8),
  'indigo': (name: 'Индиго', light: 0xFF5C60CD, dark: 0xFF8F94F5),
  'plum': (name: 'Сливовый', light: 0xFF9254BE, dark: 0xFFC492F0),
  'amber': (name: 'Янтарный', light: 0xFFBA7826, dark: 0xFFECB05C),
};

const chatPatterns = <String, String>{'': 'Без узора', 'pets': 'Питомцы', 'doodles': 'Каракули', 'summer': 'Лето', 'daily': 'Будни', 'steampunk': 'Стимпанк'};

/// Прозрачность узора по трём степеням заметности; в тёмной теме базы выше.
const patternAlpha = (light: [.045, .07, .105], dark: [.055, .085, .13]);

class Appearance extends ChangeNotifier {
  Appearance([this.file, this.roaming]) {
    try {
      var json = <String, dynamic>{};
      try {
        json = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      } catch (_) {
        if (roaming == null) rethrow;
      }
      // «Высокая доступность»: выбранное на другом компьютере важнее местного
      if (roaming != null && roaming!.existsSync()) {
        json = {...json, ...appearanceFromElectron(jsonDecode(roaming!.readAsStringSync()) as Map<String, dynamic>)};
      }
      theme = ThemeChoice.values.asNameMap()[json['theme']] ?? theme;
      if (accents.containsKey(json['accent'])) accent = json['accent'] as String;
      if (const ['small', 'medium', 'large'].contains(json['textSize'])) textSize = json['textSize'] as String;
      // На телефоне интерфейс не масштабируется: там свои размеры
      if (!isMobile && const [80, 90, 100].contains(json['scale'])) scale = json['scale'] as int;
      if (chatPatterns.containsKey(json['pattern'])) pattern = json['pattern'] as String;
      if (const [1, 2, 3].contains(json['patternLevel'])) patternLevel = json['patternLevel'] as int;
      hideSidebar = json['hideSidebar'] == true;
      topicsMotion = TopicsMotion.values.asNameMap()[json['topicsMotion']] ?? topicsMotion;
    } catch (_) {
      // файла нет или он испорчен — настройки по умолчанию
    }
  }

  /// null — не сохранять (тесты).
  final File? file;
  /// Копия оформления на сетевом диске, в формате app-settings.json клиента на Electron.
  final File? roaming;

  var theme = ThemeChoice.system;
  var accent = 'teal';
  var textSize = 'medium';
  var scale = 100;
  var pattern = '';
  var patternLevel = 2;
  var hideSidebar = false;
  var topicsMotion = TopicsMotion.slide;

  /// Размер шрифта сообщений относительно обычного (--font-size 13, 14 и 16).
  double get textFactor => (textSize == 'small' ? 13 : textSize == 'large' ? 16 : 14) / 14 * (isMobile ? 17 / 14.5 : 1);

  void change({ThemeChoice? theme, String? accent, String? textSize, int? scale, String? pattern, int? patternLevel, bool? hideSidebar, TopicsMotion? topicsMotion}) {
    this.theme = theme ?? this.theme;
    this.accent = accent ?? this.accent;
    this.textSize = textSize ?? this.textSize;
    this.scale = scale ?? this.scale;
    this.pattern = pattern ?? this.pattern;
    this.patternLevel = patternLevel ?? this.patternLevel;
    this.hideSidebar = hideSidebar ?? this.hideSidebar;
    this.topicsMotion = topicsMotion ?? this.topicsMotion;
    try {
      file?.parent.createSync(recursive: true);
      file?.writeAsStringSync(jsonEncode({
        'theme': this.theme.name,
        'accent': this.accent,
        'textSize': this.textSize,
        'scale': this.scale,
        'pattern': this.pattern,
        'patternLevel': this.patternLevel,
        'hideSidebar': this.hideSidebar,
        'topicsMotion': this.topicsMotion.name,
      }));
      roaming?.parent.createSync(recursive: true);
      roaming?.writeAsStringSync(jsonEncode({
        'theme': this.theme.name,
        'accent': this.accent,
        'fontSize': this.textSize,
        'uiScale': this.scale,
        'chatPattern': this.pattern,
        'chatPatternLevel': this.patternLevel,
        'topicsMotion': this.topicsMotion.name,
      }));
    } on FileSystemException {
      // не записалось — выбор не переживёт перезапуск
    }
    notifyListeners();
  }
}

/// Внешний вид окна. Заменяется при запуске на сохранённый.
Appearance appearance = Appearance();

/// app-settings.json клиента на Electron в полях этого клиента.
Map<String, Object> appearanceFromElectron(Map<String, dynamic> old) {
  final scale = old['uiScale'];
  return {
    if (const ['system', 'light', 'navy'].contains(old['theme'])) 'theme': old['theme'] as String,
    if (old['accent'] is String) 'accent': old['accent'] as String,
    if (old['fontSize'] is String) 'textSize': old['fontSize'] as String,
    // У прежнего клиента масштаб был от 50 до 200, здесь — 80, 90 или 100
    if (scale is num) 'scale': scale < 85 ? 80 : scale < 95 ? 90 : 100,
    if (old['chatPattern'] is String) 'pattern': old['chatPattern'] as String,
    if (old['chatPatternLevel'] is int) 'patternLevel': old['chatPatternLevel'] as int,
    // У прежнего клиента этой настройки не было; поле пишет этот клиент в копию «Высокой доступности»
    if (old['topicsMotion'] is String) 'topicsMotion': old['topicsMotion'] as String,
  };
}
