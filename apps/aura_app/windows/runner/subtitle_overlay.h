#ifndef RUNNER_SUBTITLE_OVERLAY_H_
#define RUNNER_SUBTITLE_OVERLAY_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

// Channel "aura/subtitles": live subtitles over every window (videos,
// calls). A small translucent bar at the bottom of the screen that clicks
// pass through. "show" {text, original} updates it, "hide" removes it.
class SubtitleOverlay {
 public:
  explicit SubtitleOverlay(flutter::BinaryMessenger* messenger);
  ~SubtitleOverlay();

 private:
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void Show(const std::wstring& text, const std::wstring& original);
  void Hide();
  void Paint(HDC dc, const RECT& rc);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND hwnd_ = nullptr;
  HFONT big_ = nullptr;
  HFONT small_ = nullptr;
  UINT dpi_ = 96;
  std::wstring text_;
  std::wstring original_;
};

#endif  // RUNNER_SUBTITLE_OVERLAY_H_
