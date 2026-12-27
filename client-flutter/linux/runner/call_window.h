#ifndef RUNNER_CALL_WINDOW_H_
#define RUNNER_CALL_WINDOW_H_

#include <flutter_linux/flutter_linux.h>

// Настройка окон звонка (lib/calls). sub = окно звонка, а не главное. Доступ к микрофону и камере Linux не ограничивает.
void register_call_window(FlView* view, gboolean sub);

#endif  // RUNNER_CALL_WINDOW_H_
