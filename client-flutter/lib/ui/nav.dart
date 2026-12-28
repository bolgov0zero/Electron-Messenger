// Где человек находится: вкладка боковой панели и раздел настроек.
import 'package:flutter/foundation.dart';

enum SideTab { chats, contacts, settings }

enum SettingsSection {
  profile('Профиль', 'Фото, имя и пароль'),
  general('Основные', 'Звук и поведение приложения'),
  appearance('Внешний вид', 'Тема, цвет, узор, размер текста и открытие тем'),
  blocks('Блокировки', 'Люди, которые не могут вам писать'),
  modules('Модули', 'Дополнительные возможности клиента'),
  calls('Звонки', 'Аудио, видео и звонки с других серверов'),
  folders('Папки и пространства', 'Папки чатов и пространства в баре'),
  data('Данные', 'Что клиент сохранил на этом компьютере'),
  update('Обновление', 'Версия приложения и новые релизы');

  const SettingsSection(this.label, this.about);
  final String label, about;
}

class Nav extends ChangeNotifier {
  var tab = SideTab.chats;
  var section = SettingsSection.profile;

  void open(SideTab value) {
    if (tab == value) return;
    tab = value;
    notifyListeners();
  }

  void settings(SettingsSection value) {
    tab = SideTab.settings;
    section = value;
    notifyListeners();
  }
}
