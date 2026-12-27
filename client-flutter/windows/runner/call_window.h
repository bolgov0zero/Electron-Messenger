#ifndef RUNNER_CALL_WINDOW_H_
#define RUNNER_CALL_WINDOW_H_

#include <flutter/flutter_view_controller.h>

// Настройка окон звонка (lib/calls) и доступ к микрофону и камере. sub = окно звонка, а не главное.
void RegisterCallWindow(flutter::FlutterViewController* controller, bool sub);

#endif  // RUNNER_CALL_WINDOW_H_
