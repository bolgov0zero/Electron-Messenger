// Нативная часть проб этапа 0 для Linux: то, что на macOS сделано в MainFlutterWindow.swift.
#ifndef RUNNER_PROBE_NATIVE_H_
#define RUNNER_PROBE_NATIVE_H_

#include <flutter_linux/flutter_linux.h>

// Канал probe/spellcheck в главном окне: системная проверка орфографии (Enchant и словари Hunspell).
void register_probe_spellcheck(FlView* view);
// Канал probe/window во втором окне: делает его окном входящего звонка.
void register_probe_window(FlView* view);

#endif  // RUNNER_PROBE_NATIVE_H_
