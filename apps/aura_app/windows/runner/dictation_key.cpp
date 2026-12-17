#include "dictation_key.h"

#include <flutter/standard_method_codec.h>

#include <map>
#include <string>

using flutter::EncodableMap;
using flutter::EncodableValue;

DictationKey* DictationKey::instance_ = nullptr;

namespace {

DWORD KeyOf(const std::string& name) {
  static const std::map<std::string, DWORD> keys = {
      {"rctrl", VK_RCONTROL}, {"ralt", VK_RMENU}, {"rshift", VK_RSHIFT},
      {"f8", VK_F8},          {"f9", VK_F9},      {"pause", VK_PAUSE},
  };
  auto it = keys.find(name);
  return it == keys.end() ? VK_RCONTROL : it->second;
}

}  // namespace

DictationKey::DictationKey(flutter::BinaryMessenger* messenger) {
  instance_ = this;
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "aura/dictation",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() != "enable") {
          result->NotImplemented();
          return;
        }
        bool on = false;
        std::string key = "rctrl";
        if (const auto* args = std::get_if<EncodableMap>(call.arguments())) {
          auto o = args->find(EncodableValue("on"));
          if (o != args->end() && std::get_if<bool>(&o->second)) {
            on = std::get<bool>(o->second);
          }
          auto k = args->find(EncodableValue("key"));
          if (k != args->end() && std::get_if<std::string>(&k->second)) {
            key = std::get<std::string>(k->second);
          }
        }
        Enable(on, KeyOf(key));
        result->Success(EncodableValue(hook_ != nullptr));
      });
}

DictationKey::~DictationKey() {
  Enable(false, vk_);
  if (instance_ == this) instance_ = nullptr;
}

void DictationKey::Enable(bool on, DWORD vk) {
  vk_ = vk;
  down_ = false;
  if (on && !hook_) {
    hook_ = SetWindowsHookEx(WH_KEYBOARD_LL, Hook, GetModuleHandle(nullptr), 0);
  } else if (!on && hook_) {
    UnhookWindowsHookEx(hook_);
    hook_ = nullptr;
  }
}

LRESULT CALLBACK DictationKey::Hook(int code, WPARAM wparam, LPARAM lparam) {
  DictationKey* self = instance_;
  if (code == HC_ACTION && self && self->channel_) {
    const auto* k = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    const bool press = wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN;
    const bool release = wparam == WM_KEYUP || wparam == WM_SYSKEYUP;
    if (k->vkCode == self->vk_) {
      if (press && !self->down_) {
        self->down_ = true;
        self->other_ = false;
        self->channel_->InvokeMethod("down", nullptr);
      } else if (release && self->down_) {
        self->down_ = false;
        self->channel_->InvokeMethod(self->other_ ? "cancel" : "up", nullptr);
      }
    } else if (press && self->down_ && !self->other_) {
      // A shortcut such as right Ctrl+C: not dictation.
      self->other_ = true;
      self->channel_->InvokeMethod("cancel", nullptr);
    }
  }
  return CallNextHookEx(nullptr, code, wparam, lparam);
}
