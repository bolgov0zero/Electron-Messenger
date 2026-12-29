#include "call_window.h"

#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <mmdeviceapi.h>
#include <initguid.h>
#include <functiondiscoverykeys_devpkey.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;

struct Window {
  std::unique_ptr<Channel> channel;
  HWND view = nullptr;
  int min_width = 0, min_height = 0;
  bool placed = false;
};

// Окна звонка создаются один раз и живут, пока живёт приложение
std::vector<std::unique_ptr<Window>> g_windows;
HWND g_main_view = nullptr;

HWND MainWindow() { return g_main_view ? ::GetAncestor(g_main_view, GA_ROOT) : nullptr; }

std::wstring Utf16(const std::string& s) {
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  if (n > 0) ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &out[0], n);
  return out;
}

std::string Text(const EncodableMap* map, const char* key, const char* fallback = "") {
  if (!map) return fallback;
  const auto it = map->find(EncodableValue(key));
  if (it == map->end()) return fallback;
  const auto* value = std::get_if<std::string>(&it->second);
  return value ? *value : fallback;
}

double Number(const EncodableMap* map, const char* key, double fallback) {
  if (!map) return fallback;
  const auto it = map->find(EncodableValue(key));
  if (it == map->end()) return fallback;
  if (const auto* d = std::get_if<double>(&it->second)) return *d;
  if (const auto* i = std::get_if<int32_t>(&it->second)) return *i;
  return fallback;
}

bool Flag(const EncodableMap* map, const char* key, bool fallback) {
  if (!map) return fallback;
  const auto it = map->find(EncodableValue(key));
  if (it == map->end()) return fallback;
  const auto* value = std::get_if<bool>(&it->second);
  return value ? *value : fallback;
}

// «Отклонено» в настройках конфиденциальности Windows; остальное — доступ есть
bool Denied(const std::string& kind) {
  const std::wstring path = std::wstring(L"Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\") +
                            (kind == "camera" ? L"webcam" : L"microphone");
  for (const std::wstring& key : {path, path + L"\\NonPackaged"}) {
    wchar_t value[16] = {};
    DWORD size = sizeof(value);
    if (::RegGetValueW(HKEY_CURRENT_USER, key.c_str(), L"Value", RRF_RT_REG_SZ, nullptr, value, &size) == ERROR_SUCCESS &&
        std::wstring(value) == L"Deny") {
      return true;
    }
  }
  return false;
}

std::string State(const std::string& kind) { return kind == "screen" || !Denied(kind) ? "granted" : "denied"; }

LRESULT CALLBACK Proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR data) {
  Window* window = reinterpret_cast<Window*>(data);
  switch (message) {
    case WM_CLOSE:
      // Крестик не разрушает окно: что делать, решает Dart
      window->channel->InvokeMethod("closeRequested", nullptr);
      return 0;
    case WM_GETMINMAXINFO:
      if (window->min_width > 0) {
        const double scale = ::GetDpiForWindow(hwnd) / 96.0;
        auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
        info->ptMinTrackSize.x = static_cast<LONG>(window->min_width * scale);
        info->ptMinTrackSize.y = static_cast<LONG>(window->min_height * scale);
        return 0;
      }
      break;
    case WM_NCDESTROY:
      ::RemoveWindowSubclass(hwnd, Proc, id);
      break;
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

RECT WorkArea(HWND near_window) {
  MONITORINFO info{sizeof(MONITORINFO)};
  ::GetMonitorInfo(::MonitorFromWindow(near_window, MONITOR_DEFAULTTOPRIMARY), &info);
  return info.rcWork;
}

void Setup(Window* window, HWND hwnd, const EncodableMap* args) {
  ::SetWindowSubclass(hwnd, Proc, 1, reinterpret_cast<DWORD_PTR>(window));
  const double scale = ::GetDpiForWindow(hwnd) / 96.0;
  if (Text(args, "kind") == "incoming") {
    ::SetWindowLongPtr(hwnd, GWL_STYLE, static_cast<LONG_PTR>(WS_POPUP | WS_CLIPCHILDREN));
    ::SetWindowLongPtr(hwnd, GWL_EXSTYLE, static_cast<LONG_PTR>(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE));
    const int width = static_cast<int>(Number(args, "width", 348) * scale), height = static_cast<int>(Number(args, "height", 160) * scale);
    const RECT work = WorkArea(MainWindow() ? MainWindow() : hwnd);
    const bool stolen = ::GetForegroundWindow() == hwnd;
    ::SetWindowPos(hwnd, HWND_TOPMOST, work.right - width - static_cast<int>(12 * scale), work.top + static_cast<int>(12 * scale), width, height,
                   SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    const int radius = static_cast<int>(44 * scale);
    ::SetWindowRgn(hwnd, ::CreateRoundRectRgn(0, 0, width + 1, height + 1, radius, radius), TRUE);
    // Плагин при создании окна отдаёт ему фокус — возвращаем главному
    if (stolen && MainWindow()) ::SetForegroundWindow(MainWindow());
    return;
  }
  window->min_width = 560;
  window->min_height = 420;
  ::SetWindowTextW(hwnd, Utf16(Text(args, "title", "Call")).c_str());
  const BOOL dark = Flag(args, "dark", false);
  ::DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark, sizeof(dark));
  if (!window->placed) {
    window->placed = true;
    const RECT work = WorkArea(MainWindow() ? MainWindow() : hwnd);
    const int width = static_cast<int>(1040 * scale), height = static_cast<int>(700 * scale);
    ::SetWindowPos(hwnd, nullptr, work.left + (work.right - work.left - width) / 2, work.top + (work.bottom - work.top - height) / 2, width, height,
                   SWP_NOZORDER | SWP_NOACTIVATE);
  }
}

// ---- Показ экрана: рамка вокруг экрана или окна и плашка «Остановить» (shareframe.js) ----
// Оба окна поверх всех, с прозрачностью по точкам и исключены из захвата: собеседники их не видят.

struct Share {
  HWND frame = nullptr, pill = nullptr, target = nullptr;
  Channel* channel = nullptr;
  std::vector<uint8_t> image;  // картинка плашки, уже в порядке BGRA
  int width = 0, height = 0;
  RECT button{}, last{};
  double scale = 1;
};
Share g_share;

void Present(HWND hwnd, int x, int y, int width, int height, const void* bgra) {
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  const HDC screen = ::GetDC(nullptr);
  const HDC memory = ::CreateCompatibleDC(screen);
  const HBITMAP bitmap = ::CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (bitmap && bits) {
    std::memcpy(bits, bgra, static_cast<size_t>(width) * height * 4);
    const HGDIOBJ old = ::SelectObject(memory, bitmap);
    POINT to{x, y}, from{0, 0};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    ::UpdateLayeredWindow(hwnd, screen, &to, &size, memory, &from, 0, &blend, ULW_ALPHA);
    ::SelectObject(memory, old);
  }
  if (bitmap) ::DeleteObject(bitmap);
  ::DeleteDC(memory);
  ::ReleaseDC(nullptr, screen);
}

// Зелёная скруглённая линия 4 точки; сглаживание по расстоянию до края
void DrawFrame(const RECT& r, int radius) {
  const int width = r.right - r.left, height = r.bottom - r.top;
  std::vector<uint32_t> pixels(static_cast<size_t>(width) * height, 0);
  const double line = 4 * g_share.scale, corner = radius * g_share.scale;
  const int band = static_cast<int>(corner + line) + 2;
  const auto paint = [&](int x, int y) {
    const double qx = std::fabs(x + .5 - width / 2.0) - (width / 2.0 - corner), qy = std::fabs(y + .5 - height / 2.0) - (height / 2.0 - corner);
    const double outer = std::hypot((std::max)(qx, 0.0), (std::max)(qy, 0.0)) + (std::min)((std::max)(qx, qy), 0.0) - corner;
    const double alpha = (std::min)((std::max)(.5 - outer, 0.0), 1.0) * (std::min)((std::max)(outer + line + .5, 0.0), 1.0);
    if (alpha <= 0) return;
    const uint32_t a = static_cast<uint32_t>(alpha * 255 + .5);
    pixels[static_cast<size_t>(y) * width + x] = (a << 24) | ((0x1F * a / 255) << 16) | ((0xA8 * a / 255) << 8) | (0x4C * a / 255);
  };
  for (int y = 0; y < height; y++) {
    if (y < band || y >= height - band) {
      for (int x = 0; x < width; x++) paint(x, y);
    } else {
      for (int x = 0; x < (std::min)(band, width); x++) paint(x, y);
      for (int x = (std::max)(band, width - band); x < width; x++) paint(x, y);
    }
  }
  Present(g_share.frame, r.left, r.top, width, height, pixels.data());
}

void PlacePill(HMONITOR monitor) {
  MONITORINFO info{sizeof(MONITORINFO)};
  ::GetMonitorInfo(monitor, &info);
  const int x = info.rcWork.left + (info.rcWork.right - info.rcWork.left - g_share.width) / 2;
  Present(g_share.pill, x, info.rcWork.top + static_cast<int>(12 * g_share.scale), g_share.width, g_share.height, g_share.image.data());
}

// Окно переехало, изменило размер, свернулось или закрылось
void Track() {
  RECT r{};
  const HWND target = g_share.target;
  bool visible = ::IsWindow(target) && !::IsIconic(target) && ::IsWindowVisible(target);
  if (visible && ::DwmGetWindowAttribute(target, 9 /* DWMWA_EXTENDED_FRAME_BOUNDS */, &r, sizeof(r)) != S_OK) visible = ::GetWindowRect(target, &r) != 0;
  if (!visible) {
    ::ShowWindow(g_share.frame, SW_HIDE);
    return;
  }
  const int gap = static_cast<int>(3 * g_share.scale);
  ::InflateRect(&r, gap, gap);
  if (!::EqualRect(&r, &g_share.last)) {
    g_share.last = r;
    DrawFrame(r, 10);
    PlacePill(::MonitorFromRect(&r, MONITOR_DEFAULTTOPRIMARY));
  }
  if (!::IsWindowVisible(g_share.frame)) ::ShowWindow(g_share.frame, SW_SHOWNOACTIVATE);
}

LRESULT CALLBACK ShareProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_TIMER:
      Track();
      return 0;
    case WM_SETCURSOR:
      if (hwnd == g_share.pill) {
        POINT p{};
        ::GetCursorPos(&p);
        ::ScreenToClient(hwnd, &p);
        ::SetCursor(::LoadCursor(nullptr, ::PtInRect(&g_share.button, p) ? IDC_HAND : IDC_ARROW));
        return TRUE;
      }
      break;
    case WM_LBUTTONUP: {
      const POINT p{static_cast<short>(LOWORD(lparam)), static_cast<short>(HIWORD(lparam))};
      if (hwnd == g_share.pill && ::PtInRect(&g_share.button, p) && g_share.channel) g_share.channel->InvokeMethod("shareStop", nullptr);
      return 0;
    }
  }
  return ::DefWindowProc(hwnd, message, wparam, lparam);
}

HWND Overlay(bool click_through) {
  static bool registered = false;
  if (!registered) {
    WNDCLASSW cls{};
    cls.lpfnWndProc = ShareProc;
    cls.hInstance = ::GetModuleHandle(nullptr);
    cls.lpszClassName = L"MessengerShareOverlay";
    ::RegisterClassW(&cls);
    registered = true;
  }
  const DWORD style = WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | (click_through ? WS_EX_TRANSPARENT : 0);
  const HWND hwnd = ::CreateWindowExW(style, L"MessengerShareOverlay", L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, ::GetModuleHandle(nullptr), nullptr);
  ::SetWindowDisplayAffinity(hwnd, 0x11 /* WDA_EXCLUDEFROMCAPTURE */);
  return hwnd;
}

void StopShare() {
  if (g_share.frame) ::DestroyWindow(g_share.frame);
  if (g_share.pill) ::DestroyWindow(g_share.pill);
  g_share = Share{};
}

// Источник «экран» у WebRTC — номер устройства отображения
bool ScreenRect(int index, RECT* out) {
  DISPLAY_DEVICEW device{sizeof(DISPLAY_DEVICEW)};
  if (!::EnumDisplayDevicesW(nullptr, index, &device, 0) || !(device.StateFlags & DISPLAY_DEVICE_ACTIVE)) {
    bool found = false;
    for (DWORD i = 0, active = 0; ::EnumDisplayDevicesW(nullptr, i, &device, 0); i++) {
      if ((device.StateFlags & DISPLAY_DEVICE_ACTIVE) && active++ == static_cast<DWORD>(index)) {
        found = true;
        break;
      }
    }
    if (!found) return false;
  }
  DEVMODEW mode{};
  mode.dmSize = sizeof(mode);
  if (!::EnumDisplaySettingsW(device.DeviceName, ENUM_CURRENT_SETTINGS, &mode)) return false;
  *out = RECT{mode.dmPosition.x, mode.dmPosition.y, mode.dmPosition.x + static_cast<LONG>(mode.dmPelsWidth),
              mode.dmPosition.y + static_cast<LONG>(mode.dmPelsHeight)};
  return true;
}

EncodableValue Bounds(HWND hwnd) {
  RECT r{};
  ::GetWindowRect(hwnd, &r);
  return EncodableValue(flutter::EncodableList{EncodableValue(static_cast<int>(r.left)), EncodableValue(static_cast<int>(r.top)),
                                               EncodableValue(static_cast<int>(r.right - r.left)), EncodableValue(static_cast<int>(r.bottom - r.top))});
}

EncodableValue StartShare(const EncodableMap* args, Channel* channel) {
  StopShare();
  if (!args) return EncodableValue();
  const auto it = args->find(EncodableValue("pill"));
  const auto* rgba = it == args->end() ? nullptr : std::get_if<std::vector<uint8_t>>(&it->second);
  const int width = static_cast<int>(Number(args, "width", 0)), height = static_cast<int>(Number(args, "height", 0));
  if (!rgba || width <= 0 || height <= 0 || rgba->size() < static_cast<size_t>(width) * height * 4) return EncodableValue();
  g_share.channel = channel;
  g_share.scale = Number(args, "scale", 1);
  g_share.width = width;
  g_share.height = height;
  g_share.image = *rgba;
  for (size_t i = 0; i + 3 < g_share.image.size(); i += 4) std::swap(g_share.image[i], g_share.image[i + 2]);
  const double s = g_share.scale;
  g_share.button = RECT{static_cast<LONG>(Number(args, "bx", 0) * s), static_cast<LONG>(Number(args, "by", 0) * s),
                        static_cast<LONG>((Number(args, "bx", 0) + Number(args, "bw", 0)) * s),
                        static_cast<LONG>((Number(args, "by", 0) + Number(args, "bh", 0)) * s)};
  const long long id = std::atoll(Text(args, "id", "0").c_str());
  g_share.frame = Overlay(true);
  g_share.pill = Overlay(false);
  if (Flag(args, "window", false)) {
    g_share.target = reinterpret_cast<HWND>(static_cast<intptr_t>(id));
    PlacePill(::MonitorFromWindow(g_share.target, MONITOR_DEFAULTTOPRIMARY));
    Track();
    ::SetTimer(g_share.frame, 1, 100, nullptr);
  } else {
    RECT r{};
    if (!ScreenRect(static_cast<int>(id), &r)) r = RECT{0, 0, ::GetSystemMetrics(SM_CXSCREEN), ::GetSystemMetrics(SM_CYSCREEN)};
    DrawFrame(r, 6);
    ::ShowWindow(g_share.frame, SW_SHOWNOACTIVATE);
    PlacePill(::MonitorFromRect(&r, MONITOR_DEFAULTTOPRIMARY));
  }
  ::ShowWindow(g_share.pill, SW_SHOWNOACTIVATE);
  return EncodableValue(EncodableMap{{EncodableValue("pill"), Bounds(g_share.pill)}, {EncodableValue("frame"), Bounds(g_share.frame)}});
}

std::string Utf8(const wchar_t* s) {
  if (!s) return std::string();
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, s, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string out(n - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, s, -1, out.data(), n, nullptr, nullptr);
  return out;
}

// Микрофон или динамик, назначенный в Windows основным (для связи, иначе общий): {id, label}. Нужен звонкам:
// без явного выбора библиотека пишет с первого микрофона в списке, а это часто пустой вход
EncodableValue DefaultDevice(EDataFlow flow) {
  EncodableValue out;
  IMMDeviceEnumerator* devices = nullptr;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) return out;
  IMMDevice* device = nullptr;
  if (FAILED(devices->GetDefaultAudioEndpoint(flow, eCommunications, &device))) devices->GetDefaultAudioEndpoint(flow, eConsole, &device);
  if (device) {
    LPWSTR id = nullptr;
    std::string label;
    IPropertyStore* store = nullptr;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store))) {
      PROPVARIANT name;
      ::PropVariantInit(&name);
      if (SUCCEEDED(store->GetValue(PKEY_Device_FriendlyName, &name)) && name.vt == VT_LPWSTR) label = Utf8(name.pwszVal);
      ::PropVariantClear(&name);
      store->Release();
    }
    if (SUCCEEDED(device->GetId(&id))) {
      out = EncodableValue(EncodableMap{{EncodableValue("id"), EncodableValue(Utf8(id))}, {EncodableValue("label"), EncodableValue(label)}});
      ::CoTaskMemFree(id);
    }
    device->Release();
  }
  devices->Release();
  return out;
}

// Вылет: дописываем, где упали, в файл рядом с журналом; приложение перенесёт это в журнал при следующем запуске.
// Обработчик только пишет и отдаёт исключение дальше — системе
wchar_t g_crash_file[MAX_PATH] = L"";

LONG WINAPI OnCrash(EXCEPTION_POINTERS* info) {
  if (!g_crash_file[0] || !info || !info->ExceptionRecord) return EXCEPTION_CONTINUE_SEARCH;
  void* at = info->ExceptionRecord->ExceptionAddress;
  HMODULE module = nullptr;
  wchar_t name[MAX_PATH] = L"?";
  if (::GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           static_cast<LPCWSTR>(at), &module)) {
    ::GetModuleFileNameW(module, name, MAX_PATH);
  }
  const wchar_t* base = ::wcsrchr(name, L'\\');
  base = base ? base + 1 : name;
  SYSTEMTIME t;
  ::GetLocalTime(&t);
  char line[400];
  const int n = std::snprintf(line, sizeof(line), "%02d.%02d %02d:%02d:%02d, код 0x%08lX, %ls+0x%llX\r\n", t.wDay, t.wMonth, t.wHour,
                              t.wMinute, t.wSecond, info->ExceptionRecord->ExceptionCode, base,
                              static_cast<unsigned long long>(static_cast<char*>(at) - reinterpret_cast<char*>(module)));
  const HANDLE file = ::CreateFileW(g_crash_file, FILE_APPEND_DATA, FILE_SHARE_READ, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file != INVALID_HANDLE_VALUE) {
    DWORD written = 0;
    if (n > 0) ::WriteFile(file, line, static_cast<DWORD>((std::min)(n, static_cast<int>(sizeof(line)) - 1)), &written, nullptr);
    ::CloseHandle(file);
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

void RegisterCallWindow(flutter::FlutterViewController* controller, bool sub) {
  g_windows.push_back(std::make_unique<Window>());
  Window* window = g_windows.back().get();
  window->view = controller->view()->GetNativeWindow();
  if (!sub) g_main_view = window->view;
  window->channel = std::make_unique<Channel>(controller->engine()->messenger(), "app/callwin", &flutter::StandardMethodCodec::GetInstance());
  window->channel->SetMethodCallHandler([window, sub](const auto& call, auto result) {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const std::string method = call.method_name();
    const std::string kind = Text(args, "kind", "microphone");
    if (method == "mediaStatus") {
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("microphone"), EncodableValue(State("microphone"))},
          {EncodableValue("camera"), EncodableValue(State("camera"))},
          {EncodableValue("screen"), EncodableValue("granted")},
      }));
      return;
    }
    if (method == "mediaGranted" || method == "mediaAccess") {
      result->Success(EncodableValue(State(kind) == "granted"));
      return;
    }
    if (method == "mediaAsk") {
      bool opened = false;
      if (State(kind) != "granted") {
        ::ShellExecuteW(nullptr, L"open", kind == "camera" ? L"ms-settings:privacy-webcam" : L"ms-settings:privacy-microphone", nullptr, nullptr, SW_SHOWNORMAL);
        opened = true;
      }
      result->Success(EncodableValue(EncodableMap{{EncodableValue("status"), EncodableValue(State(kind))}, {EncodableValue("opened"), EncodableValue(opened)}}));
      return;
    }
    if (method == "crashFile") {
      const std::wstring path = Utf16(Text(args, "path"));
      ::wcsncpy_s(g_crash_file, path.c_str(), _TRUNCATE);
      ::SetUnhandledExceptionFilter(OnCrash);
      result->Success();
      return;
    }
    if (method == "defaultDevice") {
      result->Success(DefaultDevice(Text(args, "kind") == "audiooutput" ? eRender : eCapture));
      return;
    }
    if (method == "allowForeground") {
      ::AllowSetForegroundWindow(static_cast<DWORD>(Number(args, "pid", 0)));
      result->Success();
      return;
    }
    if (!sub) {
      result->NotImplemented();
      return;
    }
    const HWND hwnd = ::GetAncestor(window->view, GA_ROOT);
    if (method == "shareStart") {
      result->Success(StartShare(args, window->channel.get()));
      return;
    }
    if (method == "shareStop") {
      StopShare();
    } else if (method == "setup") {
      Setup(window, hwnd, args);
    } else if (method == "show") {
      if (Flag(args, "activate", true)) {
        ::ShowWindow(hwnd, ::IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
        ::SetForegroundWindow(hwnd);
      } else if (!::IsWindowVisible(hwnd)) {
        ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
      }
    } else if (method == "hide") {
      ::ShowWindow(hwnd, SW_HIDE);
    } else if (method == "title") {
      ::SetWindowTextW(hwnd, Utf16(Text(args, "text")).c_str());
    } else if (method == "drag") {
      // У окна звонка на Windows обычная системная шапка — за неё и тянут
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
}
