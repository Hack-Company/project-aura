#include "media_bridge.h"

#include <windows.h>

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>
#include <winrt/Windows.Storage.Streams.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <complex>
#include <condition_variable>
#include <deque>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace wmc = winrt::Windows::Media::Control;
namespace wss = winrt::Windows::Storage::Streams;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

constexpr int kBands = 48;
constexpr int kFft = 1024;

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

struct Session {
  std::string app, title, artist, album, status, art_key;
  double position = 0, duration = 0;
  int64_t updated_ms = 0;
  bool current = false;
};

// In-place radix-2 FFT.
void Fft(std::vector<std::complex<float>>& a) {
  const size_t n = a.size();
  for (size_t i = 1, j = 0; i < n; i++) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) std::swap(a[i], a[j]);
  }
  for (size_t len = 2; len <= n; len <<= 1) {
    const float ang = -2.0f * 3.14159265f / static_cast<float>(len);
    const std::complex<float> wl(std::cos(ang), std::sin(ang));
    for (size_t i = 0; i < n; i += len) {
      std::complex<float> w(1.0f, 0.0f);
      for (size_t k = 0; k < len / 2; k++) {
        const auto u = a[i + k];
        const auto v = a[i + k + len / 2] * w;
        a[i + k] = u + v;
        a[i + k + len / 2] = u - v;
        w *= wl;
      }
    }
  }
}

}  // namespace

struct MediaBridge::Impl {
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;

  std::mutex mu;
  std::condition_variable cv;
  std::vector<Session> sessions;
  std::map<std::string, std::vector<uint8_t>> art;  // art_key -> image
  std::deque<std::pair<std::string, std::string>> commands;
  std::atomic<bool> stop{false};
  std::thread sessions_thread;

  std::mutex levels_mu;
  std::array<float, kBands> levels{};
  std::atomic<int64_t> levels_asked{0};
  std::thread levels_thread;

  // What the PC plays as 16 kHz mono, for live subtitles ("pcm").
  std::mutex pcm_mu;
  std::vector<float> pcm;
  std::atomic<int64_t> pcm_asked{0};

  bool PcmWanted() const { return NowMs() - pcm_asked.load() < 3000; }
  bool LevelsWanted() const {
    return NowMs() - levels_asked.load() < 3000 || PcmWanted();
  }

  // ---- Media sessions (all players) ------------------------------------

  void SessionsLoop() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    wmc::GlobalSystemMediaTransportControlsSessionManager mgr{nullptr};
    while (!stop) {
      try {
        if (!mgr) {
          mgr = wmc::GlobalSystemMediaTransportControlsSessionManager::
                    RequestAsync()
                        .get();
        }
        RunCommands(mgr);
        Snapshot(mgr);
      } catch (...) {
        mgr = nullptr;
      }
      std::unique_lock<std::mutex> lock(mu);
      cv.wait_for(lock, std::chrono::milliseconds(800),
                  [&] { return stop.load() || !commands.empty(); });
    }
    winrt::uninit_apartment();
  }

  void RunCommands(
      const wmc::GlobalSystemMediaTransportControlsSessionManager& mgr) {
    std::deque<std::pair<std::string, std::string>> todo;
    {
      std::lock_guard<std::mutex> lock(mu);
      std::swap(todo, commands);
    }
    for (const auto& [app, action] : todo) {
      wmc::GlobalSystemMediaTransportControlsSession target{nullptr};
      for (const auto& s : mgr.GetSessions()) {
        if (winrt::to_string(s.SourceAppUserModelId()) == app) target = s;
      }
      if (!target) target = mgr.GetCurrentSession();
      if (!target) continue;
      try {
        if (action == "toggle") {
          target.TryTogglePlayPauseAsync().get();
        } else if (action == "play") {
          target.TryPlayAsync().get();
        } else if (action == "pause") {
          target.TryPauseAsync().get();
        } else if (action == "next") {
          target.TrySkipNextAsync().get();
        } else if (action == "previous") {
          target.TrySkipPreviousAsync().get();
        } else if (action.rfind("seek:", 0) == 0) {
          const double sec = std::stod(action.substr(5));
          target
              .TryChangePlaybackPositionAsync(
                  static_cast<int64_t>(sec * 10000000.0))
              .get();
        }
      } catch (...) {
      }
    }
  }

  void Snapshot(
      const wmc::GlobalSystemMediaTransportControlsSessionManager& mgr) {
    std::string current;
    if (auto c = mgr.GetCurrentSession()) {
      current = winrt::to_string(c.SourceAppUserModelId());
    }
    std::vector<Session> next;
    for (const auto& s : mgr.GetSessions()) {
      Session o;
      o.app = winrt::to_string(s.SourceAppUserModelId());
      o.current = o.app == current;
      try {
        switch (s.GetPlaybackInfo().PlaybackStatus()) {
          case wmc::GlobalSystemMediaTransportControlsSessionPlaybackStatus::
              Playing:
            o.status = "playing";
            break;
          case wmc::GlobalSystemMediaTransportControlsSessionPlaybackStatus::
              Paused:
            o.status = "paused";
            break;
          default:
            o.status = "stopped";
        }
        const auto p = s.TryGetMediaPropertiesAsync().get();
        o.title = winrt::to_string(p.Title());
        o.artist = winrt::to_string(p.Artist());
        o.album = winrt::to_string(p.AlbumTitle());
        o.art_key = o.app + "|" + o.title + "|" + o.artist;
        bool known;
        {
          std::lock_guard<std::mutex> lock(mu);
          known = art.count(o.art_key) > 0;
        }
        if (!known) {
          std::vector<uint8_t> bytes;
          if (const auto thumb = p.Thumbnail()) {
            try {
              const auto stream = thumb.OpenReadAsync().get();
              const auto size = static_cast<uint32_t>(stream.Size());
              if (size > 0 && size < 8 * 1024 * 1024) {
                wss::DataReader reader(stream);
                reader.LoadAsync(size).get();
                bytes.resize(size);
                reader.ReadBytes(bytes);
              }
            } catch (...) {
            }
          }
          std::lock_guard<std::mutex> lock(mu);
          if (art.size() > 24) art.clear();
          art[o.art_key] = std::move(bytes);
        }
        const auto t = s.GetTimelineProperties();
        o.position = static_cast<double>(t.Position().count()) / 1e7;
        o.duration =
            static_cast<double>((t.EndTime() - t.StartTime()).count()) / 1e7;
        o.updated_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(
                winrt::clock::to_sys(t.LastUpdatedTime()).time_since_epoch())
                .count();
      } catch (...) {
      }
      next.push_back(std::move(o));
    }
    std::lock_guard<std::mutex> lock(mu);
    sessions = std::move(next);
  }

  // ---- Loudness of what the PC plays (WASAPI loopback) -------------------

  void LevelsLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    while (!stop) {
      if (!LevelsWanted()) {
        {
          std::lock_guard<std::mutex> lock(levels_mu);
          levels.fill(0);
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(200));
        continue;
      }
      if (!Capture()) {
        std::this_thread::sleep_for(std::chrono::seconds(1));
      }
    }
    CoUninitialize();
  }

  static std::wstring DefaultId(IMMDeviceEnumerator* en) {
    ComPtr<IMMDevice> dev;
    if (FAILED(en->GetDefaultAudioEndpoint(eRender, eConsole, &dev))) {
      return L"";
    }
    LPWSTR id = nullptr;
    std::wstring out;
    if (SUCCEEDED(dev->GetId(&id))) {
      out = id;
      CoTaskMemFree(id);
    }
    return out;
  }

  bool Capture() {
    ComPtr<IMMDeviceEnumerator> en;
    if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&en)))) {
      return false;
    }
    ComPtr<IMMDevice> dev;
    if (FAILED(en->GetDefaultAudioEndpoint(eRender, eConsole, &dev))) {
      return false;
    }
    const std::wstring id = DefaultId(en.Get());
    ComPtr<IAudioClient> client;
    if (FAILED(dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                             reinterpret_cast<void**>(client.GetAddressOf())))) {
      return false;
    }
    WAVEFORMATEX* wf = nullptr;
    if (FAILED(client->GetMixFormat(&wf))) return false;
    const bool is_float =
        wf->wFormatTag == WAVE_FORMAT_IEEE_FLOAT ||
        (wf->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
         reinterpret_cast<WAVEFORMATEXTENSIBLE*>(wf)->SubFormat.Data1 == 3);
    const int channels = wf->nChannels;
    const int bits = wf->wBitsPerSample;
    const float rate = static_cast<float>(wf->nSamplesPerSec);
    HRESULT hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                    AUDCLNT_STREAMFLAGS_LOOPBACK, 2000000, 0,
                                    wf, nullptr);
    CoTaskMemFree(wf);
    if (FAILED(hr)) return false;
    ComPtr<IAudioCaptureClient> capture;
    if (FAILED(client->GetService(IID_PPV_ARGS(&capture)))) return false;
    if (FAILED(client->Start())) return false;

    // Box-filter down to 16 kHz for the recognizer.
    const float step = 16000.0f / rate;
    float acc_pos = 0, acc_sum = 0;
    int acc_n = 0;
    std::vector<float> pcm_out;
    std::vector<float> ring(kFft, 0.0f);
    size_t head = 0;
    auto push = [&](float v) {
      ring[head] = v;
      head = (head + 1) % kFft;
      if (!PcmWanted()) return;
      acc_sum += v;
      acc_n++;
      acc_pos += step;
      if (acc_pos >= 1.0f) {
        acc_pos -= 1.0f;
        pcm_out.push_back(acc_sum / static_cast<float>(acc_n));
        acc_sum = 0;
        acc_n = 0;
      }
    };
    auto last_packet = std::chrono::steady_clock::now();
    auto last_draw = last_packet;
    auto last_check = last_packet;
    bool ok = true;
    while (!stop && LevelsWanted()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(12));
      UINT32 packet = 0;
      while (SUCCEEDED(hr = capture->GetNextPacketSize(&packet)) &&
             packet > 0) {
        BYTE* data = nullptr;
        UINT32 frames = 0;
        DWORD flags = 0;
        if (FAILED(hr = capture->GetBuffer(&data, &frames, &flags, nullptr,
                                           nullptr))) {
          break;
        }
        const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
        for (UINT32 f = 0; f < frames; f++) {
          float sum = 0;
          if (!silent) {
            for (int c = 0; c < channels; c++) {
              const size_t i = static_cast<size_t>(f) * channels + c;
              if (is_float) {
                sum += reinterpret_cast<const float*>(data)[i];
              } else if (bits == 16) {
                sum += reinterpret_cast<const int16_t*>(data)[i] / 32768.0f;
              } else if (bits == 32) {
                sum += static_cast<float>(
                    reinterpret_cast<const int32_t*>(data)[i] / 2147483648.0);
              }
            }
          }
          push(sum / static_cast<float>(std::max(1, channels)));
        }
        capture->ReleaseBuffer(frames);
        last_packet = std::chrono::steady_clock::now();
      }
      if (FAILED(hr)) {
        ok = false;  // device gone (headphones out...): start again
        break;
      }
      const auto now = std::chrono::steady_clock::now();
      // Nothing playing: Windows sends no packets, so feed silence.
      if (now - last_packet > std::chrono::milliseconds(60)) {
        for (int i = 0; i < 256; i++) push(0);
      }
      if (!pcm_out.empty()) {
        std::lock_guard<std::mutex> lock(pcm_mu);
        pcm.insert(pcm.end(), pcm_out.begin(), pcm_out.end());
        // At most 30 seconds waiting: older sound is dropped.
        if (pcm.size() > 16000 * 30) {
          pcm.erase(pcm.begin(), pcm.end() - 16000 * 30);
        }
        pcm_out.clear();
      }
      if (now - last_draw >= std::chrono::milliseconds(30)) {
        last_draw = now;
        Analyse(ring, head, rate);
      }
      if (now - last_check > std::chrono::seconds(2)) {
        last_check = now;
        if (DefaultId(en.Get()) != id) break;  // the user changed speakers
      }
    }
    client->Stop();
    return ok;
  }

  void Analyse(const std::vector<float>& ring, size_t head, float rate) {
    std::vector<std::complex<float>> a(kFft);
    for (int i = 0; i < kFft; i++) {
      const float w =
          0.5f - 0.5f * std::cos(2.0f * 3.14159265f * i / (kFft - 1));
      a[i] = {ring[(head + i) % kFft] * w, 0.0f};
    }
    Fft(a);
    const float top = std::min(16000.0f, rate / 2.0f);
    std::array<float, kBands> next{};
    for (int b = 0; b < kBands; b++) {
      const float f0 = 40.0f * std::pow(top / 40.0f, b / float(kBands));
      const float f1 = 40.0f * std::pow(top / 40.0f, (b + 1) / float(kBands));
      int k0 = static_cast<int>(f0 * kFft / rate);
      int k1 = std::max(k0 + 1, static_cast<int>(std::ceil(f1 * kFft / rate)));
      k0 = std::clamp(k0, 1, kFft / 2 - 1);
      k1 = std::clamp(k1, k0 + 1, kFft / 2);
      float m = 0;
      for (int k = k0; k < k1; k++) m = std::max(m, std::abs(a[k]));
      const float db = 20.0f * std::log10(m / (kFft / 4.0f) + 1e-9f);
      next[b] = std::clamp((db + 72.0f) / 62.0f, 0.0f, 1.0f);
    }
    std::lock_guard<std::mutex> lock(levels_mu);
    for (int b = 0; b < kBands; b++) {
      // Up at once, down slowly: bars that breathe with the beat.
      levels[b] = std::max(next[b], levels[b] * 0.82f);
    }
  }

  // ---- Channel ----------------------------------------------------------

  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    auto arg = [&](const char* k) -> std::string {
      if (!args) return "";
      const auto it = args->find(EncodableValue(k));
      if (it == args->end()) return "";
      const auto* s = std::get_if<std::string>(&it->second);
      return s ? *s : "";
    };
    const auto& m = call.method_name();
    if (m == "state") {
      EncodableList list;
      std::lock_guard<std::mutex> lock(mu);
      for (const auto& s : sessions) {
        list.push_back(EncodableValue(EncodableMap{
            {EncodableValue("app"), EncodableValue(s.app)},
            {EncodableValue("title"), EncodableValue(s.title)},
            {EncodableValue("artist"), EncodableValue(s.artist)},
            {EncodableValue("album"), EncodableValue(s.album)},
            {EncodableValue("status"), EncodableValue(s.status)},
            {EncodableValue("position"), EncodableValue(s.position)},
            {EncodableValue("duration"), EncodableValue(s.duration)},
            {EncodableValue("updated"), EncodableValue(s.updated_ms)},
            {EncodableValue("current"), EncodableValue(s.current)},
            {EncodableValue("artKey"), EncodableValue(s.art_key)},
        }));
      }
      result->Success(EncodableValue(list));
    } else if (m == "art") {
      std::lock_guard<std::mutex> lock(mu);
      const auto it = art.find(arg("key"));
      if (it == art.end() || it->second.empty()) {
        result->Success();
      } else {
        result->Success(EncodableValue(it->second));
      }
    } else if (m == "control") {
      {
        std::lock_guard<std::mutex> lock(mu);
        commands.emplace_back(arg("app"), arg("action"));
      }
      cv.notify_all();
      result->Success();
    } else if (m == "levels") {
      levels_asked = NowMs();
      std::vector<float> out;
      {
        std::lock_guard<std::mutex> lock(levels_mu);
        out.assign(levels.begin(), levels.end());
      }
      result->Success(EncodableValue(out));
    } else if (m == "pcm") {
      pcm_asked = NowMs();
      std::vector<float> out;
      {
        std::lock_guard<std::mutex> lock(pcm_mu);
        out.swap(pcm);
      }
      result->Success(EncodableValue(out));
    } else if (m == "stopPcm") {
      pcm_asked = 0;
      std::lock_guard<std::mutex> lock(pcm_mu);
      pcm.clear();
      result->Success();
    } else if (m == "stopLevels") {
      levels_asked = 0;
      result->Success();
    } else {
      result->NotImplemented();
    }
  }
};

MediaBridge::MediaBridge(flutter::BinaryMessenger* messenger)
    : impl_(std::make_unique<Impl>()) {
  impl_->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "aura/media", &flutter::StandardMethodCodec::GetInstance());
  Impl* impl = impl_.get();
  impl_->channel->SetMethodCallHandler(
      [impl](const auto& call, auto result) {
        impl->Handle(call, std::move(result));
      });
  impl_->sessions_thread = std::thread([impl] { impl->SessionsLoop(); });
  impl_->levels_thread = std::thread([impl] { impl->LevelsLoop(); });
}

MediaBridge::~MediaBridge() {
  impl_->channel->SetMethodCallHandler(nullptr);
  impl_->stop = true;
  impl_->cv.notify_all();
  if (impl_->sessions_thread.joinable()) impl_->sessions_thread.join();
  if (impl_->levels_thread.joinable()) impl_->levels_thread.join();
}
