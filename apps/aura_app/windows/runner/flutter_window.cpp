#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <optional>
#include <shellapi.h>

#include "resource.h"

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Ctrl+Alt+A from any program: Aura comes to the front and listens.
  hotkey_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "aura/hotkey",
          &flutter::StandardMethodCodec::GetInstance());
  RegisterHotKey(GetHandle(), kAuraHotkeyId, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                 'A');
  AddTrayIcon();
  // What the PC's players are playing, and its loudness for the visualizer.
  media_ = std::make_unique<MediaBridge>(
      flutter_controller_->engine()->messenger());
  // Offline text recognition for "cosa c'è scritto qui?".
  ocr_ = std::make_unique<OcrBridge>(
      flutter_controller_->engine()->messenger(), GetHandle());
  dictation_ = std::make_unique<DictationKey>(
      flutter_controller_->engine()->messenger());
  subtitles_ = std::make_unique<SubtitleOverlay>(
      flutter_controller_->engine()->messenger());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::AddTrayIcon() {
  NOTIFYICONDATA nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = 1;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid.uCallbackMessage = kTrayMessage;
  nid.hIcon = static_cast<HICON>(
      LoadImage(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON),
                IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                GetSystemMetrics(SM_CYSMICON), 0));
  wcscpy_s(nid.szTip, L"Aura (Ctrl+Alt+A per parlarle)");
  tray_added_ = Shell_NotifyIcon(NIM_ADD, &nid) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_) return;
  NOTIFYICONDATA nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = 1;
  Shell_NotifyIcon(NIM_DELETE, &nid);
  tray_added_ = false;
}

void FlutterWindow::BringToFront() {
  HWND hwnd = GetHandle();
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  ShowWindow(hwnd, SW_SHOW);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenu(menu, MF_STRING, kTrayOpen, L"Apri Aura");
  AppendMenu(menu, MF_STRING, kTrayListen, L"Parla con Aura\tCtrl+Alt+A");
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kTrayQuit, L"Esci da Aura");
  POINT pt;
  GetCursorPos(&pt);
  SetForegroundWindow(GetHandle());
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x,
                            pt.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  if (cmd == kTrayOpen) {
    BringToFront();
  } else if (cmd == kTrayListen) {
    BringToFront();
    if (hotkey_channel_) hotkey_channel_->InvokeMethod("pressed", nullptr);
  } else if (cmd == kTrayQuit) {
    quitting_ = true;
    DestroyWindow(GetHandle());
  }
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  UnregisterHotKey(GetHandle(), kAuraHotkeyId);
  hotkey_channel_ = nullptr;
  media_ = nullptr;
  ocr_ = nullptr;
  dictation_ = nullptr;
  subtitles_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_CLOSE:
      // Closing the window keeps Aura running in the tray (she is an
      // always-on assistant); "Esci da Aura" in the tray menu quits.
      if (tray_added_ && !quitting_) {
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
    case kTrayMessage:
      if (LOWORD(lparam) == WM_LBUTTONUP ||
          LOWORD(lparam) == WM_LBUTTONDBLCLK) {
        BringToFront();
        return 0;
      }
      if (LOWORD(lparam) == WM_RBUTTONUP || LOWORD(lparam) == WM_CONTEXTMENU) {
        ShowTrayMenu();
        return 0;
      }
      break;
    case WM_HOTKEY:
      if (wparam == kAuraHotkeyId) {
        BringToFront();
        if (hotkey_channel_) hotkey_channel_->InvokeMethod("pressed", nullptr);
        return 0;
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
