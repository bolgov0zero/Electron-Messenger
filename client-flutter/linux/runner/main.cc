#include "my_application.h"

int main(int argc, char** argv) {
  // Wayland не даёт окну звонка держаться поверх других и не красть фокус, поэтому приложение идёт через XWayland.
  // Заданное снаружи значение не меняется
  g_setenv("GDK_BACKEND", "x11", FALSE);
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
