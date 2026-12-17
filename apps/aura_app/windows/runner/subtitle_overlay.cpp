#include "subtitle_overlay.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

constexpr wchar_t kClass[] = L"AuraSubtitles";

std::wstring Wide(const std::string& s) {
  if (s.empty()) return L"";
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                    static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      w.data(), n);
  return w;
}

std::string Arg(const EncodableMap* args, const char* key) {
  if (!args) return "";
  auto it = args->find(EncodableValue(key));
  if (it == args->end()) return "";
  const auto* s = std::get_if<std::string>(&it->second);
  return s ? *s : "";
}

}  // namespace

SubtitleOverlay::SubtitleOverlay(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "aura/subtitles",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const auto* args = std::get_if<EncodableMap>(call.arguments());
        if (call.method_name() == "show") {
          Show(Wide(Arg(args, "text")), Wide(Arg(args, "original")));
          result->Success();
        } else if (call.method_name() == "hide") {
          Hide();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

SubtitleOverlay::~SubtitleOverlay() {
  if (hwnd_) DestroyWindow(hwnd_);
  if (big_) DeleteObject(big_);
  if (small_) DeleteObject(small_);
}

void SubtitleOverlay::Hide() {
  if (hwnd_) ShowWindow(hwnd_, SW_HIDE);
}

void SubtitleOverlay::Show(const std::wstring& text,
                           const std::wstring& original) {
  text_ = text;
  original_ = original;
  if (text_.empty()) {
    Hide();
    return;
  }
  if (!hwnd_) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.lpszClassName = kClass;
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    RegisterClassW(&wc);  // fails harmlessly when already registered
    hwnd_ = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW |
            WS_EX_NOACTIVATE,
        kClass, L"Sottotitoli di Aura", WS_POPUP, 0, 0, 10, 10, nullptr,
        nullptr, GetModuleHandle(nullptr), this);
    if (!hwnd_) return;
    SetWindowLongPtr(hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    SetLayeredWindowAttributes(hwnd_, 0, 222, LWA_ALPHA);
    dpi_ = GetDpiForSystem();
    const int big_px = MulDiv(26, dpi_, 96), small_px = MulDiv(16, dpi_, 96);
    big_ = CreateFontW(-big_px, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, DEFAULT_CHARSET, 0,
                       0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
    small_ = CreateFontW(-small_px, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
                         0, 0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
  }
  // Bottom of the main screen, 70% wide, as tall as the text needs.
  RECT work{};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int sw = work.right - work.left;
  const int w = sw * 7 / 10;
  const int pad = MulDiv(18, dpi_, 96);
  HDC dc = GetDC(hwnd_);
  RECT t{0, 0, w - 2 * pad, 0};
  SelectObject(dc, big_);
  DrawTextW(dc, text_.c_str(), -1, &t, DT_CALCRECT | DT_WORDBREAK | DT_CENTER);
  int h = (t.bottom - t.top) + 2 * pad;
  if (!original_.empty()) {
    RECT o{0, 0, w - 2 * pad, 0};
    SelectObject(dc, small_);
    DrawTextW(dc, original_.c_str(), -1, &o,
              DT_CALCRECT | DT_WORDBREAK | DT_CENTER);
    h += (o.bottom - o.top) + MulDiv(6, dpi_, 96);
  }
  ReleaseDC(hwnd_, dc);
  const int x = work.left + (sw - w) / 2;
  const int y = work.bottom - h - MulDiv(60, dpi_, 96);
  SetWindowPos(hwnd_, HWND_TOPMOST, x, y, w, h,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
  const int r = MulDiv(22, dpi_, 96);
  SetWindowRgn(hwnd_, CreateRoundRectRgn(0, 0, w + 1, h + 1, r, r), TRUE);
  InvalidateRect(hwnd_, nullptr, TRUE);
}

void SubtitleOverlay::Paint(HDC dc, const RECT& rc) {
  HBRUSH bg = CreateSolidBrush(RGB(14, 16, 26));
  FillRect(dc, &rc, bg);
  DeleteObject(bg);
  SetBkMode(dc, TRANSPARENT);
  const int pad = MulDiv(18, dpi_, 96);
  RECT area{rc.left + pad, rc.top + pad, rc.right - pad, rc.bottom - pad};
  if (!original_.empty()) {
    SelectObject(dc, small_);
    SetTextColor(dc, RGB(150, 160, 185));
    RECT o = area;
    DrawTextW(dc, original_.c_str(), -1, &o,
              DT_CALCRECT | DT_WORDBREAK | DT_CENTER);
    o.left = area.left;
    o.right = area.right;
    DrawTextW(dc, original_.c_str(), -1, &o, DT_WORDBREAK | DT_CENTER);
    area.top = o.bottom + MulDiv(6, dpi_, 96);
  }
  SelectObject(dc, big_);
  SetTextColor(dc, RGB(255, 255, 255));
  DrawTextW(dc, text_.c_str(), -1, &area, DT_WORDBREAK | DT_CENTER);
}

LRESULT CALLBACK SubtitleOverlay::WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                          LPARAM lp) {
  auto* self =
      reinterpret_cast<SubtitleOverlay*>(GetWindowLongPtr(hwnd, GWLP_USERDATA));
  switch (msg) {
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(hwnd, &ps);
      RECT rc;
      GetClientRect(hwnd, &rc);
      if (self) self->Paint(dc, rc);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}
