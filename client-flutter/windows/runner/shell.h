#ifndef RUNNER_SHELL_H_
#define RUNNER_SHELL_H_

#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <optional>

// Значок в трее, счётчик на панели задач, уведомления, автозапуск и поведение главного окна
// (канал app/shell, lib/platform/app_shell.dart).
void RegisterShell(flutter::FlutterViewController* controller);

// Сообщения главного окна, которые разбирает приложение, а не Flutter.
std::optional<LRESULT> HandleShellMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam);

// Запуск после входа в систему: окно свёрнуто.
bool StartHidden();

#endif  // RUNNER_SHELL_H_
