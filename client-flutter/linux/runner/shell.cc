#include "shell.h"

#include <dlfcn.h>
#include <gtk/gtk.h>
#include <glib/gstdio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>

namespace {

// Имя ярлыка и значка из установщика (installer/linux.sh): по нему система подписывает уведомление и ставит счётчик
constexpr char kDesktopId[] = "electron";

// libayatana-appindicator берётся при запуске: без неё приложение работает, только без значка
struct Indicator {
  void* (*create)(const char*, const char*, int);
  void (*set_status)(void*, int);
  void (*set_icon_theme_path)(void*, const char*);
  void (*set_icon_full)(void*, const char*, const char*);
  void (*set_menu)(void*, GtkMenu*);
  void (*set_title)(void*, const char*);
  void* handle = nullptr;
};

FlMethodChannel* g_channel = nullptr;
GtkWindow* g_window = nullptr;
Indicator g_api;
void* g_indicator = nullptr;
GtkWidget* g_label_item = nullptr;
gchar* g_label = nullptr;
gchar* g_icon_dir = nullptr;
GDBusConnection* g_bus = nullptr;
GHashTable* g_notifications = nullptr;  // номер в системе → номер приложения
gboolean g_markup = FALSE;
gboolean g_quitting = FALSE;

void send(const char* method, FlValue* args) {
  fl_method_channel_invoke_method(g_channel, method, args, nullptr, nullptr, nullptr);
}

FlValue* find(FlValue* map, const char* key) {
  if (!map || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return nullptr;
  return fl_value_lookup_string(map, key);
}

const char* text(FlValue* map, const char* key) {
  FlValue* v = find(map, key);
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_STRING ? fl_value_get_string(v) : "";
}

double number(FlValue* map, const char* key, double fallback) {
  FlValue* v = find(map, key);
  if (!v) return fallback;
  if (fl_value_get_type(v) == FL_VALUE_TYPE_INT) return static_cast<double>(fl_value_get_int(v));
  if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT) return fl_value_get_float(v);
  return fallback;
}

gboolean flag(FlValue* map, const char* key) {
  FlValue* v = find(map, key);
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(v);
}

GdkRectangle work_area() {
  GdkRectangle area = {0, 0, 1920, 1080};
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(g_window));
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(g_window));
  GdkMonitor* monitor = gdk ? gdk_display_get_monitor_at_window(display, gdk) : gdk_display_get_monitor(display, 0);
  if (monitor) gdk_monitor_get_workarea(monitor, &area);
  return area;
}

// Окно обязано помещаться в рабочую область экрана, даже если та меньше 1000×700
void limits(FlValue* args) {
  const GdkRectangle area = work_area();
  GdkGeometry geometry = {};
  geometry.min_width = MIN(static_cast<int>(number(args, "minWidth", 1000)), area.width);
  geometry.min_height = MIN(static_cast<int>(number(args, "minHeight", 700)), area.height);
  gtk_window_set_geometry_hints(g_window, nullptr, &geometry, GDK_HINT_MIN_SIZE);
}

void restore(FlValue* bounds) {
  const int width = static_cast<int>(number(bounds, "width", 0));
  const int height = static_cast<int>(number(bounds, "height", 0));
  if (width <= 0 || height <= 0) return;
  const GdkRectangle rect = {static_cast<int>(number(bounds, "x", 0)), static_cast<int>(number(bounds, "y", 0)), width, height};
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(g_window));
  // Монитор могли отключить: вне экранов окно не ставим
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkRectangle monitor;
    gdk_monitor_get_geometry(gdk_display_get_monitor(display, i), &monitor);
    if (gdk_rectangle_intersect(&rect, &monitor, nullptr)) {
      gtk_window_move(g_window, rect.x, rect.y);
      gtk_window_resize(g_window, width, height);
      return;
    }
  }
}

void show_window() {
  gtk_widget_show(GTK_WIDGET(g_window));
  gtk_window_deiconify(g_window);
#ifdef GDK_WINDOWING_X11
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(g_window));
  if (gdk && GDK_IS_X11_WINDOW(gdk)) {
    gtk_window_present_with_time(g_window, gdk_x11_get_server_time(gdk));
    return;
  }
#endif
  gtk_window_present(g_window);
}

// ── Значок ──

bool load_indicator() {
  if (g_api.handle) return true;
  void* handle = dlopen("libayatana-appindicator3.so.1", RTLD_LAZY);
  if (!handle) handle = dlopen("libappindicator3.so.1", RTLD_LAZY);
  if (!handle) return false;
  *reinterpret_cast<void**>(&g_api.create) = dlsym(handle, "app_indicator_new");
  *reinterpret_cast<void**>(&g_api.set_status) = dlsym(handle, "app_indicator_set_status");
  *reinterpret_cast<void**>(&g_api.set_icon_theme_path) = dlsym(handle, "app_indicator_set_icon_theme_path");
  *reinterpret_cast<void**>(&g_api.set_icon_full) = dlsym(handle, "app_indicator_set_icon_full");
  *reinterpret_cast<void**>(&g_api.set_menu) = dlsym(handle, "app_indicator_set_menu");
  *reinterpret_cast<void**>(&g_api.set_title) = dlsym(handle, "app_indicator_set_title");
  if (!g_api.create || !g_api.set_status || !g_api.set_icon_theme_path || !g_api.set_icon_full || !g_api.set_menu) return false;
  g_api.handle = handle;
  return true;
}

void create_indicator() {
  if (g_indicator || !load_indicator()) return;
  g_indicator = g_api.create("electron-messenger", "mail-unread", 0 /* APPLICATION_STATUS */);
  GtkWidget* menu = gtk_menu_new();
  g_label_item = gtk_menu_item_new_with_label("Electron");
  gtk_widget_set_sensitive(g_label_item, FALSE);
  GtkWidget* open = gtk_menu_item_new_with_label("Открыть");
  g_signal_connect(open, "activate", G_CALLBACK(+[](GtkMenuItem*, gpointer) { send("activate", nullptr); }), nullptr);
  GtkWidget* quit = gtk_menu_item_new_with_label("Выйти");
  g_signal_connect(quit, "activate", G_CALLBACK(+[](GtkMenuItem*, gpointer) { send("quit", nullptr); }), nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), g_label_item);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), open);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit);
  gtk_widget_show_all(menu);
  g_api.set_menu(g_indicator, GTK_MENU(menu));
}

// Значок берётся по имени файла из папки; имя — по содержимому, иначе панель покажет прежнюю картинку
void set_icon(FlValue* args) {
  FlValue* icon = find(args, "icon");
  if (!g_indicator || !icon || fl_value_get_type(icon) != FL_VALUE_TYPE_UINT8_LIST) return;
  const uint8_t* data = fl_value_get_uint8_list(icon);
  const size_t length = fl_value_get_length(icon);
  g_autofree gchar* sum = g_compute_checksum_for_data(G_CHECKSUM_SHA1, data, length);
  g_autofree gchar* name = g_strdup_printf("tray-%.12s", sum);
  g_autofree gchar* file = g_strdup_printf("%s/%s.png", g_icon_dir, name);
  if (!g_file_test(file, G_FILE_TEST_EXISTS)) {
    g_mkdir_with_parents(g_icon_dir, 0700);
    g_file_set_contents(file, reinterpret_cast<const gchar*>(data), length, nullptr);
  }
  g_api.set_icon_theme_path(g_indicator, g_icon_dir);
  g_api.set_icon_full(g_indicator, name, g_label);
  g_api.set_status(g_indicator, 1 /* ACTIVE */);
}

// ── Уведомления ──

void on_action(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*, GVariant* parameters, gpointer) {
  guint32 id = 0;
  const gchar* action = nullptr;
  g_variant_get(parameters, "(u&s)", &id, &action);
  gpointer ours = nullptr;
  if (!g_hash_table_lookup_extended(g_notifications, GUINT_TO_POINTER(id), nullptr, &ours)) return;
  g_hash_table_remove(g_notifications, GUINT_TO_POINTER(id));
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "id", fl_value_new_int(GPOINTER_TO_INT(ours)));
  send("notification", args);
}

GDBusConnection* bus() {
  if (g_bus) return g_bus;
  g_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (!g_bus) return nullptr;
  g_notifications = g_hash_table_new(g_direct_hash, g_direct_equal);
  g_dbus_connection_signal_subscribe(g_bus, nullptr, "org.freedesktop.Notifications", "ActionInvoked", "/org/freedesktop/Notifications",
                                     nullptr, G_DBUS_SIGNAL_FLAGS_NONE, on_action, nullptr, nullptr);
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(g_bus, "org.freedesktop.Notifications", "/org/freedesktop/Notifications",
                                                          "org.freedesktop.Notifications", "GetCapabilities", nullptr,
                                                          G_VARIANT_TYPE("(as)"), G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, nullptr);
  if (reply) {
    g_autofree const gchar** capabilities = nullptr;
    g_variant_get(reply, "(^a&s)", &capabilities);
    g_markup = capabilities && g_strv_contains(capabilities, "body-markup");
  }
  return g_bus;
}

struct Pending {
  FlMethodCall* call;
  int id;
};

void on_notified(GObject* source, GAsyncResult* result, gpointer data) {
  Pending* pending = static_cast<Pending*>(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
  g_autoptr(FlValue) value = nullptr;
  if (reply) {
    guint32 shown = 0;
    g_variant_get(reply, "(u)", &shown);
    g_hash_table_insert(g_notifications, GUINT_TO_POINTER(shown), GINT_TO_POINTER(pending->id));
  } else {
    value = fl_value_new_string(error->message);
  }
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  fl_method_call_respond(pending->call, response, nullptr);
  g_object_unref(pending->call);
  g_free(pending);
}

void notify(FlMethodCall* call, FlValue* args) {
  GDBusConnection* connection = bus();
  if (!connection) {
    g_autoptr(FlValue) value = fl_value_new_string("нет шины сеанса");
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  g_autofree gchar* body = g_markup ? g_markup_escape_text(text(args, "body"), -1) : g_strdup(text(args, "body"));
  const gchar* actions[] = {"default", "Открыть", nullptr};
  GVariantBuilder hints;
  g_variant_builder_init(&hints, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&hints, "{sv}", "desktop-entry", g_variant_new_string(kDesktopId));
  Pending* pending = g_new0(Pending, 1);
  pending->call = FL_METHOD_CALL(g_object_ref(call));
  pending->id = static_cast<int>(number(args, "id", 0));
  g_dbus_connection_call(connection, "org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications", "Notify",
                         g_variant_new("(susss^asa{sv}i)", "Electron", 0, kDesktopId, text(args, "title"), body, actions, &hints, -1),
                         G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 5000, nullptr, on_notified, pending);
}

// Счётчик на значке в доке (Unity LauncherEntry — его понимают и Ubuntu Dock, и KDE)
void badge(int count) {
  GDBusConnection* connection = bus();
  if (!connection) return;
  GVariantBuilder properties;
  g_variant_builder_init(&properties, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&properties, "{sv}", "count", g_variant_new_int64(count));
  g_variant_builder_add(&properties, "{sv}", "count-visible", g_variant_new_boolean(count > 0));
  g_autofree gchar* uri = g_strdup_printf("application://%s.desktop", kDesktopId);
  g_dbus_connection_emit_signal(connection, nullptr, "/com/canonical/unity/launcherentry/electron_messenger",
                                "com.canonical.Unity.LauncherEntry", "Update", g_variant_new("(sa{sv})", uri, &properties), nullptr);
}

// ── Канал ──

// Проверка орфографии через Enchant; библиотека и словари берутся из системы, без них подчёркивания нет
struct Enchant {
  void* broker = nullptr;
  void* russian = nullptr;
  void* english = nullptr;
  int (*check)(void*, const char*, ssize_t) = nullptr;
};

const Enchant& enchant() {
  static const Enchant api = [] {
    Enchant e;
    void* handle = dlopen("libenchant-2.so.2", RTLD_LAZY);
    if (!handle) return e;
    void* (*init)() = nullptr;
    int (*exists)(void*, const char*) = nullptr;
    void* (*request)(void*, const char*) = nullptr;
    *reinterpret_cast<void**>(&init) = dlsym(handle, "enchant_broker_init");
    *reinterpret_cast<void**>(&exists) = dlsym(handle, "enchant_broker_dict_exists");
    *reinterpret_cast<void**>(&request) = dlsym(handle, "enchant_broker_request_dict");
    *reinterpret_cast<void**>(&e.check) = dlsym(handle, "enchant_dict_check");
    if (!init || !exists || !request || !e.check) return e;
    e.broker = init();
    if (exists(e.broker, "ru_RU")) e.russian = request(e.broker, "ru_RU");
    if (exists(e.broker, "en_US")) e.english = request(e.broker, "en_US");
    return e;
  }();
  return api;
}

// Слова с ошибками из списка; без словаря ошибок нет
void spell(void* dictionary, FlValue* words, FlValue* wrong) {
  if (!dictionary || !words || fl_value_get_type(words) != FL_VALUE_TYPE_LIST) return;
  for (size_t i = 0; i < fl_value_get_length(words); i++) {
    FlValue* item = fl_value_get_list_value(words, i);
    if (fl_value_get_type(item) != FL_VALUE_TYPE_STRING) continue;
    const char* word = fl_value_get_string(item);
    if (enchant().check(dictionary, word, strlen(word)) > 0) fl_value_append(wrong, item);
  }
}

void handle(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlValue) value = nullptr;
  if (strcmp(method, "spell") == 0) {
    value = fl_value_new_list();
    spell(enchant().russian, find(args, "ru"), value);
    spell(enchant().english, find(args, "en"), value);
  } else if (strcmp(method, "start") == 0) {
    limits(args);
    restore(find(args, "bounds"));
    value = fl_value_new_map();
    fl_value_set_string_take(value, "taskbarDark", fl_value_new_bool(TRUE));
  } else if (strcmp(method, "tray") == 0) {
    g_free(g_label);
    g_label = g_strdup(text(args, "label"));
    create_indicator();
    if (g_label_item) gtk_menu_item_set_label(GTK_MENU_ITEM(g_label_item), g_label);
    if (g_indicator && g_api.set_title) g_api.set_title(g_indicator, g_label);
    set_icon(args);
  } else if (strcmp(method, "trayIcon") == 0) {
    set_icon(args);
  } else if (strcmp(method, "badge") == 0) {
    badge(static_cast<int>(number(args, "count", 0)));
  } else if (strcmp(method, "flash") == 0) {
    gtk_window_set_urgency_hint(g_window, flag(args, "on"));
  } else if (strcmp(method, "notify") == 0) {
    notify(call, args);
    return;
  } else if (strcmp(method, "show") == 0) {
    show_window();
  } else if (strcmp(method, "allowForeground") == 0) {
    // на Linux не нужно
  } else if (strcmp(method, "quit") == 0) {
    g_quitting = TRUE;
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    fl_method_call_respond(call, response, nullptr);
    g_application_quit(G_APPLICATION(gtk_window_get_application(g_window)));
    return;
  } else if (strcmp(method, "resize") == 0) {
    limits(args);
    if (!gtk_window_is_maximized(g_window)) {
      int width = 0, height = 0;
      gtk_window_get_size(g_window, &width, &height);
      gtk_window_resize(g_window, MAX(width + static_cast<int>(number(args, "delta", 0)), 400), height);
    }
  } else {
    g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(call, response, nullptr);
    return;
  }
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  fl_method_call_respond(call, response, nullptr);
}

gboolean on_delete(GtkWidget* window, GdkEvent*, gpointer) {
  if (g_quitting) return FALSE;
  // Крестик прячет окно: вернуть — повторным запуском или из меню значка, выйти — тоже из меню
  gtk_widget_hide(window);
  return TRUE;
}

gboolean on_configure(GtkWidget* widget, GdkEvent*, gpointer) {
  if (!gtk_widget_get_visible(widget) || gtk_window_is_maximized(g_window)) return FALSE;
  int x = 0, y = 0, width = 0, height = 0;
  gtk_window_get_position(g_window, &x, &y);
  gtk_window_get_size(g_window, &width, &height);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "x", fl_value_new_int(x));
  fl_value_set_string_take(args, "y", fl_value_new_int(y));
  fl_value_set_string_take(args, "width", fl_value_new_int(width));
  fl_value_set_string_take(args, "height", fl_value_new_int(height));
  send("bounds", args);
  return FALSE;
}

}  // namespace

void register_shell(FlView* view, GtkWindow* window) {
  g_window = window;
  g_label = g_strdup("Electron");
  g_icon_dir = g_build_filename(g_get_user_runtime_dir(), "electron-messenger-flutter", nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "app/shell", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, handle, nullptr, nullptr);
  g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), nullptr);
  g_signal_connect(window, "configure-event", G_CALLBACK(on_configure), nullptr);
}
