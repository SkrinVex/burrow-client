#include "media_player_channel.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmsystem.h>
#include <objbase.h>
#include <propidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <thread>
#include <vector>

#include "sonic.h"

namespace {

using Microsoft::WRL::ComPtr;

constexpr UINT kMediaCallbackMsg = WM_APP + 102;
constexpr int kWaveBufferCount = 4;
constexpr int kWaveChunkFrames = 1920;

double ClampSpeed(double s) {
  if (s < 0.25) return 0.25;
  if (s > 4.0) return 4.0;
  return s;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int needed =
      ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (needed <= 1) return std::wstring();
  std::wstring out(static_cast<size_t>(needed - 1), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), needed);
  return out;
}

bool FileExistsW(const std::wstring& path) {
  if (path.empty()) return false;
  const DWORD attr = ::GetFileAttributesW(path.c_str());
  return attr != INVALID_FILE_ATTRIBUTES &&
         (attr & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

const flutter::EncodableValue* FindArg(const flutter::EncodableValue* args,
                                       const char* key) {
  if (args == nullptr) return nullptr;
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) return nullptr;
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return nullptr;
  return &it->second;
}

std::string ReadStringArg(const flutter::EncodableValue* args,
                          const char* key) {
  const auto* v = FindArg(args, key);
  if (v == nullptr) return std::string();
  if (const auto* s = std::get_if<std::string>(v)) return *s;
  return std::string();
}

int64_t ReadIntArg(const flutter::EncodableValue* args,
                   const char* key,
                   int64_t def = 0) {
  const auto* v = FindArg(args, key);
  if (v == nullptr) return def;
  if (const auto* i32 = std::get_if<int32_t>(v)) {
    return static_cast<int64_t>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(v)) {
    return *i64;
  }
  if (const auto* d = std::get_if<double>(v)) {
    return static_cast<int64_t>(*d);
  }
  return def;
}

double ReadDoubleArg(const flutter::EncodableValue* args,
                     const char* key,
                     double def = 1.0) {
  const auto* v = FindArg(args, key);
  if (v == nullptr) return def;
  if (const auto* d = std::get_if<double>(v)) return *d;
  if (const auto* i32 = std::get_if<int32_t>(v)) {
    return static_cast<double>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(v)) {
    return static_cast<double>(*i64);
  }
  return def;
}

bool ReadBoolArg(const flutter::EncodableValue* args,
                 const char* key,
                 bool def = false) {
  const auto* v = FindArg(args, key);
  if (v == nullptr) return def;
  if (const auto* b = std::get_if<bool>(v)) return *b;
  return def;
}

int64_t ReadSourceDurationMs(IMFSourceReader* reader) {
  if (reader == nullptr) return 0;
  PROPVARIANT pv;
  ::PropVariantInit(&pv);
  const HRESULT hr = reader->GetPresentationAttribute(
      static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION, &pv);
  int64_t ms = 0;
  if (SUCCEEDED(hr) && (pv.vt == VT_UI8 || pv.vt == VT_I8)) {
    ms = static_cast<int64_t>(pv.uhVal.QuadPart / 10000ULL);
  }
  ::PropVariantClear(&pv);
  return ms > 0 ? ms : 0;
}

bool SeekReaderMs(IMFSourceReader* reader, int64_t ms) {
  if (reader == nullptr) return false;
  PROPVARIANT pv;
  ::PropVariantInit(&pv);
  pv.vt = VT_I8;
  pv.hVal.QuadPart = (ms > 0 ? ms : 0) * 10000LL;
  const HRESULT hr = reader->SetCurrentPosition(GUID_NULL, pv);
  ::PropVariantClear(&pv);
  return SUCCEEDED(hr);
}

bool ConfigurePcmAudioReader(IMFSourceReader* reader,
                             int* out_sample_rate,
                             int* out_channels) {
  if (reader == nullptr) return false;
  ComPtr<IMFMediaType> partial;
  if (FAILED(MFCreateMediaType(&partial))) return false;
  if (FAILED(partial->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio))) {
    return false;
  }
  if (FAILED(partial->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM))) {
    return false;
  }
  if (FAILED(partial->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16))) {
    return false;
  }
  if (FAILED(reader->SetCurrentMediaType(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), nullptr,
          partial.Get()))) {
    return false;
  }

  ComPtr<IMFMediaType> actual;
  if (FAILED(reader->GetCurrentMediaType(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), &actual))) {
    return false;
  }
  UINT32 rate = 48000;
  UINT32 ch = 2;
  actual->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate);
  actual->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &ch);
  if (rate < 8000) rate = 48000;
  if (ch < 1 || ch > 8) ch = 2;
  *out_sample_rate = static_cast<int>(rate);
  *out_channels = static_cast<int>(ch);
  return true;
}

class WaveOutRing {
 public:
  bool Open(int sample_rate, int channels) {
    Close();
    channels_ = channels;
    event_ = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (event_ == nullptr) return false;

    WAVEFORMATEX wfx = {};
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    wfx.nChannels = static_cast<WORD>(channels);
    wfx.nSamplesPerSec = static_cast<DWORD>(sample_rate);
    wfx.wBitsPerSample = 16;
    wfx.nBlockAlign = static_cast<WORD>(channels * 2);
    wfx.nAvgBytesPerSec = static_cast<DWORD>(sample_rate * channels * 2);

    const MMRESULT res = ::waveOutOpen(
        &hwo_, WAVE_MAPPER, &wfx, reinterpret_cast<DWORD_PTR>(event_), 0,
        CALLBACK_EVENT);
    if (res != MMSYSERR_NOERROR) {
      ::CloseHandle(event_);
      event_ = nullptr;
      hwo_ = nullptr;
      return false;
    }

    slots_.resize(static_cast<size_t>(kWaveBufferCount));
    for (auto& slot : slots_) {
      slot.pcm.resize(static_cast<size_t>(kWaveChunkFrames) *
                      static_cast<size_t>(channels));
      slot.hdr = {};
      slot.hdr.dwFlags = WHDR_DONE;
    }
    return true;
  }

  void Close() {
    if (hwo_ != nullptr) {
      ::waveOutReset(hwo_);
      for (auto& slot : slots_) {
        if ((slot.hdr.dwFlags & WHDR_PREPARED) != 0) {
          ::waveOutUnprepareHeader(hwo_, &slot.hdr, sizeof(WAVEHDR));
        }
      }
      ::waveOutClose(hwo_);
      hwo_ = nullptr;
    }
    slots_.clear();
    if (event_ != nullptr) {
      ::CloseHandle(event_);
      event_ = nullptr;
    }
  }

  ~WaveOutRing() { Close(); }

  void Pause() {
    if (hwo_ != nullptr) ::waveOutPause(hwo_);
  }

  void Resume() {
    if (hwo_ != nullptr) ::waveOutRestart(hwo_);
  }

  void ResetBuffers() {
    if (hwo_ == nullptr) return;
    ::waveOutReset(hwo_);
    for (auto& slot : slots_) {
      if ((slot.hdr.dwFlags & WHDR_PREPARED) != 0) {
        ::waveOutUnprepareHeader(hwo_, &slot.hdr, sizeof(WAVEHDR));
      }
      slot.hdr = {};
      slot.hdr.dwFlags = WHDR_DONE;
    }
  }

  bool HasPendingPlayback() const {
    for (const auto& slot : slots_) {
      if ((slot.hdr.dwFlags & WHDR_DONE) == 0) return true;
    }
    return false;
  }

  int DrainSonic(SonicStream* sonic, double volume, bool* out_wrote_any) {
    *out_wrote_any = false;
    if (hwo_ == nullptr || sonic == nullptr) return 0;
    int pushed_frames = 0;
    for (auto& slot : slots_) {
      if ((slot.hdr.dwFlags & WHDR_DONE) == 0) continue;
      if ((slot.hdr.dwFlags & WHDR_PREPARED) != 0) {
        ::waveOutUnprepareHeader(hwo_, &slot.hdr, sizeof(WAVEHDR));
      }
      const int avail = sonic->Available();
      if (avail <= 0) break;
      const int frames =
          sonic->ReadShort(slot.pcm.data(), kWaveChunkFrames);
      if (frames <= 0) break;
      const size_t samples =
          static_cast<size_t>(frames) * static_cast<size_t>(channels_);
      if (volume <= 0.001) {
        std::memset(slot.pcm.data(), 0, samples * sizeof(int16_t));
      } else if (volume < 0.999) {
        for (size_t i = 0; i < samples; ++i) {
          slot.pcm[i] = static_cast<int16_t>(
              std::lround(static_cast<double>(slot.pcm[i]) * volume));
        }
      }
      slot.hdr = {};
      slot.hdr.lpData = reinterpret_cast<LPSTR>(slot.pcm.data());
      slot.hdr.dwBufferLength = static_cast<DWORD>(samples * sizeof(int16_t));
      if (::waveOutPrepareHeader(hwo_, &slot.hdr, sizeof(WAVEHDR)) ==
          MMSYSERR_NOERROR) {
        if (::waveOutWrite(hwo_, &slot.hdr, sizeof(WAVEHDR)) ==
            MMSYSERR_NOERROR) {
          *out_wrote_any = true;
          pushed_frames += frames;
        } else {
          ::waveOutUnprepareHeader(hwo_, &slot.hdr, sizeof(WAVEHDR));
          slot.hdr.dwFlags = WHDR_DONE;
        }
      }
    }
    return pushed_frames;
  }

  HANDLE event_handle() const { return event_; }

 private:
  struct Slot {
    WAVEHDR hdr = {};
    std::vector<int16_t> pcm;
  };
  HWAVEOUT hwo_ = nullptr;
  HANDLE event_ = nullptr;
  int channels_ = 2;
  std::vector<Slot> slots_;
};

struct WinFrameStore {
  std::mutex mu;
  std::vector<uint8_t> staging;
  std::vector<uint8_t> front;
  size_t staging_w = 0;
  size_t staging_h = 0;
  size_t front_w = 0;
  size_t front_h = 0;
  bool dirty = false;
  FlutterDesktopPixelBuffer pixel_buf = {};
};

}  // namespace

struct MediaPlayerController::VoiceSession {
  std::wstring path;
  int sample_rate = 48000;
  int channels = 2;
  int64_t duration_ms = 0;

  std::mutex mu;
  std::condition_variable cv;
  bool stop_requested = false;
  bool paused = false;
  bool seek_pending = false;
  int64_t seek_ms = 0;
  bool speed_pending = false;
  double speed = 1.0;

  std::thread worker;
};

struct MediaPlayerController::VideoSession {
  int64_t id = 0;
  int64_t texture_id = 0;
  std::shared_ptr<flutter::TextureVariant> texture;
  std::shared_ptr<WinFrameStore> frame_store =
      std::make_shared<WinFrameStore>();

  std::wstring path;
  std::atomic<int> width{0};
  std::atomic<int> height{0};
  int64_t duration_ms = 0;
  bool has_audio = false;
  int sample_rate = 48000;
  int channels = 2;

  std::mutex mu;
  std::condition_variable cv;
  bool stop_requested = false;
  bool playing = false;
  bool completed = false;
  bool looping = false;
  bool seek_pending = false;
  int64_t seek_ms = 0;
  bool speed_pending = false;
  double speed = 1.0;
  double volume = 1.0;
  int64_t current_pos_ms = 0;

  std::thread worker;
};

MediaPlayerController::MediaPlayerController(
    flutter::PluginRegistrarWindows* registrar,
    HWND hwnd)
    : hwnd_(hwnd), texture_registrar_(registrar->texture_registrar()) {
  if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_FULL))) {
    mf_started_ = true;
  }

  flutter::BinaryMessenger* messenger = registrar->messenger();

  voice_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "burrow/voice",
          &flutter::StandardMethodCodec::GetInstance());
  voice_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& m = call.method_name();
        const flutter::EncodableValue* args = call.arguments();

        if (m == "play") {
          const std::wstring wpath = Utf8ToWide(ReadStringArg(args, "path"));
          if (!FileExistsW(wpath)) {
            StopVoice();
            result->Error("missing", "file not found");
            return;
          }
          const int64_t pos_ms = std::max<int64_t>(0, ReadIntArg(args, "positionMs", 0));
          const double speed = ClampSpeed(ReadDoubleArg(args, "speed", 1.0));

          // Сначала проверяем, что Media Foundation открывает файл.
          ComPtr<IMFSourceReader> probe;
          int sr = 48000;
          int ch = 2;
          if (!mf_started_ ||
              FAILED(MFCreateSourceReaderFromURL(wpath.c_str(), nullptr,
                                                 &probe)) ||
              !ConfigurePcmAudioReader(probe.Get(), &sr, &ch)) {
            StopVoice();
            result->Error("unsupported", "media foundation cannot decode file");
            return;
          }
          const int64_t dur_ms = ReadSourceDurationMs(probe.Get());
          probe.Reset();

          StopVoice();

          auto sess = std::make_shared<VoiceSession>();
          sess->path = wpath;
          sess->sample_rate = sr;
          sess->channels = ch;
          sess->duration_ms = dur_ms;
          sess->speed = speed;
          sess->seek_ms = pos_ms;
          voice_ = sess;

          if (dur_ms > 0) {
            PostVoiceEvent("duration", flutter::EncodableValue(dur_ms));
          }
          PostVoiceEvent("state", flutter::EncodableValue(true));

          sess->worker = std::thread([this, sess]() {
            ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            ComPtr<IMFSourceReader> reader;
            WaveOutRing wave;
            bool ok = SUCCEEDED(MFCreateSourceReaderFromURL(
                          sess->path.c_str(), nullptr, &reader)) &&
                      ConfigurePcmAudioReader(reader.Get(), &sess->sample_rate,
                                              &sess->channels) &&
                      wave.Open(sess->sample_rate, sess->channels);
            if (!ok) {
              PostVoiceEvent("error",
                             flutter::EncodableValue("playback failed"));
              ::CoUninitialize();
              return;
            }

            SonicStream sonic(sess->sample_rate, sess->channels);
            sonic.SetSpeed(static_cast<float>(sess->speed));
            int64_t cur_pos_ms = sess->seek_ms;
            if (cur_pos_ms > 0) {
              SeekReaderMs(reader.Get(), cur_pos_ms);
            }

            bool eof = false;
            bool was_paused = false;
            auto last_tick = std::chrono::steady_clock::now();

            while (true) {
              bool should_stop = false;
              bool is_paused = false;
              bool do_seek = false;
              int64_t new_seek = 0;
              double new_speed = 1.0;
              bool do_speed = false;
              {
                std::unique_lock<std::mutex> lock(sess->mu);
                if (sess->stop_requested) {
                  should_stop = true;
                } else {
                  is_paused = sess->paused;
                  if (sess->seek_pending) {
                    do_seek = true;
                    new_seek = sess->seek_ms;
                    sess->seek_pending = false;
                  }
                  if (sess->speed_pending) {
                    do_speed = true;
                    new_speed = sess->speed;
                    sess->speed_pending = false;
                  }
                }
              }
              if (should_stop) break;

              if (do_seek) {
                wave.ResetBuffers();
                sonic.Reset();
                SeekReaderMs(reader.Get(), new_seek);
                cur_pos_ms = new_seek;
                eof = false;
                PostVoiceEvent("position", flutter::EncodableValue(cur_pos_ms));
              }
              if (do_speed) {
                sonic.SetSpeed(static_cast<float>(new_speed));
              }
              if (is_paused != was_paused) {
                was_paused = is_paused;
                if (is_paused) {
                  wave.Pause();
                } else {
                  wave.Resume();
                }
                PostVoiceEvent("state", flutter::EncodableValue(!is_paused));
              }
              if (is_paused) {
                std::unique_lock<std::mutex> lock(sess->mu);
                sess->cv.wait_for(lock, std::chrono::milliseconds(50), [&]() {
                  return sess->stop_requested || !sess->paused ||
                         sess->seek_pending || sess->speed_pending;
                });
                continue;
              }

              while (!eof && sonic.Available() < kWaveChunkFrames * 2) {
                DWORD flags = 0;
                LONGLONG ts = 0;
                ComPtr<IMFSample> sample;
                const HRESULT hr = reader->ReadSample(
                    static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM), 0,
                    nullptr, &flags, &ts, &sample);
                if (FAILED(hr) || (flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
                  eof = true;
                  sonic.Flush();
                  break;
                }
                if (sample) {
                  if (ts >= 0) {
                    cur_pos_ms = static_cast<int64_t>(ts / 10000LL);
                  }
                  ComPtr<IMFMediaBuffer> buf;
                  if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buf))) {
                    BYTE* data = nullptr;
                    DWORD bytes = 0;
                    if (SUCCEEDED(buf->Lock(&data, nullptr, &bytes)) &&
                        data != nullptr && bytes > 0) {
                      const int frames =
                          static_cast<int>(bytes /
                                           static_cast<DWORD>(sess->channels * 2));
                      if (frames > 0) {
                        sonic.WriteShort(
                            reinterpret_cast<const int16_t*>(data), frames);
                      }
                      buf->Unlock();
                    }
                  }
                }
              }

              bool wrote_any = false;
              wave.DrainSonic(&sonic, 1.0, &wrote_any);

              const auto now = std::chrono::steady_clock::now();
              if (now - last_tick >= std::chrono::milliseconds(100)) {
                last_tick = now;
                PostVoiceEvent("position", flutter::EncodableValue(cur_pos_ms));
              }

              if (eof && sonic.Available() <= 0 && !wave.HasPendingPlayback()) {
                PostVoiceEvent("state", flutter::EncodableValue(false));
                PostVoiceEvent("complete", flutter::EncodableValue());
                break;
              }

              if (!wrote_any && wave.event_handle() != nullptr) {
                ::WaitForSingleObject(wave.event_handle(), 25);
              }
            }

            wave.Close();
            reader.Reset();
            ::CoUninitialize();
          });

          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (m == "pause") {
          if (voice_) {
            {
              std::lock_guard<std::mutex> lock(voice_->mu);
              voice_->paused = true;
            }
            voice_->cv.notify_all();
          }
          result->Success();
          return;
        }
        if (m == "resume") {
          if (voice_) {
            {
              std::lock_guard<std::mutex> lock(voice_->mu);
              voice_->paused = false;
            }
            voice_->cv.notify_all();
          }
          result->Success();
          return;
        }
        if (m == "seek") {
          if (voice_) {
            const int64_t pos = std::max<int64_t>(0, ReadIntArg(args, "positionMs", 0));
            {
              std::lock_guard<std::mutex> lock(voice_->mu);
              voice_->seek_ms = pos;
              voice_->seek_pending = true;
            }
            voice_->cv.notify_all();
          }
          result->Success();
          return;
        }
        if (m == "setSpeed") {
          const double sp = ClampSpeed(ReadDoubleArg(args, "speed", 1.0));
          if (voice_) {
            {
              std::lock_guard<std::mutex> lock(voice_->mu);
              voice_->speed = sp;
              voice_->speed_pending = true;
            }
            voice_->cv.notify_all();
          }
          result->Success();
          return;
        }
        if (m == "stop") {
          StopVoice();
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  video_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "burrow/media_player",
          &flutter::StandardMethodCodec::GetInstance());
  video_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& m = call.method_name();
        const flutter::EncodableValue* args = call.arguments();

        if (m == "create") {
          const std::wstring wpath = Utf8ToWide(ReadStringArg(args, "path"));
          if (!FileExistsW(wpath)) {
            result->Error("missing", "file not found");
            return;
          }
          if (!mf_started_) {
            result->Error("unsupported", "media foundation unavailable");
            return;
          }

          ComPtr<IMFAttributes> attrs;
          MFCreateAttributes(&attrs, 1);
          if (attrs) {
            attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
          }
          ComPtr<IMFSourceReader> vreader;
          if (FAILED(MFCreateSourceReaderFromURL(wpath.c_str(), attrs.Get(),
                                                 &vreader))) {
            result->Error("unsupported", "cannot open video");
            return;
          }

          ComPtr<IMFMediaType> rgb_type;
          MFCreateMediaType(&rgb_type);
          rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
          rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
          if (FAILED(vreader->SetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  nullptr, rgb_type.Get()))) {
            result->Error("unsupported", "video stream unavailable");
            return;
          }

          ComPtr<IMFMediaType> actual_vtype;
          UINT32 vw = 0;
          UINT32 vh = 0;
          if (SUCCEEDED(vreader->GetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  &actual_vtype))) {
            MFGetAttributeSize(actual_vtype.Get(), MF_MT_FRAME_SIZE, &vw, &vh);
          }
          const int64_t dur_ms = ReadSourceDurationMs(vreader.Get());

          auto sess = std::make_shared<VideoSession>();
          sess->id = next_video_id_++;
          sess->path = wpath;
          sess->width.store(static_cast<int>(vw));
          sess->height.store(static_cast<int>(vh));
          sess->duration_ms = dur_ms;
          sess->looping = ReadBoolArg(args, "looping", false);
          sess->volume = ReadBoolArg(args, "muted", false) ? 0.0 : 1.0;
          sess->speed = ClampSpeed(ReadDoubleArg(args, "speed", 1.0));

          // Проверяем наличие аудиопотока.
          ComPtr<IMFSourceReader> areader;
          if (SUCCEEDED(MFCreateSourceReaderFromURL(wpath.c_str(), nullptr,
                                                    &areader)) &&
              ConfigurePcmAudioReader(areader.Get(), &sess->sample_rate,
                                      &sess->channels)) {
            sess->has_audio = true;
          }
          areader.Reset();

          std::shared_ptr<WinFrameStore> store = sess->frame_store;
          sess->texture = std::make_shared<flutter::TextureVariant>(
              flutter::PixelBufferTexture(
                  [store](size_t width, size_t height)
                      -> const FlutterDesktopPixelBuffer* {
                    std::lock_guard<std::mutex> lock(store->mu);
                    if (store->dirty) {
                      store->front.swap(store->staging);
                      store->front_w = store->staging_w;
                      store->front_h = store->staging_h;
                      store->dirty = false;
                    }
                    if (store->front.empty() || store->front_w == 0 ||
                        store->front_h == 0) {
                      return nullptr;
                    }
                    store->pixel_buf.buffer = store->front.data();
                    store->pixel_buf.width = store->front_w;
                    store->pixel_buf.height = store->front_h;
                    store->pixel_buf.release_callback = nullptr;
                    store->pixel_buf.release_context = nullptr;
                    return &store->pixel_buf;
                  }));
          sess->texture_id =
              texture_registrar_->RegisterTexture(sess->texture.get());
          videos_[sess->id] = sess;

          // Сразу декодируем первый кадр для обложки/размеров и запускаем рабочий поток.
          vreader.Reset();
          sess->worker = std::thread([this, sess]() {
            ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);

            ComPtr<IMFAttributes> a;
            MFCreateAttributes(&a, 1);
            if (a) a->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);

            ComPtr<IMFSourceReader> vr;
            if (FAILED(MFCreateSourceReaderFromURL(sess->path.c_str(), a.Get(),
                                                   &vr))) {
              PostVideoState(sess, "video decode failed");
              ::CoUninitialize();
              return;
            }
            ComPtr<IMFMediaType> rtype;
            MFCreateMediaType(&rtype);
            rtype->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
            rtype->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
            vr->SetCurrentMediaType(
                static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                nullptr, rtype.Get());

            ComPtr<IMFSourceReader> ar;
            WaveOutRing wave;
            bool audio_ok = false;
            if (sess->has_audio &&
                SUCCEEDED(MFCreateSourceReaderFromURL(sess->path.c_str(),
                                                      nullptr, &ar)) &&
                ConfigurePcmAudioReader(ar.Get(), &sess->sample_rate,
                                        &sess->channels) &&
                wave.Open(sess->sample_rate, sess->channels)) {
              audio_ok = true;
            }

            SonicStream sonic(sess->sample_rate, sess->channels);
            sonic.SetSpeed(static_cast<float>(sess->speed));

            auto decode_one_video = [&](int64_t* out_pts_ms,
                                        bool* out_eof) -> bool {
              while (true) {
                DWORD flags = 0;
                LONGLONG ts = 0;
                ComPtr<IMFSample> sample;
                const HRESULT hr = vr->ReadSample(
                    static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                    0, nullptr, &flags, &ts, &sample);
                if (FAILED(hr) || (flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
                  *out_eof = true;
                  return false;
                }
                if (!sample) continue;

                ComPtr<IMFMediaType> cur_t;
                UINT32 w = static_cast<UINT32>(sess->width.load());
                UINT32 h = static_cast<UINT32>(sess->height.load());
                INT32 stride = static_cast<INT32>(w * 4u);
                if (SUCCEEDED(vr->GetCurrentMediaType(
                        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                        &cur_t))) {
                  MFGetAttributeSize(cur_t.Get(), MF_MT_FRAME_SIZE, &w, &h);
                  UINT32 us = 0;
                  if (SUCCEEDED(cur_t->GetUINT32(MF_MT_DEFAULT_STRIDE, &us))) {
                    stride = static_cast<INT32>(us);
                  } else {
                    stride = static_cast<INT32>(w * 4u);
                  }
                }

                ComPtr<IMFMediaBuffer> buf;
                if (w > 0 && h > 0 &&
                    SUCCEEDED(sample->ConvertToContiguousBuffer(&buf))) {
                  BYTE* raw = nullptr;
                  DWORD len = 0;
                  if (SUCCEEDED(buf->Lock(&raw, nullptr, &len)) &&
                      raw != nullptr) {
                    const size_t row_bytes = static_cast<size_t>(w) * 4u;
                    const int32_t abs_stride =
                        stride < 0 ? -stride : stride;
                    if (abs_stride >= static_cast<int32_t>(row_bytes) &&
                        static_cast<size_t>(len) >=
                            static_cast<size_t>(abs_stride) *
                                static_cast<size_t>(h)) {
                      {
                        std::lock_guard<std::mutex> lock(
                            sess->frame_store->mu);
                        sess->frame_store->staging.resize(
                            row_bytes * static_cast<size_t>(h));
                        for (UINT32 y = 0; y < h; ++y) {
                          const UINT32 src_y = stride < 0 ? (h - 1u - y) : y;
                          const BYTE* src_row =
                              raw + static_cast<size_t>(src_y) *
                                        static_cast<size_t>(abs_stride);
                          uint8_t* dst_row =
                              sess->frame_store->staging.data() +
                              static_cast<size_t>(y) * row_bytes;
                          for (UINT32 x = 0; x < w; ++x) {
                            dst_row[x * 4u + 0u] = src_row[x * 4u + 2u];
                            dst_row[x * 4u + 1u] = src_row[x * 4u + 1u];
                            dst_row[x * 4u + 2u] = src_row[x * 4u + 0u];
                            dst_row[x * 4u + 3u] = 255u;
                          }
                        }
                        sess->frame_store->staging_w = w;
                        sess->frame_store->staging_h = h;
                        sess->frame_store->dirty = true;
                      }
                      sess->width.store(static_cast<int>(w));
                      sess->height.store(static_cast<int>(h));
                      PostVideoFrame(sess->texture_id);
                    }
                    buf->Unlock();
                  }
                }
                *out_pts_ms = ts >= 0 ? static_cast<int64_t>(ts / 10000LL) : 0;
                *out_eof = false;
                return true;
              }
            };

            bool v_eof = false;
            bool a_eof = !audio_ok;
            int64_t next_v_pts = 0;
            bool have_initial = decode_one_video(&next_v_pts, &v_eof);
            if (have_initial) {
              PostVideoState(sess);
            }

            bool was_playing = false;
            auto clock_start = std::chrono::steady_clock::now();
            int64_t base_media_ms = 0;
            auto last_tick = clock_start;

            while (true) {
              bool should_stop = false;
              bool playing = false;
              bool do_seek = false;
              int64_t new_seek = 0;
              bool do_speed = false;
              double new_speed = 1.0;
              double volume = 1.0;
              bool looping = false;
              {
                std::unique_lock<std::mutex> lock(sess->mu);
                if (sess->stop_requested) {
                  should_stop = true;
                } else {
                  playing = sess->playing;
                  looping = sess->looping;
                  volume = sess->volume;
                  if (sess->seek_pending) {
                    do_seek = true;
                    new_seek = sess->seek_ms;
                    sess->seek_pending = false;
                  }
                  if (sess->speed_pending) {
                    do_speed = true;
                    new_speed = sess->speed;
                    sess->speed_pending = false;
                  }
                }
              }
              if (should_stop) break;

              if (do_seek) {
                if (audio_ok) {
                  wave.ResetBuffers();
                  sonic.Reset();
                  SeekReaderMs(ar.Get(), new_seek);
                  a_eof = false;
                }
                SeekReaderMs(vr.Get(), new_seek);
                v_eof = false;
                base_media_ms = new_seek;
                clock_start = std::chrono::steady_clock::now();
                {
                  std::lock_guard<std::mutex> lock(sess->mu);
                  sess->current_pos_ms = new_seek;
                  sess->completed = false;
                }
                decode_one_video(&next_v_pts, &v_eof);
                PostVideoState(sess);
              }
              if (do_speed) {
                const auto now = std::chrono::steady_clock::now();
                if (was_playing) {
                  const auto elapsed =
                      std::chrono::duration_cast<std::chrono::milliseconds>(
                          now - clock_start)
                          .count();
                  base_media_ms +=
                      static_cast<int64_t>(static_cast<double>(elapsed) *
                                           sonic.speed());
                  clock_start = now;
                }
                sonic.SetSpeed(static_cast<float>(new_speed));
              }
              if (playing != was_playing) {
                was_playing = playing;
                if (playing) {
                  clock_start = std::chrono::steady_clock::now();
                  if (audio_ok) wave.Resume();
                } else {
                  const auto now = std::chrono::steady_clock::now();
                  const auto elapsed =
                      std::chrono::duration_cast<std::chrono::milliseconds>(
                          now - clock_start)
                          .count();
                  base_media_ms +=
                      static_cast<int64_t>(static_cast<double>(elapsed) *
                                           sonic.speed());
                  if (audio_ok) wave.Pause();
                }
                PostVideoState(sess);
              }

              if (!playing) {
                std::unique_lock<std::mutex> lock(sess->mu);
                sess->cv.wait_for(lock, std::chrono::milliseconds(40), [&]() {
                  return sess->stop_requested || sess->playing ||
                         sess->seek_pending || sess->speed_pending;
                });
                continue;
              }

              const auto now = std::chrono::steady_clock::now();
              const auto wall_ms =
                  std::chrono::duration_cast<std::chrono::milliseconds>(
                      now - clock_start)
                      .count();
              const int64_t cur_media_ms =
                  base_media_ms +
                  static_cast<int64_t>(static_cast<double>(wall_ms) *
                                       sonic.speed());
              {
                std::lock_guard<std::mutex> lock(sess->mu);
                sess->current_pos_ms = cur_media_ms;
              }

              while (!v_eof && next_v_pts <= cur_media_ms) {
                decode_one_video(&next_v_pts, &v_eof);
              }

              if (audio_ok) {
                while (!a_eof && sonic.Available() < kWaveChunkFrames * 2) {
                  DWORD flags = 0;
                  LONGLONG ts = 0;
                  ComPtr<IMFSample> asample;
                  const HRESULT hr = ar->ReadSample(
                      static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                      0, nullptr, &flags, &ts, &asample);
                  if (FAILED(hr) ||
                      (flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
                    a_eof = true;
                    sonic.Flush();
                    break;
                  }
                  if (asample) {
                    ComPtr<IMFMediaBuffer> buf;
                    if (SUCCEEDED(asample->ConvertToContiguousBuffer(&buf))) {
                      BYTE* data = nullptr;
                      DWORD bytes = 0;
                      if (SUCCEEDED(buf->Lock(&data, nullptr, &bytes)) &&
                          data != nullptr && bytes > 0) {
                        const int frames = static_cast<int>(
                            bytes / static_cast<DWORD>(sess->channels * 2));
                        if (frames > 0) {
                          sonic.WriteShort(
                              reinterpret_cast<const int16_t*>(data), frames);
                        }
                        buf->Unlock();
                      }
                    }
                  }
                }
                bool wrote = false;
                wave.DrainSonic(&sonic, volume, &wrote);
              }

              if (now - last_tick >= std::chrono::milliseconds(100)) {
                last_tick = now;
                PostVideoState(sess);
              }

              const bool audio_done =
                  !audio_ok ||
                  (a_eof && sonic.Available() <= 0 &&
                   !wave.HasPendingPlayback());
              if (v_eof && audio_done) {
                if (looping) {
                  if (audio_ok) {
                    wave.ResetBuffers();
                    sonic.Reset();
                    SeekReaderMs(ar.Get(), 0);
                    a_eof = false;
                  }
                  SeekReaderMs(vr.Get(), 0);
                  v_eof = false;
                  base_media_ms = 0;
                  clock_start = std::chrono::steady_clock::now();
                  {
                    std::lock_guard<std::mutex> lock(sess->mu);
                    sess->current_pos_ms = 0;
                    sess->completed = false;
                  }
                  decode_one_video(&next_v_pts, &v_eof);
                  PostVideoState(sess);
                } else {
                  {
                    std::lock_guard<std::mutex> lock(sess->mu);
                    sess->playing = false;
                    sess->completed = true;
                  }
                  was_playing = false;
                  PostVideoState(sess);
                }
              }

              ::Sleep(12);
            }

            wave.Close();
            ar.Reset();
            vr.Reset();
            ::CoUninitialize();
          });

          flutter::EncodableMap map;
          map[flutter::EncodableValue("id")] = flutter::EncodableValue(sess->id);
          map[flutter::EncodableValue("textureId")] =
              flutter::EncodableValue(sess->texture_id);
          map[flutter::EncodableValue("width")] =
              flutter::EncodableValue(sess->width.load());
          map[flutter::EncodableValue("height")] =
              flutter::EncodableValue(sess->height.load());
          map[flutter::EncodableValue("durationMs")] =
              flutter::EncodableValue(sess->duration_ms);
          result->Success(flutter::EncodableValue(map));
          return;
        }

        const int64_t id = ReadIntArg(args, "id", 0);
        auto it = videos_.find(id);
        if (it == videos_.end()) {
          result->Success();
          return;
        }
        std::shared_ptr<VideoSession> v = it->second;

        if (m == "play") {
          {
            std::lock_guard<std::mutex> lock(v->mu);
            if (v->completed) {
              v->seek_ms = 0;
              v->seek_pending = true;
              v->completed = false;
            }
            v->playing = true;
          }
          v->cv.notify_all();
        } else if (m == "pause") {
          {
            std::lock_guard<std::mutex> lock(v->mu);
            v->playing = false;
          }
          v->cv.notify_all();
        } else if (m == "seek") {
          const int64_t pos = std::max<int64_t>(0, ReadIntArg(args, "positionMs", 0));
          {
            std::lock_guard<std::mutex> lock(v->mu);
            v->seek_ms = pos;
            v->seek_pending = true;
          }
          v->cv.notify_all();
        } else if (m == "setSpeed") {
          const double sp = ClampSpeed(ReadDoubleArg(args, "speed", 1.0));
          {
            std::lock_guard<std::mutex> lock(v->mu);
            v->speed = sp;
            v->speed_pending = true;
          }
          v->cv.notify_all();
        } else if (m == "setVolume") {
          const double vol =
              std::max(0.0, std::min(1.0, ReadDoubleArg(args, "volume", 1.0)));
          std::lock_guard<std::mutex> lock(v->mu);
          v->volume = vol;
        } else if (m == "setLooping") {
          const bool lp = ReadBoolArg(args, "looping", false);
          std::lock_guard<std::mutex> lock(v->mu);
          v->looping = lp;
        } else if (m == "dispose") {
          videos_.erase(it);
          {
            std::lock_guard<std::mutex> lock(v->mu);
            v->stop_requested = true;
          }
          v->cv.notify_all();
          if (v->worker.joinable()) v->worker.join();
          auto tex = std::move(v->texture);
          if (v->texture_id != 0 && texture_registrar_ != nullptr) {
            texture_registrar_->UnregisterTexture(v->texture_id, [tex]() {});
          }
        } else {
          result->NotImplemented();
          return;
        }

        result->Success();
      });
}

MediaPlayerController::~MediaPlayerController() {
  StopVoice();
  for (auto it = videos_.begin(); it != videos_.end(); ++it) {
    auto& v = it->second;
    {
      std::lock_guard<std::mutex> lock(v->mu);
      v->stop_requested = true;
    }
    v->cv.notify_all();
    if (v->worker.joinable()) v->worker.join();
    auto tex = std::move(v->texture);
    if (v->texture_id != 0 && texture_registrar_ != nullptr) {
      texture_registrar_->UnregisterTexture(v->texture_id, [tex]() {});
    }
  }
  videos_.clear();

  if (voice_channel_) {
    voice_channel_->SetMethodCallHandler(nullptr);
    voice_channel_.reset();
  }
  if (video_channel_) {
    video_channel_->SetMethodCallHandler(nullptr);
    video_channel_.reset();
  }
  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }
}

void MediaPlayerController::StopVoice() {
  auto v = voice_;
  voice_.reset();
  if (!v) return;
  {
    std::lock_guard<std::mutex> lock(v->mu);
    v->stop_requested = true;
  }
  v->cv.notify_all();
  if (v->worker.joinable()) v->worker.join();
}

void MediaPlayerController::PostVoiceEvent(const char* method,
                                           flutter::EncodableValue arg) {
  {
    std::lock_guard<std::mutex> lock(events_mu_);
    PendingEvent ev;
    ev.is_video = false;
    ev.method = method;
    ev.arg = std::move(arg);
    events_.push_back(std::move(ev));
  }
  if (hwnd_ != nullptr) ::PostMessageW(hwnd_, kMediaCallbackMsg, 0, 0);
}

void MediaPlayerController::PostVideoState(const std::shared_ptr<VideoSession>& v,
                                           const char* error_msg) {
  if (!v) return;
  int64_t pos_ms = 0;
  bool playing = false;
  bool completed = false;
  {
    std::lock_guard<std::mutex> lock(v->mu);
    pos_ms = v->current_pos_ms;
    playing = v->playing;
    completed = v->completed;
  }
  flutter::EncodableMap map;
  map[flutter::EncodableValue("id")] = flutter::EncodableValue(v->id);
  map[flutter::EncodableValue("playing")] = flutter::EncodableValue(playing);
  map[flutter::EncodableValue("positionMs")] = flutter::EncodableValue(pos_ms);
  map[flutter::EncodableValue("durationMs")] =
      flutter::EncodableValue(v->duration_ms);
  map[flutter::EncodableValue("width")] =
      flutter::EncodableValue(v->width.load());
  map[flutter::EncodableValue("height")] =
      flutter::EncodableValue(v->height.load());
  map[flutter::EncodableValue("completed")] = flutter::EncodableValue(completed);
  if (error_msg != nullptr) {
    map[flutter::EncodableValue("error")] =
        flutter::EncodableValue(std::string(error_msg));
  }
  {
    std::lock_guard<std::mutex> lock(events_mu_);
    PendingEvent ev;
    ev.is_video = true;
    ev.method = "state";
    ev.arg = flutter::EncodableValue(map);
    events_.push_back(std::move(ev));
  }
  if (hwnd_ != nullptr) ::PostMessageW(hwnd_, kMediaCallbackMsg, 0, 0);
}

void MediaPlayerController::PostVideoFrame(int64_t texture_id) {
  {
    std::lock_guard<std::mutex> lock(events_mu_);
    PendingEvent ev;
    ev.is_frame = true;
    ev.texture_id = texture_id;
    events_.push_back(std::move(ev));
  }
  if (hwnd_ != nullptr) ::PostMessageW(hwnd_, kMediaCallbackMsg, 0, 0);
}

void MediaPlayerController::DrainEvents() {
  std::deque<PendingEvent> batch;
  {
    std::lock_guard<std::mutex> lock(events_mu_);
    batch.swap(events_);
  }
  for (auto& ev : batch) {
    if (ev.is_frame) {
      if (texture_registrar_ != nullptr) {
        texture_registrar_->MarkTextureFrameAvailable(ev.texture_id);
      }
      continue;
    }
    auto val = ev.arg.IsNull()
                   ? nullptr
                   : std::make_unique<flutter::EncodableValue>(ev.arg);
    if (ev.is_video) {
      if (video_channel_) {
        video_channel_->InvokeMethod(ev.method, std::move(val));
      }
    } else {
      if (voice_channel_) {
        voice_channel_->InvokeMethod(ev.method, std::move(val));
      }
    }
  }
}

std::optional<LRESULT> MediaPlayerController::HandleMessage(HWND hwnd,
                                                            UINT message,
                                                            WPARAM wparam,
                                                            LPARAM lparam) {
  if (message == kMediaCallbackMsg) {
    DrainEvents();
    return 0;
  }
  return std::nullopt;
}
