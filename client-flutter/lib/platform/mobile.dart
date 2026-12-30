// Телефон или компьютер. --dart-define=MOBILE=true показывает телефонный интерфейс в окне на компьютере —
// для проверки без симулятора.
import 'dart:io';

const _forced = bool.fromEnvironment('MOBILE');

/// Телефонный интерфейс: одна колонка, переходы вместо окон, долгое нажатие вместо правой кнопки.
final bool isMobile = _forced || Platform.isIOS || Platform.isAndroid;
