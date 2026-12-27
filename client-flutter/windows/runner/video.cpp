// Отдельная библиотека: C++/WinRT нужны исключения, а runner Flutter собирается без них в STL.
#include "video.h"

#include <windows.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.MediaProperties.h>
#include <winrt/Windows.Media.Transcoding.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <cstdio>
#include <string>

using winrt::Windows::Foundation::AsyncStatus;
using winrt::Windows::Media::MediaProperties::MediaEncodingProfile;
using winrt::Windows::Media::MediaProperties::VideoEncodingQuality;
using winrt::Windows::Media::Transcoding::MediaTranscoder;
using winrt::Windows::Storage::CreationCollisionOption;
using winrt::Windows::Storage::StorageFile;
using winrt::Windows::Storage::StorageFolder;

namespace {
// Хранилище WinRT понимает только полный путь с обратными чертами
std::wstring FullPath(const wchar_t* path) {
  wchar_t full[32768];
  const DWORD length = ::GetFullPathNameW(path, 32768, full, nullptr);
  return length && length < 32768 ? std::wstring(full, length) : std::wstring(path);
}
}  // namespace

bool TranscodeVideo(const wchar_t* input, const wchar_t* output, bool any, void (*progress)(void* context, int percent), void* context,
                    const std::atomic<bool>* cancel) {
  try {
    winrt::init_apartment();
    const auto source = StorageFile::GetFileFromPathAsync(FullPath(input)).get();
    const auto current = MediaEncodingProfile::CreateFromFileAsync(source).get();
    const auto video = current.Video();
    if (!video) return false;
    const std::wstring codec{video.Subtype()};
    if (!any && ::_wcsicmp(codec.c_str(), L"HEVC") != 0 && ::_wcsicmp(codec.c_str(), L"HEVCES") != 0) return false;

    const unsigned width = video.Width(), height = video.Height(), longest = std::max(width, height);
    if (!width || !height) return false;
    // Длинная сторона до 1920, стороны чётные
    const double scale = longest > 1920 ? 1920.0 / longest : 1.0;
    const unsigned w = static_cast<unsigned>(width * scale) & ~1u, h = static_cast<unsigned>(height * scale) & ~1u;

    auto profile = MediaEncodingProfile::CreateMp4(VideoEncodingQuality::HD1080p);
    profile.Video().Width(w);
    profile.Video().Height(h);
    profile.Video().Bitrate(std::max(1500000u, static_cast<unsigned>(6000000.0 * w * h / (1920.0 * 1080.0))));
    const auto rate = video.FrameRate();
    if (rate.Numerator() && rate.Denominator()) {
      profile.Video().FrameRate().Numerator(rate.Numerator());
      profile.Video().FrameRate().Denominator(rate.Denominator());
    }
    profile.Video().PixelAspectRatio().Numerator(1);
    profile.Video().PixelAspectRatio().Denominator(1);
    if (!current.Audio() || !current.Audio().ChannelCount()) profile.Audio(nullptr);

    const std::wstring target = FullPath(output);
    const auto slash = target.find_last_of(L"\\/");
    if (slash == std::wstring::npos) return false;
    const auto folder = StorageFolder::GetFolderFromPathAsync(target.substr(0, slash)).get();
    const auto destination = folder.CreateFileAsync(target.substr(slash + 1), CreationCollisionOption::ReplaceExisting).get();

    MediaTranscoder transcoder;
    const auto prepared = transcoder.PrepareFileTranscodeAsync(source, destination, profile).get();
    if (!prepared.CanTranscode()) {
      std::fprintf(stderr, "video: cannot transcode, reason %d\n", static_cast<int>(prepared.FailureReason()));
      return false;
    }
    const auto operation = prepared.TranscodeAsync();
    std::atomic<int> percent{0};
    operation.Progress([&percent](auto const&, double value) { percent = static_cast<int>(value); });
    int sent = 0;
    while (operation.Status() == AsyncStatus::Started) {
      if (cancel->load()) {
        operation.Cancel();
        return false;
      }
      if (percent != sent) progress(context, sent = percent);
      ::Sleep(100);
    }
    return operation.Status() == AsyncStatus::Completed;
  } catch (const winrt::hresult_error& error) {
    std::fprintf(stderr, "video: error %08x\n", static_cast<unsigned>(error.code().value));
    return false;
  } catch (...) {
    return false;
  }
}
