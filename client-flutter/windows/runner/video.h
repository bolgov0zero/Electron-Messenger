#ifndef RUNNER_VIDEO_H_
#define RUNNER_VIDEO_H_

#include <atomic>

// HEVC из файла input переделывается в MP4 (H.264 + AAC) в output средствами Media Foundation.
// Блокирует поток, поэтому зовётся из отдельного. any — без проверки кодека (только проверочная сборка).
bool TranscodeVideo(const wchar_t* input, const wchar_t* output, bool any, void (*progress)(void* context, int percent), void* context,
                    const std::atomic<bool>* cancel);

#endif  // RUNNER_VIDEO_H_
