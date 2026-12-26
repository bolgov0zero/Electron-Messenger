#include "probe_native.h"

#include <windows.h>
#include <spellcheck.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Channel = flutter::MethodChannel<EncodableValue>;

// Каналы живут, пока живёт приложение
std::vector<std::unique_ptr<Channel>> g_channels;
HWND g_main_view = nullptr;

HWND MainWindow() { return g_main_view ? ::GetAncestor(g_main_view, GA_ROOT) : nullptr; }

std::wstring Utf16(const std::string& s) {
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  if (n > 0) ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &out[0], n);
  return out;
}

std::string Utf8(const wchar_t* s) {
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, s, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string out(n - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, s, -1, &out[0], n - 1, nullptr, nullptr);
  return out;
}

bool IsCyrillic(const std::wstring& word) {
  for (const wchar_t c : word) {
    if (c >= 0x0400 && c <= 0x04FF) return true;
  }
  return false;
}

// Проверка одним языком: берутся только ошибки в словах «своего» алфавита
void Check(ISpellCheckerFactory* factory, const std::wstring& text, const wchar_t* language, bool cyrillic, EncodableList& found) {
  BOOL supported = FALSE;
  if (FAILED(factory->IsSupported(language, &supported)) || !supported) return;
  ISpellChecker* checker = nullptr;
  if (FAILED(factory->CreateSpellChecker(language, &checker))) return;
  IEnumSpellingError* errors = nullptr;
  if (SUCCEEDED(checker->Check(text.c_str(), &errors))) {
    ISpellingError* error = nullptr;
    while (errors->Next(&error) == S_OK) {
      ULONG start = 0, length = 0;
      error->get_StartIndex(&start);
      error->get_Length(&length);
      error->Release();
      const std::wstring word = text.substr(start, length);
      if (IsCyrillic(word) != cyrillic) continue;
      EncodableList suggestions;
      IEnumString* strings = nullptr;
      if (SUCCEEDED(checker->Suggest(word.c_str(), &strings))) {
        LPOLESTR item = nullptr;
        while (suggestions.size() < 5 && strings->Next(1, &item, nullptr) == S_OK) {
          suggestions.push_back(EncodableValue(Utf8(item)));
          ::CoTaskMemFree(item);
        }
        strings->Release();
      }
      found.push_back(EncodableValue(EncodableMap{
          {EncodableValue("start"), EncodableValue(static_cast<int>(start))},
          {EncodableValue("end"), EncodableValue(static_cast<int>(start + length))},
          {EncodableValue("suggestions"), EncodableValue(suggestions)},
      }));
    }
    errors->Release();
  }
  checker->Release();
}

Channel* AddChannel(flutter::FlutterViewController* controller, const char* name) {
  g_channels.push_back(std::make_unique<Channel>(controller->engine()->messenger(), name, &flutter::StandardMethodCodec::GetInstance()));
  return g_channels.back().get();
}

}  // namespace

void RegisterProbeSpellCheck(flutter::FlutterViewController* controller) {
  g_main_view = controller->view()->GetNativeWindow();
  AddChannel(controller, "probe/spellcheck")->SetMethodCallHandler([](const auto& call, auto result) {
    const auto* argument = std::get_if<std::string>(call.arguments());
    ISpellCheckerFactory* factory = nullptr;
    if (call.method_name() != "check" || !argument ||
        FAILED(::CoCreateInstance(__uuidof(SpellCheckerFactory), nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
      result->NotImplemented();
      return;
    }
    const std::wstring text = Utf16(*argument);
    EncodableList found;
    Check(factory, text, L"ru-RU", true, found);
    Check(factory, text, L"en-US", false, found);
    factory->Release();
    result->Success(EncodableValue(found));
  });
}

void RegisterProbeWindow(flutter::FlutterViewController* controller) {
  const HWND view = controller->view()->GetNativeWindow();
  AddChannel(controller, "probe/window")->SetMethodCallHandler([view](const auto& call, auto result) {
    if (call.method_name() != "asIncomingCall") {
      result->NotImplemented();
      return;
    }
    const HWND window = ::GetAncestor(view, GA_ROOT);
    const bool stolen = ::GetForegroundWindow() == window;
    ::SetWindowLongPtr(window, GWL_STYLE, static_cast<LONG_PTR>(WS_POPUP | WS_CLIPCHILDREN));
    ::SetWindowLongPtr(window, GWL_EXSTYLE, static_cast<LONG_PTR>(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE));
    const BOOL excluded = ::SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);
    RECT work{};
    ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
    const double scale = ::GetDpiForWindow(window) / 96.0;
    const int width = static_cast<int>(360 * scale), height = static_cast<int>(176 * scale);
    ::SetWindowPos(window, HWND_TOPMOST, work.right - width - 6, work.top + 6, width, height,
                   SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    // Плагин при создании окна отдаёт ему фокус (сразу в обработчике создания вернуть не получается) —
    // возвращаем главному, когда окно уже настроено
    if (::GetForegroundWindow() == window && MainWindow()) ::SetForegroundWindow(MainWindow());
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("topmost"), EncodableValue((::GetWindowLongPtr(window, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0)},
        {EncodableValue("captureExcluded"), EncodableValue(excluded != FALSE)},
        {EncodableValue("isKey"), EncodableValue(::GetForegroundWindow() == window)},
        {EncodableValue("stolenOnCreate"), EncodableValue(stolen)},
        {EncodableValue("mainFocused"), EncodableValue(::GetForegroundWindow() == MainWindow())},
        {EncodableValue("width"), EncodableValue(width)},
        {EncodableValue("height"), EncodableValue(height)},
    }));
  });
}
