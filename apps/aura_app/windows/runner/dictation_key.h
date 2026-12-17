#ifndef RUNNER_DICTATION_KEY_H_
#define RUNNER_DICTATION_KEY_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

// Channel "aura/dictation": "dictate anywhere" by holding one key (right
// Ctrl by default) in any program. A low-level keyboard hook, on only
// while the user wants it, tells Dart "down", "up" and "cancel" (another
// key pressed with it: a shortcut, not dictation). Keys always go on to
// the program in use.
class DictationKey {
 public:
  explicit DictationKey(flutter::BinaryMessenger* messenger);
  ~DictationKey();

 private:
  static LRESULT CALLBACK Hook(int code, WPARAM wparam, LPARAM lparam);
  void Enable(bool on, DWORD vk);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HHOOK hook_ = nullptr;
  DWORD vk_ = VK_RCONTROL;
  bool down_ = false;
  bool other_ = false;
  static DictationKey* instance_;
};

#endif  // RUNNER_DICTATION_KEY_H_
