#include "probe_native.h"

#include <enchant.h>
#include <gtk/gtk.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstring>

namespace {

GtkWidget* g_main_view = nullptr;

FlMethodChannel* add_channel(FlView* view, const char* name, FlMethodChannelMethodCallHandler handler, gpointer data) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // Канал живёт, пока живёт приложение
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), name, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handler, data, nullptr);
  return channel;
}

// ── Орфография ──

EnchantDict* dictionary(const char* language) {
  static EnchantBroker* broker = enchant_broker_init();
  static GHashTable* dictionaries = g_hash_table_new(g_str_hash, g_str_equal);
  gpointer found = nullptr;
  if (g_hash_table_lookup_extended(dictionaries, language, nullptr, &found)) return static_cast<EnchantDict*>(found);
  EnchantDict* dict = enchant_broker_request_dict(broker, language);
  g_hash_table_insert(dictionaries, g_strdup(language), dict);
  return dict;
}

// Слово проверяется словарём своего алфавита; смешанные слова не проверяются
void check_word(const char* word, gsize bytes, int start, int end, FlValue* found) {
  bool cyrillic = false, latin = false;
  for (const char* p = word; p < word + bytes; p = g_utf8_next_char(p)) {
    const GUnicodeScript script = g_unichar_get_script(g_utf8_get_char(p));
    cyrillic = cyrillic || script == G_UNICODE_SCRIPT_CYRILLIC;
    latin = latin || script == G_UNICODE_SCRIPT_LATIN;
  }
  if (cyrillic == latin) return;
  EnchantDict* dict = dictionary(cyrillic ? "ru_RU" : "en_US");
  if (!dict || enchant_dict_check(dict, word, bytes) <= 0) return;

  g_autoptr(FlValue) suggestions = fl_value_new_list();
  size_t count = 0;
  char** list = enchant_dict_suggest(dict, word, bytes, &count);
  for (size_t i = 0; i < count && i < 5; i++) fl_value_append_take(suggestions, fl_value_new_string(list[i]));
  if (list) enchant_dict_free_string_list(dict, list);

  FlValue* item = fl_value_new_map();
  fl_value_set_string_take(item, "start", fl_value_new_int(start));
  fl_value_set_string_take(item, "end", fl_value_new_int(end));
  fl_value_set_string(item, "suggestions", suggestions);
  fl_value_append_take(found, item);
}

// Позиции отдаются в единицах UTF-16, как их считает Dart
void check_text(const char* text, FlValue* found) {
  const char* word = nullptr;
  int offset = 0, start = 0;
  for (const char* p = text;; p = g_utf8_next_char(p)) {
    const gunichar c = *p ? g_utf8_get_char(p) : 0;
    const bool letter = c && (g_unichar_isalpha(c) || g_unichar_ismark(c) ||
                              (word && (c == '\'' || c == '-') && g_unichar_isalpha(g_utf8_get_char(g_utf8_next_char(p)))));
    if (letter && !word) {
      word = p;
      start = offset;
    } else if (!letter && word) {
      check_word(word, p - word, start, offset, found);
      word = nullptr;
    }
    if (!c) break;
    offset += c > 0xFFFF ? 2 : 1;
  }
}

void spellcheck_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  FlValue* argument = fl_method_call_get_args(call);
  if (strcmp(fl_method_call_get_name(call), "check") != 0 || fl_value_get_type(argument) != FL_VALUE_TYPE_STRING) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) found = fl_value_new_list();
  check_text(fl_value_get_string(argument), found);
  fl_method_call_respond_success(call, found, nullptr);
}

// ── Окно входящего звонка ──

struct Report {
  FlMethodCall* call;
  GtkWindow* window;
};

GtkWindow* toplevel(GtkWidget* widget) { return GTK_WINDOW(gtk_widget_get_toplevel(widget)); }

// Оконный менеджер применяет свойства не сразу, поэтому ответ — через полсекунды после показа
gboolean report(gpointer data) {
  Report* r = static_cast<Report*>(data);
  GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(r->window));
  bool x11 = false;
#ifdef GDK_WINDOWING_X11
  x11 = GDK_IS_X11_DISPLAY(gdk_display_get_default());
#endif
  int x = 0, y = 0, width = 0, height = 0;
  gtk_window_get_position(r->window, &x, &y);
  gtk_window_get_size(r->window, &width, &height);
  g_autoptr(FlValue) info = fl_value_new_map();
  fl_value_set_string_take(info, "backend", fl_value_new_string(x11 ? "x11" : "wayland"));
  fl_value_set_string_take(info, "above", fl_value_new_bool((gdk_window_get_state(gdk) & GDK_WINDOW_STATE_ABOVE) != 0));
  fl_value_set_string_take(info, "isKey", fl_value_new_bool(gtk_window_is_active(r->window)));
  fl_value_set_string_take(info, "mainFocused", fl_value_new_bool(g_main_view && gtk_window_is_active(toplevel(g_main_view))));
  // Исключить окно из захвата экрана ни X11, ни Wayland не позволяют
  fl_value_set_string_take(info, "captureExcluded", fl_value_new_bool(FALSE));
  fl_value_set_string_take(info, "x", fl_value_new_int(x));
  fl_value_set_string_take(info, "y", fl_value_new_int(y));
  fl_value_set_string_take(info, "width", fl_value_new_int(width));
  fl_value_set_string_take(info, "height", fl_value_new_int(height));
  fl_method_call_respond_success(r->call, info, nullptr);
  g_object_unref(r->call);
  delete r;
  return G_SOURCE_REMOVE;
}

void window_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  if (strcmp(fl_method_call_get_name(call), "asIncomingCall") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  GtkWindow* window = toplevel(GTK_WIDGET(data));
  GtkWidget* titlebar = gtk_window_get_titlebar(window);
  if (titlebar) gtk_widget_hide(titlebar);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_keep_above(window, TRUE);
  // Размер задаётся содержимому: размер самого окна GTK считает вместе с тенью своей шапки
  gtk_widget_set_size_request(GTK_WIDGET(data), 360, 176);
  gtk_window_resize(window, 360, 176);
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (!monitor) monitor = gdk_display_get_monitor(display, 0);
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  gtk_window_move(window, area.x + area.width - 366, area.y + 6);
  gtk_widget_show(GTK_WIDGET(window));
  g_timeout_add(500, report, new Report{FL_METHOD_CALL(g_object_ref(call)), window});
}

}  // namespace

void register_probe_spellcheck(FlView* view) {
  g_main_view = GTK_WIDGET(view);
  add_channel(view, "probe/spellcheck", spellcheck_call, nullptr);
}

void register_probe_window(FlView* view) {
  add_channel(view, "probe/window", window_call, view);
}
