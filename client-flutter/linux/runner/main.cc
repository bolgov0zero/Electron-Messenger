#include "my_application.h"

int main(int argc, char** argv) {
  // Wayland не даёт окну держаться поверх других и не красть фокус, поэтому приложение идёт через XWayland.
  // Без GDK_GL=gles второе окно там остаётся пустым. Заданные снаружи значения не меняются
  g_setenv("GDK_BACKEND", "x11", FALSE);
  g_setenv("GDK_GL", "gles", FALSE);
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
