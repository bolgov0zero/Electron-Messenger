#include "shell.h"
#include "resource.h"
#include "video.h"

#include <windows.h>
#include <objidl.h>
#include <algorithm>
// GDI+ без NOMINMAX требует свои min и max
namespace Gdiplus {
using std::max;
using std::min;
}
#include <gdiplus.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <spellcheck.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <map>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayId = 1;
// Из потока перекодирования: проценты и конец
constexpr UINT kVideoProgress = WM_APP + 2;
constexpr UINT kVideoDone = WM_APP + 3;
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunValue[] = L"Electron Messenger Flutter";

std::unique_ptr<Channel> g_channel;
HWND g_view = nullptr;
HICON g_icon = nullptr;
ITaskbarList3* g_taskbar = nullptr;
std::wstring g_label = L"Electron";
bool g_added = false;
bool g_quitting = false;
int g_min_width = 1000, g_min_height = 700;
int g_last_notification = 0;
const UINT g_taskbar_created = ::RegisterWindowMessageW(L"TaskbarCreated");

HWND MainWindow() { return g_view ? ::GetAncestor(g_view, GA_ROOT) : nullptr; }

std::wstring Utf16(const std::string& s) {
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  if (n > 0) ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &out[0], n);
  return out;
}

const EncodableValue* Find(const EncodableMap* map, const char* key) {
  if (!map) return nullptr;
  const auto it = map->find(EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

std::string Text(const EncodableMap* map, const char* key) {
  const auto* v = Find(map, key);
  const auto* s = v ? std::get_if<std::string>(v) : nullptr;
  return s ? *s : "";
}

double Number(const EncodableMap* map, const char* key, double fallback) {
  const auto* v = Find(map, key);
  if (!v) return fallback;
  if (const auto* d = std::get_if<double>(v)) return *d;
  if (const auto* i = std::get_if<int32_t>(v)) return *i;
  if (const auto* l = std::get_if<int64_t>(v)) return static_cast<double>(*l);
  return fallback;
}

HICON IconFrom(const EncodableMap* map, const char* key) {
  const auto* v = Find(map, key);
  const auto* bytes = v ? std::get_if<std::vector<uint8_t>>(v) : nullptr;
  if (!bytes || bytes->empty()) return nullptr;
  IStream* stream = ::SHCreateMemStream(bytes->data(), static_cast<UINT>(bytes->size()));
  if (!stream) return nullptr;
  HICON icon = nullptr;
  {
    Gdiplus::Bitmap bitmap(stream);
    bitmap.GetHICON(&icon);
  }
  stream->Release();
  return icon;
}

bool TaskbarDark() {
  DWORD light = 0, size = sizeof(light);
  const LSTATUS status = ::RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                                        L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return status != ERROR_SUCCESS || light == 0;
}

NOTIFYICONDATAW IconData() {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = MainWindow();
  data.uID = kTrayId;
  return data;
}

void PutIcon() {
  if (!g_icon) return;
  NOTIFYICONDATAW data = IconData();
  data.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = g_icon;
  ::wcsncpy_s(data.szTip, g_label.c_str(), _TRUNCATE);
  if (g_added) {
    g_added = ::Shell_NotifyIconW(NIM_MODIFY, &data);
  } else {
    g_added = ::Shell_NotifyIconW(NIM_ADD, &data);
  }
}

void RemoveIcon() {
  if (!g_added) return;
  NOTIFYICONDATAW data = IconData();
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  g_added = false;
}

void SetIcon(const EncodableMap* map) {
  if (HICON icon = IconFrom(map, "icon")) {
    HICON old = g_icon;
    g_icon = icon;
    PutIcon();
    if (old) ::DestroyIcon(old);
  }
}

void ShowMain() {
  const HWND window = MainWindow();
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

void TrayMenu() {
  const HWND window = MainWindow();
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, g_label.c_str());
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, 1, L"Открыть");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, 2, L"Выйти");
  POINT point = {};
  ::GetCursorPos(&point);
  // Без этого меню не закрывается щелчком мимо
  ::SetForegroundWindow(window);
  const int chosen = ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y, 0, window, nullptr);
  ::DestroyMenu(menu);
  ::PostMessageW(window, WM_NULL, 0, 0);
  if (chosen == 1) g_channel->InvokeMethod("activate", nullptr);
  if (chosen == 2) g_channel->InvokeMethod("quit", nullptr);
}

void SendBounds() {
  const HWND window = MainWindow();
  if (!g_channel || !window || !::IsWindowVisible(window) || ::IsIconic(window) || ::IsZoomed(window)) return;
  RECT r = {};
  ::GetWindowRect(window, &r);
  g_channel->InvokeMethod("bounds", std::make_unique<EncodableValue>(EncodableMap{
                                        {EncodableValue("x"), EncodableValue(static_cast<int32_t>(r.left))},
                                        {EncodableValue("y"), EncodableValue(static_cast<int32_t>(r.top))},
                                        {EncodableValue("width"), EncodableValue(static_cast<int32_t>(r.right - r.left))},
                                        {EncodableValue("height"), EncodableValue(static_cast<int32_t>(r.bottom - r.top))}}));
}

double Scale() { return ::GetDpiForWindow(MainWindow()) / 96.0; }

void Limits(const EncodableMap* map) {
  g_min_width = static_cast<int>(Number(map, "minWidth", 1000));
  g_min_height = static_cast<int>(Number(map, "minHeight", 700));
}

bool Autostart() {
  return ::RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunValue, RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

bool SetAutostart(bool on) {
  if (!on) {
    const LSTATUS status = ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunValue);
    return status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
  }
  wchar_t exe[MAX_PATH] = {};
  ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  const std::wstring command = L"\"" + std::wstring(exe) + L"\" --hidden";
  return ::RegSetKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunValue, REG_SZ, command.c_str(),
                           static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
}

// ── Перекодирование видео (video_prep.dart) ──

struct VideoJob {
  std::atomic<bool> cancel{false};
  std::unique_ptr<flutter::MethodResult<EncodableValue>> result;
};
// Заполняется и читается только в потоке окна
std::map<int, std::shared_ptr<VideoJob>> g_videos;

struct VideoReport {
  HWND window;
  int id;
};

void StartVideo(int id, std::wstring input, std::wstring output, bool any, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  auto job = std::make_shared<VideoJob>();
  job->result = std::move(result);
  g_videos[id] = job;
  const HWND window = MainWindow();
  std::thread([job, window, id, any, input = std::move(input), output = std::move(output)]() {
    VideoReport report{window, id};
    const bool done = TranscodeVideo(
        input.c_str(), output.c_str(), any,
        [](void* context, int percent) {
          const auto* to = static_cast<VideoReport*>(context);
          ::PostMessageW(to->window, kVideoProgress, to->id, percent);
        },
        &report, &job->cancel);
    ::PostMessageW(window, kVideoDone, id, done ? 1 : 0);
  }).detach();
}

// Словарь системы; nullptr — для языка проверка не установлена
ISpellChecker* Dictionary(const wchar_t* language) {
  ISpellCheckerFactory* factory = nullptr;
  if (FAILED(::CoCreateInstance(__uuidof(SpellCheckerFactory), nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) return nullptr;
  ISpellChecker* checker = nullptr;
  BOOL supported = FALSE;
  if (SUCCEEDED(factory->IsSupported(language, &supported)) && supported) factory->CreateSpellChecker(language, &checker);
  factory->Release();
  return checker;
}

// Слова с ошибками из списка; без словаря ошибок нет
void Spell(ISpellChecker* checker, const EncodableValue* words, flutter::EncodableList& wrong) {
  const auto* list = words ? std::get_if<flutter::EncodableList>(words) : nullptr;
  if (!checker || !list) return;
  for (const auto& item : *list) {
    const auto* word = std::get_if<std::string>(&item);
    IEnumSpellingError* errors = nullptr;
    if (!word || FAILED(checker->Check(Utf16(*word).c_str(), &errors))) continue;
    ISpellingError* error = nullptr;
    if (errors->Next(&error) == S_OK) {
      wrong.push_back(item);
      error->Release();
    }
    errors->Release();
  }
}

// electron-messenger://call?u=… открывает это приложение (как setAsDefaultProtocolClient у Electron)
bool RegisterLinks() {
  wchar_t exe[MAX_PATH] = {};
  ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  const std::wstring root = L"Software\\Classes\\electron-messenger";
  const std::wstring command = L"\"" + std::wstring(exe) + L"\" \"%1\"";
  const auto set = [](const std::wstring& key, const wchar_t* name, const std::wstring& value) {
    return ::RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ, value.c_str(),
                             static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
  };
  return set(root, nullptr, L"URL:Electron Messenger") && set(root, L"URL Protocol", L"") && set(root + L"\\shell\\open\\command", nullptr, command);
}

void Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto* args = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const std::string& method = call.method_name();
  const HWND window = MainWindow();
  if (method == "videoPrep") {
    const auto* v = Find(args, "id");
    const auto* id = v ? std::get_if<int32_t>(v) : nullptr;
    const auto* a = Find(args, "any");
    const auto* any = a ? std::get_if<bool>(a) : nullptr;
    if (!id) return result->Success(EncodableValue(false));
    StartVideo(*id, Utf16(Text(args, "input")), Utf16(Text(args, "output")), any && *any, std::move(result));
  } else if (method == "videoCancel") {
    const auto* v = Find(args, "id");
    const auto* id = v ? std::get_if<int32_t>(v) : nullptr;
    const auto job = id ? g_videos.find(*id) : g_videos.end();
    if (job != g_videos.end()) job->second->cancel = true;
    result->Success();
  } else if (method == "spell") {
    static ISpellChecker* russian = Dictionary(L"ru-RU");
    static ISpellChecker* english = Dictionary(L"en-US");
    flutter::EncodableList wrong;
    Spell(russian, Find(args, "ru"), wrong);
    Spell(english, Find(args, "en"), wrong);
    result->Success(EncodableValue(wrong));
  } else if (method == "start") {
    Limits(args);
    const auto* v = Find(args, "bounds");
    if (const auto* b = v ? std::get_if<EncodableMap>(v) : nullptr) {
      const int x = static_cast<int>(Number(b, "x", 0)), y = static_cast<int>(Number(b, "y", 0));
      const int w = static_cast<int>(Number(b, "width", 0)), h = static_cast<int>(Number(b, "height", 0));
      const RECT rect = {x, y, x + w, y + h};
      // Монитор могли отключить: вне экранов окно не ставим
      if (w > 0 && h > 0 && ::MonitorFromRect(&rect, MONITOR_DEFAULTTONULL)) {
        ::SetWindowPos(window, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
      }
    }
    result->Success(EncodableValue(EncodableMap{{EncodableValue("taskbarDark"), EncodableValue(TaskbarDark())}}));
  } else if (method == "tray") {
    g_label = Utf16(Text(args, "label"));
    SetIcon(args);
    result->Success();
  } else if (method == "trayIcon") {
    SetIcon(args);
    result->Success();
  } else if (method == "badge") {
    if (!g_taskbar && SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&g_taskbar)))) {
      g_taskbar->HrInit();
    }
    if (g_taskbar) {
      const int count = static_cast<int>(Number(args, "count", 0));
      HICON icon = IconFrom(args, "overlay");
      const std::wstring about = count > 0 ? L"Непрочитанных: " + std::to_wstring(count) : L"";
      g_taskbar->SetOverlayIcon(window, icon, about.c_str());
      if (icon) ::DestroyIcon(icon);
    }
    result->Success();
  } else if (method == "flash") {
    const auto* v = Find(args, "on");
    const auto* on = v ? std::get_if<bool>(v) : nullptr;
    FLASHWINFO info = {sizeof(info), window, static_cast<DWORD>(on && *on ? FLASHW_TRAY | FLASHW_TIMERNOFG : FLASHW_STOP), 0, 0};
    ::FlashWindowEx(&info);
    result->Success();
  } else if (method == "notify") {
    g_last_notification = static_cast<int>(Number(args, "id", 0));
    NOTIFYICONDATAW data = IconData();
    data.uFlags = NIF_INFO;
    // Значок приложения, а не тот, что стоит в трее: там одноцветная стрелка под цвет панели задач
    data.hBalloonIcon = static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                                        ::GetSystemMetrics(SM_CXICON), ::GetSystemMetrics(SM_CYICON), LR_SHARED));
    data.dwInfoFlags = data.hBalloonIcon ? NIIF_USER | NIIF_LARGE_ICON : NIIF_NONE;
    ::wcsncpy_s(data.szInfoTitle, Utf16(Text(args, "title")).c_str(), _TRUNCATE);
    const std::wstring body = Utf16(Text(args, "body"));
    ::wcsncpy_s(data.szInfo, body.empty() ? L" " : body.c_str(), _TRUNCATE);
    if (g_added && ::Shell_NotifyIconW(NIM_MODIFY, &data)) {
      result->Success();
    } else {
      result->Success(EncodableValue("нет значка в области уведомлений"));
    }
  } else if (method == "show") {
    ShowMain();
    result->Success();
  } else if (method == "allowForeground") {
    ::AllowSetForegroundWindow(static_cast<DWORD>(Number(args, "pid", 0)));
    result->Success();
  } else if (method == "quit") {
    g_quitting = true;
    RemoveIcon();
    result->Success();
    ::PostMessageW(window, WM_CLOSE, 0, 0);
  } else if (method == "resize") {
    Limits(args);
    if (!::IsZoomed(window) && !::IsIconic(window)) {
      RECT r = {};
      ::GetWindowRect(window, &r);
      const double scale = Scale();
      const int width = std::max(static_cast<int>(r.right - r.left + Number(args, "delta", 0) * scale), static_cast<int>(400 * scale));
      ::SetWindowPos(window, nullptr, 0, 0, width, r.bottom - r.top, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
    result->Success();
  } else if (method == "takeAutostart") {
    // Автозапуск клиента на Electron (имя записи — его AppUserModelId) переходит к этому приложению
    if (::RegGetValueW(HKEY_CURRENT_USER, kRunKey, L"Electron", RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS &&
        SetAutostart(true)) {
      ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, L"Electron");
    }
    result->Success();
  } else if (method == "registerLinks") {
    RegisterLinks();
    result->Success();
  } else if (method == "autostart") {
    result->Success(EncodableValue(Autostart()));
  } else if (method == "setAutostart") {
    const auto* v = Find(args, "on");
    const auto* on = v ? std::get_if<bool>(v) : nullptr;
    if (SetAutostart(on && *on)) {
      result->Success();
    } else {
      result->Success(EncodableValue("реестр не принял значение"));
    }
  } else {
    result->NotImplemented();
  }
}

}  // namespace

bool StartHidden() {
  return std::wstring(::GetCommandLineW()).find(L"--hidden") != std::wstring::npos;
}

void RegisterShell(flutter::FlutterViewController* controller) {
  static ULONG_PTR gdiplus = 0;
  if (!gdiplus) {
    Gdiplus::GdiplusStartupInput input;
    Gdiplus::GdiplusStartup(&gdiplus, &input, nullptr);
  }
  g_view = controller->view()->GetNativeWindow();
  g_channel = std::make_unique<Channel>(controller->engine()->messenger(), "app/shell", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(Handle);
}

std::optional<LRESULT> HandleShellMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (!g_channel || window != MainWindow()) return std::nullopt;
  if (message == g_taskbar_created) {
    // Проводник перезапустился: значок надо вернуть
    g_added = false;
    PutIcon();
    return std::nullopt;
  }
  switch (message) {
    case kVideoProgress:
      g_channel->InvokeMethod("videoProgress", std::make_unique<EncodableValue>(EncodableMap{
                                                   {EncodableValue("id"), EncodableValue(static_cast<int>(wparam))},
                                                   {EncodableValue("percent"), EncodableValue(static_cast<int>(lparam))}}));
      return 0;
    case kVideoDone: {
      const auto job = g_videos.find(static_cast<int>(wparam));
      if (job != g_videos.end()) {
        job->second->result->Success(EncodableValue(lparam == 1));
        g_videos.erase(job);
      }
      return 0;
    }
    case WM_CLOSE:
      if (g_quitting) return std::nullopt;
      // Крестик сворачивает: выйти — через меню значка
      ::ShowWindow(window, SW_MINIMIZE);
      return 0;
    case WM_DESTROY:
      RemoveIcon();
      return std::nullopt;
    case kTrayMessage:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        g_channel->InvokeMethod("activate", nullptr);
      } else if (lparam == WM_RBUTTONUP) {
        TrayMenu();
      } else if (lparam == NIN_BALLOONUSERCLICK) {
        g_channel->InvokeMethod("notification", std::make_unique<EncodableValue>(EncodableMap{
                                                    {EncodableValue("id"), EncodableValue(g_last_notification)}}));
      }
      return 0;
    case WM_MOVE:
    case WM_SIZE:
      SendBounds();
      return std::nullopt;
    case WM_GETMINMAXINFO: {
      // Окно обязано помещаться в рабочую область экрана, даже если та меньше 1000×700
      MONITORINFO monitor = {sizeof(monitor)};
      ::GetMonitorInfoW(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
      const double scale = Scale();
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = std::min<LONG>(static_cast<LONG>(g_min_width * scale), monitor.rcWork.right - monitor.rcWork.left);
      info->ptMinTrackSize.y = std::min<LONG>(static_cast<LONG>(g_min_height * scale), monitor.rcWork.bottom - monitor.rcWork.top);
      return 0;
    }
    case WM_SETTINGCHANGE:
      if (lparam && std::wstring(reinterpret_cast<const wchar_t*>(lparam)) == L"ImmersiveColorSet") {
        g_channel->InvokeMethod("theme", std::make_unique<EncodableValue>(EncodableMap{
                                             {EncodableValue("taskbarDark"), EncodableValue(TaskbarDark())}}));
      }
      return std::nullopt;
  }
  return std::nullopt;
}
