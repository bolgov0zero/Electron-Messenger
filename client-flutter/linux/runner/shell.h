#ifndef RUNNER_SHELL_H_
#define RUNNER_SHELL_H_

#include <flutter_linux/flutter_linux.h>

// Значок в трее, уведомления, счётчик в доке и поведение главного окна (канал app/shell,
// lib/platform/app_shell.dart). Вызывать до realize: свой обработчик крестика должен стоять раньше Flutter.
void register_shell(FlView* view, GtkWindow* window);

#endif  // RUNNER_SHELL_H_
