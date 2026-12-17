#include "ocr_bridge.h"

#include <windows.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace wgi = winrt::Windows::Graphics::Imaging;
namespace wmo = winrt::Windows::Media::Ocr;
namespace wss = winrt::Windows::Storage::Streams;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

std::string Utf8(const winrt::hstring& s) { return winrt::to_string(s); }

EncodableMap Recognize(const std::vector<uint8_t>& png) {
  EncodableMap out;
  wss::InMemoryRandomAccessStream stream;
  wss::DataWriter writer(stream);
  writer.WriteBytes(winrt::array_view<const uint8_t>(png));
  writer.StoreAsync().get();
  writer.DetachStream();
  stream.Seek(0);
  auto decoder = wgi::BitmapDecoder::CreateAsync(stream).get();
  auto bitmap = decoder
                    .GetSoftwareBitmapAsync(wgi::BitmapPixelFormat::Bgra8,
                                            wgi::BitmapAlphaMode::Premultiplied)
                    .get();
  auto engine = wmo::OcrEngine::TryCreateFromUserProfileLanguages();
  if (!engine) {
    engine = wmo::OcrEngine::TryCreateFromLanguage(
        winrt::Windows::Globalization::Language(L"en-US"));
  }
  if (!engine) {
    out[EncodableValue("error")] = EncodableValue("no OCR language installed");
    return out;
  }
  auto result = engine.RecognizeAsync(bitmap).get();
  EncodableList lines;
  std::string text;
  for (const auto& line : result.Lines()) {
    double x0 = 1e9, y0 = 1e9, x1 = 0, y1 = 0;
    for (const auto& w : line.Words()) {
      auto r = w.BoundingRect();
      x0 = (std::min)(x0, static_cast<double>(r.X));
      y0 = (std::min)(y0, static_cast<double>(r.Y));
      x1 = (std::max)(x1, static_cast<double>(r.X + r.Width));
      y1 = (std::max)(y1, static_cast<double>(r.Y + r.Height));
    }
    const std::string t = Utf8(line.Text());
    text += t + "\n";
    lines.push_back(EncodableValue(EncodableMap{
        {EncodableValue("text"), EncodableValue(t)},
        {EncodableValue("x"), EncodableValue(x0)},
        {EncodableValue("y"), EncodableValue(y0)},
        {EncodableValue("w"), EncodableValue(x1 - x0)},
        {EncodableValue("h"), EncodableValue(y1 - y0)},
    }));
  }
  out[EncodableValue("text")] = EncodableValue(text);
  out[EncodableValue("lines")] = EncodableValue(lines);
  out[EncodableValue("language")] =
      EncodableValue(Utf8(engine.RecognizerLanguage().LanguageTag()));
  return out;
}

}  // namespace

struct OcrBridge::Impl {
  struct Worker {
    std::thread thread;
    std::shared_ptr<std::atomic<bool>> done;
  };

  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  std::mutex mu;
  std::map<int64_t, std::optional<EncodableMap>> jobs;
  std::vector<Worker> workers;
  int64_t next = 1;

  ~Impl() {
    std::vector<Worker> all;
    {
      std::lock_guard<std::mutex> lock(mu);
      all = std::move(workers);
    }
    for (auto& w : all) {
      if (w.thread.joinable()) w.thread.join();
    }
  }

  int64_t Start(std::vector<uint8_t> png) {
    int64_t id;
    std::vector<Worker> finished;
    {
      std::lock_guard<std::mutex> lock(mu);
      id = next++;
      jobs[id] = std::nullopt;
      for (auto it = workers.begin(); it != workers.end();) {
        if (*it->done) {
          finished.push_back(std::move(*it));
          it = workers.erase(it);
        } else {
          ++it;
        }
      }
    }
    // Already finished: joining them does not wait.
    for (auto& w : finished) w.thread.join();
    auto done = std::make_shared<std::atomic<bool>>(false);
    std::thread t([this, id, done, png = std::move(png)]() {
      winrt::init_apartment(winrt::apartment_type::multi_threaded);
      EncodableMap r;
      try {
        r = Recognize(png);
      } catch (const winrt::hresult_error& e) {
        r[EncodableValue("error")] = EncodableValue(Utf8(e.message()));
      } catch (...) {
        r[EncodableValue("error")] = EncodableValue("OCR failed");
      }
      winrt::uninit_apartment();
      {
        std::lock_guard<std::mutex> lock(mu);
        jobs[id] = std::move(r);
      }
      *done = true;
    });
    std::lock_guard<std::mutex> lock(mu);
    workers.push_back({std::move(t), done});
    return id;
  }
};

OcrBridge::OcrBridge(flutter::BinaryMessenger* messenger, HWND window)
    : impl_(std::make_unique<Impl>()) {
  impl_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "aura/ocr", &flutter::StandardMethodCodec::GetInstance());
  Impl* impl = impl_.get();
  impl_->channel->SetMethodCallHandler(
      [impl, window](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const auto* args = std::get_if<EncodableMap>(call.arguments());
        if (call.method_name() == "hide" && args) {
          auto it = args->find(EncodableValue("on"));
          const bool on = it != args->end() &&
                          std::get_if<bool>(&it->second) &&
                          std::get<bool>(it->second);
          // WDA_EXCLUDEFROMCAPTURE (Windows 10 2004 and later).
          const BOOL ok = SetWindowDisplayAffinity(window, on ? 0x11 : 0);
          result->Success(EncodableValue(ok != FALSE));
          return;
        }
        if (call.method_name() == "start" && args) {
          auto it = args->find(EncodableValue("png"));
          const auto* bytes = it == args->end()
                                  ? nullptr
                                  : std::get_if<std::vector<uint8_t>>(&it->second);
          if (!bytes) {
            result->Error("bad_args", "png missing");
            return;
          }
          result->Success(EncodableValue(impl->Start(*bytes)));
          return;
        }
        if (call.method_name() == "result" && args) {
          auto it = args->find(EncodableValue("id"));
          if (it == args->end()) {
            result->Error("bad_args", "id missing");
            return;
          }
          int64_t id = 0;
          if (const auto* i32 = std::get_if<int32_t>(&it->second)) id = *i32;
          if (const auto* i64 = std::get_if<int64_t>(&it->second)) id = *i64;
          std::lock_guard<std::mutex> lock(impl->mu);
          auto job = impl->jobs.find(id);
          if (job == impl->jobs.end() || !job->second) {
            result->Success();
            return;
          }
          EncodableMap r = std::move(*job->second);
          impl->jobs.erase(job);
          result->Success(EncodableValue(r));
          return;
        }
        result->NotImplemented();
      });
}

OcrBridge::~OcrBridge() = default;
