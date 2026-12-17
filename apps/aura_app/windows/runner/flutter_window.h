#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "media_bridge.h"
#include "ocr_bridge.h"
#include "dictation_key.h"
#include "subtitle_overlay.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Global shortcut (Ctrl+Alt+A) that brings Aura up and starts listening.
  static constexpr int kAuraHotkeyId = 0xA0A;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      hotkey_channel_;

  // Channel "aura/media": players, controls and loudness.
  std::unique_ptr<MediaBridge> media_;

  // Channel "aura/ocr": text in an image, with the Windows OCR engine.
  std::unique_ptr<OcrBridge> ocr_;

  // Channel "aura/dictation": hold a key to dictate in any program.
  std::unique_ptr<DictationKey> dictation_;

  // Channel "aura/subtitles": live subtitles over every window.
  std::unique_ptr<SubtitleOverlay> subtitles_;

  // Icon in the system tray: Aura stays there when the window is closed.
  static constexpr UINT kTrayMessage = WM_APP + 0x41;
  static constexpr UINT kTrayOpen = 1, kTrayListen = 2, kTrayQuit = 3;
  bool tray_added_ = false;
  bool quitting_ = false;
  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();
  void BringToFront();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
