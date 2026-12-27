#include "call_window.h"

#include <gtk/gtk.h>

#include <cstring>

namespace {

GtkWidget* g_main_view = nullptr;

struct CallWindow {
  FlView* view;
  FlMethodChannel* channel;
  gboolean sub;
  gboolean prepared;
  gboolean placed;
};

GtkWindow* toplevel(GtkWidget* widget) { return GTK_WINDOW(gtk_widget_get_toplevel(widget)); }

const char* text(FlValue* args, const char* key, const char* fallback) {
  if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return fallback;
  FlValue* value = fl_value_lookup_string(args, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : fallback;
}

int number(FlValue* args, const char* key, int fallback) {
  if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return fallback;
  FlValue* value = fl_value_lookup_string(args, key);
  if (value && fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) return static_cast<int>(fl_value_get_float(value));
  if (value && fl_value_get_type(value) == FL_VALUE_TYPE_INT) return static_cast<int>(fl_value_get_int(value));
  return fallback;
}

gboolean flag(FlValue* args, const char* key, gboolean fallback) {
  if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return fallback;
  FlValue* value = fl_value_lookup_string(args, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL ? fl_value_get_bool(value) : fallback;
}

// Крестик не разрушает окно: что делать, решает Dart
gboolean on_delete(GtkWidget*, GdkEvent*, gpointer data) {
  CallWindow* window = static_cast<CallWindow*>(data);
  fl_method_channel_invoke_method(window->channel, "closeRequested", nullptr, nullptr, nullptr, nullptr);
  return TRUE;
}

GdkRectangle work_area(GtkWindow* window) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (!monitor) monitor = gdk_display_get_monitor(display, 0);
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  return area;
}

void setup(CallWindow* call, FlValue* args) {
  GtkWindow* window = toplevel(GTK_WIDGET(call->view));
  if (!call->prepared) {
    call->prepared = TRUE;
    g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), call);
  }
  if (strcmp(text(args, "kind", ""), "incoming") == 0) {
    GtkWidget* titlebar = gtk_window_get_titlebar(window);
    if (titlebar) gtk_widget_hide(titlebar);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_UTILITY);
    gtk_window_set_focus_on_map(window, FALSE);
    gtk_window_set_skip_taskbar_hint(window, TRUE);
    gtk_window_set_keep_above(window, TRUE);
    const int width = number(args, "width", 348), height = number(args, "height", 160);
    // Размер задаётся содержимому: размер самого окна GTK считает вместе с тенью своей шапки
    gtk_widget_set_size_request(GTK_WIDGET(call->view), width, height);
    gtk_window_resize(window, width, height);
    const GdkRectangle area = work_area(window);
    gtk_window_move(window, area.x + area.width - width - 12, area.y + 12);
    gtk_widget_show(GTK_WIDGET(window));
    return;
  }
  const char* title = text(args, "title", "Звонок");
  gtk_window_set_title(window, title);
  GtkWidget* titlebar = gtk_window_get_titlebar(window);
  if (titlebar && GTK_IS_HEADER_BAR(titlebar)) gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  gtk_widget_set_size_request(GTK_WIDGET(call->view), 560, 420);
  if (!call->placed) {
    call->placed = TRUE;
    gtk_window_resize(window, 1040, 700);
    const GdkRectangle area = work_area(window);
    gtk_window_move(window, area.x + (area.width - 1040) / 2, area.y + (area.height - 700) / 2);
  }
}

// ---- Показ экрана: плашка «Остановить» (shareframe.js). Рамки в Linux нет, как и в Electron ----
struct Share {
  GtkWidget* pill;
  cairo_surface_t* image;
  GdkRectangle button;
  FlMethodChannel* channel;
};
Share g_share = {};

void stop_share() {
  if (g_share.pill) gtk_widget_destroy(g_share.pill);
  if (g_share.image) cairo_surface_destroy(g_share.image);
  g_share = {};
}

gboolean draw_pill(GtkWidget*, cairo_t* cr, gpointer) {
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_surface(cr, g_share.image, 0, 0);
  cairo_paint(cr);
  return TRUE;
}

gboolean click_pill(GtkWidget*, GdkEventButton* event, gpointer) {
  const GdkRectangle b = g_share.button;
  if (event->x >= b.x && event->x < b.x + b.width && event->y >= b.y && event->y < b.y + b.height && g_share.channel) {
    fl_method_channel_invoke_method(g_share.channel, "shareStop", nullptr, nullptr, nullptr, nullptr);
  }
  return TRUE;
}

double real(FlValue* args, const char* key) {
  FlValue* value = args ? fl_value_lookup_string(args, key) : nullptr;
  if (value && fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) return fl_value_get_float(value);
  if (value && fl_value_get_type(value) == FL_VALUE_TYPE_INT) return static_cast<double>(fl_value_get_int(value));
  return 0;
}

void start_share(FlValue* args, FlMethodChannel* channel) {
  stop_share();
  FlValue* bytes = args ? fl_value_lookup_string(args, "pill") : nullptr;
  const int width = number(args, "width", 0), height = number(args, "height", 0);
  if (!bytes || fl_value_get_type(bytes) != FL_VALUE_TYPE_UINT8_LIST || width <= 0 || height <= 0 ||
      fl_value_get_length(bytes) < static_cast<size_t>(width) * height * 4) {
    return;
  }
  const double scale = real(args, "scale") > 0 ? real(args, "scale") : 1;
  g_share.channel = channel;
  g_share.button = {static_cast<int>(real(args, "bx")), static_cast<int>(real(args, "by")), static_cast<int>(real(args, "bw")),
                    static_cast<int>(real(args, "bh"))};
  g_share.image = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
  cairo_surface_flush(g_share.image);
  const uint8_t* from = fl_value_get_uint8_list(bytes);
  unsigned char* to = cairo_image_surface_get_data(g_share.image);
  const int stride = cairo_image_surface_get_stride(g_share.image);
  // RGBA → BGRA: так cairo хранит точки на x86 и ARM
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      const uint8_t* s = from + (static_cast<size_t>(y) * width + x) * 4;
      unsigned char* d = to + static_cast<size_t>(y) * stride + x * 4;
      d[0] = s[2];
      d[1] = s[1];
      d[2] = s[0];
      d[3] = s[3];
    }
  }
  cairo_surface_mark_dirty(g_share.image);
  cairo_surface_set_device_scale(g_share.image, scale, scale);

  GtkWidget* pill = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  g_share.pill = pill;
  GtkWindow* window = GTK_WINDOW(pill);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_window_stick(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(pill));
  if (visual) gtk_widget_set_visual(pill, visual);
  gtk_widget_set_app_paintable(pill, TRUE);
  gtk_widget_add_events(pill, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK);
  g_signal_connect(pill, "draw", G_CALLBACK(draw_pill), nullptr);
  g_signal_connect(pill, "button-release-event", G_CALLBACK(click_pill), nullptr);
  const int w = static_cast<int>(width / scale + .5), h = static_cast<int>(height / scale + .5);
  gtk_window_set_default_size(window, w, h);
  gtk_widget_set_size_request(pill, w, h);
  const GdkRectangle area = work_area(window);
  gtk_window_move(window, area.x + (area.width - w) / 2, area.y + 12);
  gtk_widget_show(pill);
}

void handle(FlMethodChannel*, FlMethodCall* method_call, gpointer data) {
  CallWindow* call = static_cast<CallWindow*>(data);
  const char* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlValue) result = nullptr;

  if (strcmp(method, "mediaStatus") == 0) {
    result = fl_value_new_map();
    fl_value_set_string_take(result, "microphone", fl_value_new_string("granted"));
    fl_value_set_string_take(result, "camera", fl_value_new_string("granted"));
    fl_value_set_string_take(result, "screen", fl_value_new_string("granted"));
  } else if (strcmp(method, "mediaGranted") == 0 || strcmp(method, "mediaAccess") == 0) {
    result = fl_value_new_bool(TRUE);
  } else if (strcmp(method, "mediaAsk") == 0) {
    result = fl_value_new_map();
    fl_value_set_string_take(result, "status", fl_value_new_string("granted"));
    fl_value_set_string_take(result, "opened", fl_value_new_bool(FALSE));
  } else if (!call->sub) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  } else if (strcmp(method, "shareStart") == 0) {
    start_share(args, call->channel);
  } else if (strcmp(method, "shareStop") == 0) {
    stop_share();
  } else if (strcmp(method, "setup") == 0) {
    setup(call, args);
  } else if (strcmp(method, "show") == 0) {
    GtkWindow* window = toplevel(GTK_WIDGET(call->view));
    if (flag(args, "activate", TRUE)) {
      gtk_window_present(window);
    } else {
      gtk_window_set_focus_on_map(window, FALSE);
      gtk_widget_show(GTK_WIDGET(window));
    }
  } else if (strcmp(method, "hide") == 0) {
    gtk_widget_hide(GTK_WIDGET(toplevel(GTK_WIDGET(call->view))));
  } else if (strcmp(method, "title") == 0) {
    GtkWindow* window = toplevel(GTK_WIDGET(call->view));
    const char* title = text(args, "text", "Звонок");
    gtk_window_set_title(window, title);
    GtkWidget* titlebar = gtk_window_get_titlebar(window);
    if (titlebar && GTK_IS_HEADER_BAR(titlebar)) gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  } else if (strcmp(method, "drag") == 0) {
    // За системную шапку окно тянут и так
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  fl_method_call_respond_success(method_call, result, nullptr);
}

}  // namespace

void register_call_window(FlView* view, gboolean sub) {
  if (!sub) g_main_view = GTK_WIDGET(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // Окна звонка живут, пока живёт приложение
  CallWindow* window = g_new0(CallWindow, 1);
  window->view = view;
  window->sub = sub;
  window->channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "app/callwin", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(window->channel, handle, window, nullptr);
}
