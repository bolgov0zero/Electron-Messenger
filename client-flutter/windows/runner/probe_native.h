// Нативная часть проб этапа 0 для Windows: то, что на macOS сделано в MainFlutterWindow.swift.
#ifndef RUNNER_PROBE_NATIVE_H_
#define RUNNER_PROBE_NATIVE_H_

#include <flutter/flutter_view_controller.h>

// Канал probe/spellcheck в главном окне: системная проверка орфографии (ISpellChecker).
void RegisterProbeSpellCheck(flutter::FlutterViewController* controller);
// Канал probe/window во втором окне: делает его окном входящего звонка.
void RegisterProbeWindow(flutter::FlutterViewController* controller);

#endif  // RUNNER_PROBE_NATIVE_H_
