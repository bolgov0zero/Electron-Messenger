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
  data('Данные', 'Что клиент сохранил на этом устройстве'),
  update('Обновление', 'Версия приложения и новые релизы');

  const SettingsSection(this.label, this.about);
  final String label, about;
}

class Nav extends ChangeNotifier {
  var tab = SideTab.chats;
  var section = SettingsSection.profile;

  /// Телефон: раздел настроек открыт поверх списка. На компьютере список и раздел видны вместе.
  var detail = false;

  void open(SideTab value) {
    if (tab == value) return;
    tab = value;
    detail = false;
    notifyListeners();
  }

  void closeDetail() {
    if (!detail) return;
    detail = false;
    notifyListeners();
  }

  void settings(SettingsSection value) {
    tab = SideTab.settings;
    section = value;
    detail = true;
    notifyListeners();
  }
}
