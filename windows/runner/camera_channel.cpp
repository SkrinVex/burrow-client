#include "camera_channel.h"
#include "app_messages.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfobjects.h>
#include <mfreadwrite.h>
#include <mmdeviceapi.h>
#include <objbase.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <thread>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;

struct CoInitGuard {
  HRESULT hr;
  explicit CoInitGuard(DWORD flags = COINIT_MULTITHREADED)
      : hr(::CoInitializeEx(nullptr, flags)) {}
  ~CoInitGuard() {
    if (SUCCEEDED(hr)) ::CoUninitialize();
  }
  CoInitGuard(const CoInitGuard&) = delete;
  CoInitGuard& operator=(const CoInitGuard&) = delete;
};

std::string WideToUtf8(const WCHAR* wide) {
  if (wide == nullptr || wide[0] == L'\0') return std::string();
  const int needed = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0,
                                           nullptr, nullptr);
  if (needed <= 1) return std::string();
  std::string out(static_cast<size_t>(needed - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), needed, nullptr,
                        nullptr);
  return out;
}

std::string ReadStringArg(const flutter::EncodableValue* args,
                          const char* key) {
  if (args == nullptr) return std::string();
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) return std::string();
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return std::string();
  if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  return std::string();
}

std::wstring MakeTempPathW(const wchar_t* prefix, const wchar_t* ext) {
  wchar_t dir[MAX_PATH] = {};
  const DWORD len = ::GetTempPathW(MAX_PATH, dir);
  std::wstring base(len > 0 && len < MAX_PATH ? dir : L".\\");
  const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                      std::chrono::system_clock::now().time_since_epoch())
                      .count();
  wchar_t name[128] = {};
  swprintf_s(name, L"%ls-%lld%ls", prefix, static_cast<long long>(ms), ext);
  return base + name;
}

struct CamDeviceInfo {
  std::wstring symlink;
  std::string id;
  std::string label;
};

std::vector<CamDeviceInfo> EnumVideoCameras() {
  std::vector<CamDeviceInfo> out;
  ComPtr<IMFAttributes> attrs;
  if (FAILED(MFCreateAttributes(&attrs, 1))) return out;
  if (FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                            MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
    return out;
  }
  IMFActivate** devs = nullptr;
  UINT32 count = 0;
  if (FAILED(MFEnumDeviceSources(attrs.Get(), &devs, &count))) return out;

  for (UINT32 i = 0; i < count; ++i) {
    if (devs[i] == nullptr) continue;
    WCHAR* sym = nullptr;
    UINT32 sym_len = 0;
    WCHAR* fname = nullptr;
    UINT32 fname_len = 0;
    devs[i]->GetAllocatedString(
        MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK, &sym,
        &sym_len);
    devs[i]->GetAllocatedString(MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &fname,
                                &fname_len);
    CamDeviceInfo info;
    if (sym != nullptr) {
      info.symlink = sym;
      info.id = WideToUtf8(sym);
      ::CoTaskMemFree(sym);
    } else {
      info.id = std::to_string(i);
    }
    if (fname != nullptr) {
      info.label = WideToUtf8(fname);
      ::CoTaskMemFree(fname);
    }
    if (info.label.empty()) info.label = "Камера";
    out.push_back(std::move(info));
    devs[i]->Release();
  }
  if (devs != nullptr) ::CoTaskMemFree(devs);
  return out;
}

bool CreateVideoSourceBySymlink(const std::wstring& sym,
                                ComPtr<IMFMediaSource>* out_src) {
  ComPtr<IMFAttributes> attrs;
  if (FAILED(MFCreateAttributes(&attrs, 2))) return false;
  if (FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                            MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
    return false;
  }
  if (!sym.empty()) {
    if (FAILED(attrs->SetString(
            MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK,
            sym.c_str()))) {
      return false;
    }
  }
  return SUCCEEDED(MFCreateDeviceSource(attrs.Get(), out_src->GetAddressOf()));
}

bool CreateDefaultAudioSource(ComPtr<IMFMediaSource>* out_src) {
  ComPtr<IMMDeviceEnumerator> enumerator;
  if (SUCCEEDED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                   CLSCTX_ALL, IID_PPV_ARGS(&enumerator))) &&
      enumerator) {
    ComPtr<IMMDevice> def_dev;
    if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eConsole,
                                                      &def_dev)) &&
        def_dev) {
      LPWSTR ep_id = nullptr;
      if (SUCCEEDED(def_dev->GetId(&ep_id)) && ep_id != nullptr) {
        ComPtr<IMFAttributes> ep_attrs;
        bool ok = false;
        if (SUCCEEDED(MFCreateAttributes(&ep_attrs, 2)) &&
            SUCCEEDED(ep_attrs->SetGUID(
                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_AUDCAP_GUID)) &&
            SUCCEEDED(ep_attrs->SetString(
                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_AUDCAP_ENDPOINT_ID,
                ep_id))) {
          ok = SUCCEEDED(
              MFCreateDeviceSource(ep_attrs.Get(), out_src->GetAddressOf()));
        }
        ::CoTaskMemFree(ep_id);
        if (ok && *out_src) {
          return true;
        }
      }
    }
  }

  ComPtr<IMFAttributes> attrs;
  if (FAILED(MFCreateAttributes(&attrs, 1))) return false;
  if (FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                            MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_AUDCAP_GUID))) {
    return false;
  }
  IMFActivate** devs = nullptr;
  UINT32 count = 0;
  if (FAILED(MFEnumDeviceSources(attrs.Get(), &devs, &count))) return false;
  bool ok = false;
  if (count > 0 && devs[0] != nullptr) {
    ok = SUCCEEDED(
        devs[0]->ActivateObject(IID_PPV_ARGS(out_src->GetAddressOf())));
  }
  for (UINT32 i = 0; i < count; ++i) {
    if (devs[i] != nullptr) devs[i]->Release();
  }
  if (devs != nullptr) ::CoTaskMemFree(devs);
  return ok;
}

struct WinCamFrameStore {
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

bool SaveRgbaJpegW(const std::vector<uint8_t>& rgba,
                   size_t w,
                   size_t h,
                   const std::wstring& path) {
  if (rgba.empty() || w == 0 || h == 0 ||
      rgba.size() < w * h * 4u) {
    return false;
  }
  std::vector<uint8_t> bgr(w * h * 3u);
  for (size_t i = 0; i < w * h; ++i) {
    bgr[i * 3u + 0u] = rgba[i * 4u + 2u];
    bgr[i * 3u + 1u] = rgba[i * 4u + 1u];
    bgr[i * 3u + 2u] = rgba[i * 4u + 0u];
  }

  ComPtr<IWICImagingFactory> wic;
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
    return false;
  }
  ComPtr<IWICStream> stream;
  if (FAILED(wic->CreateStream(&stream))) return false;
  if (FAILED(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE))) {
    return false;
  }
  ComPtr<IWICBitmapEncoder> encoder;
  if (FAILED(wic->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &encoder))) {
    return false;
  }
  if (FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
    return false;
  }
  ComPtr<IWICBitmapFrameEncode> frame;
  if (FAILED(encoder->CreateNewFrame(&frame, nullptr))) return false;
  if (FAILED(frame->Initialize(nullptr))) return false;
  const UINT uw = static_cast<UINT>(w);
  const UINT uh = static_cast<UINT>(h);
  if (FAILED(frame->SetSize(uw, uh))) return false;
  WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
  if (FAILED(frame->SetPixelFormat(&fmt))) return false;
  const UINT stride = uw * 3u;
  const UINT buf_size = static_cast<UINT>(bgr.size());
  if (FAILED(frame->WritePixels(uh, stride, buf_size, bgr.data()))) {
    return false;
  }
  if (FAILED(frame->Commit())) return false;
  if (FAILED(encoder->Commit())) return false;
  return true;
}

std::wstring ResolveCameraSymlink(const std::string& requested,
                                  const std::vector<CamDeviceInfo>& devs,
                                  std::string* out_id) {
  if (devs.empty()) return std::wstring();
  if (!requested.empty()) {
    for (const auto& d : devs) {
      if (d.id == requested) {
        *out_id = d.id;
        return d.symlink;
      }
    }
  }
  *out_id = devs.front().id;
  return devs.front().symlink;
}

}  // namespace

struct CameraController::Session {
  std::shared_ptr<WinCamFrameStore> frame_store =
      std::make_shared<WinCamFrameStore>();
  std::shared_ptr<flutter::TextureVariant> texture;
  int64_t texture_id = 0;

  std::string current_id;
  std::wstring current_sym;
  bool recording = false;
  std::wstring video_path;
  std::atomic<int> width{480};
  std::atomic<int> height{480};
  std::chrono::steady_clock::time_point started_at;

  std::atomic<bool> stop_requested{false};
  std::mutex writer_mu;
  ComPtr<IMFSinkWriter> sink_writer;
  DWORD video_stream_idx = 0;
  DWORD audio_stream_idx = 0;
  bool has_audio_stream = false;

  std::thread video_worker;
  std::thread audio_worker;
};

CameraController::CameraController(flutter::PluginRegistrarWindows* registrar,
                                   HWND hwnd)
    : hwnd_(hwnd), texture_registrar_(registrar->texture_registrar()) {
  if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_FULL))) {
    mf_started_ = true;
  }

  channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "burrow/camera",
          &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& m = call.method_name();
        const flutter::EncodableValue* args = call.arguments();
        const std::string req_cam = ReadStringArg(args, "camera");

        if (m == "listCameras") {
          const auto devs = EnumVideoCameras();
          flutter::EncodableList list;
          for (const auto& d : devs) {
            flutter::EncodableMap item;
            item[flutter::EncodableValue("id")] = flutter::EncodableValue(d.id);
            item[flutter::EncodableValue("label")] =
                flutter::EncodableValue(d.label);
            item[flutter::EncodableValue("facing")] =
                flutter::EncodableValue(std::string("front"));
            list.push_back(flutter::EncodableValue(item));
          }
          result->Success(flutter::EncodableValue(list));
          return;
        }

        if (m == "stopPreview" || m == "cancelVideoNote") {
          StopSession(true);
          result->Success();
          return;
        }

        if (m == "capturePhoto") {
          if (!session_) {
            result->Error("not_active", "Камера не запущена");
            return;
          }
          std::vector<uint8_t> rgba;
          size_t w = 0;
          size_t h = 0;
          {
            std::lock_guard<std::mutex> lock(session_->frame_store->mu);
            auto* s = session_->frame_store.get();
            if (!s->staging.empty() && s->staging_w > 0 && s->staging_h > 0) {
              rgba = s->staging;
              w = s->staging_w;
              h = s->staging_h;
            } else if (!s->front.empty() && s->front_w > 0 && s->front_h > 0) {
              rgba = s->front;
              w = s->front_w;
              h = s->front_h;
            }
          }
          if (rgba.empty() || w == 0 || h == 0) {
            result->Error("no_frame", "Кадр с камеры ещё не готов");
            return;
          }
          const std::wstring wpath = MakeTempPathW(L"burrow-photo", L".jpg");
          if (!SaveRgbaJpegW(rgba, w, h, wpath)) {
            result->Error("save_failed", "Не удалось сохранить фото");
            return;
          }
          flutter::EncodableMap map;
          map[flutter::EncodableValue("path")] =
              flutter::EncodableValue(WideToUtf8(wpath.c_str()));
          map[flutter::EncodableValue("width")] =
              flutter::EncodableValue(static_cast<int32_t>(w));
          map[flutter::EncodableValue("height")] =
              flutter::EncodableValue(static_cast<int32_t>(h));
          result->Success(flutter::EncodableValue(map));
          return;
        }

        if (m == "startPreview" || m == "startVideoNote" || m == "flipCamera") {
          if (!mf_started_) {
            result->Error("unsupported", "Media Foundation недоступен");
            return;
          }
          const auto devs = EnumVideoCameras();
          if (devs.empty()) {
            result->Error("no_camera", "Камера не найдена");
            return;
          }

          if (m == "flipCamera") {
            if (!session_ || devs.size() <= 1 || session_->recording) {
              flutter::EncodableMap map;
              map[flutter::EncodableValue("camera")] = flutter::EncodableValue(
                  session_ ? session_->current_id : devs.front().id);
              if (session_) {
                map[flutter::EncodableValue("textureId")] =
                    flutter::EncodableValue(session_->texture_id);
                map[flutter::EncodableValue("width")] =
                    flutter::EncodableValue(session_->width.load());
                map[flutter::EncodableValue("height")] =
                    flutter::EncodableValue(session_->height.load());
              }
              result->Success(flutter::EncodableValue(map));
              return;
            }
          }

          std::string chosen_id;
          std::wstring chosen_sym;
          if (m == "flipCamera" && session_) {
            size_t cur = 0;
            for (size_t i = 0; i < devs.size(); ++i) {
              if (devs[i].id == session_->current_id) {
                cur = i;
                break;
              }
            }
            const auto& next = devs[(cur + 1) % devs.size()];
            chosen_id = next.id;
            chosen_sym = next.symlink;
          } else {
            chosen_sym = ResolveCameraSymlink(req_cam, devs, &chosen_id);
          }

          const bool record = (m == "startVideoNote");
          StopSession(true);

          ComPtr<IMFMediaSource> vsrc;
          if (!CreateVideoSourceBySymlink(chosen_sym, &vsrc)) {
            result->Error("camera_error", "Не удалось открыть камеру");
            return;
          }
          ComPtr<IMFAttributes> rattrs;
          MFCreateAttributes(&rattrs, 1);
          if (rattrs) {
            rattrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
          }
          ComPtr<IMFSourceReader> vreader;
          if (FAILED(MFCreateSourceReaderFromMediaSource(
                  vsrc.Get(), rattrs.Get(), &vreader))) {
            result->Error("camera_error", "Не удалось запустить поток камеры");
            return;
          }
          ComPtr<IMFMediaType> rgb32;
          MFCreateMediaType(&rgb32);
          rgb32->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
          rgb32->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
          if (FAILED(vreader->SetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  nullptr, rgb32.Get()))) {
            result->Error("camera_error", "Формат видеокамеры не поддерживается");
            return;
          }
          ComPtr<IMFMediaType> cur_vtype;
          UINT32 vw = 480;
          UINT32 vh = 480;
          INT32 def_stride = 480 * 4;
          if (SUCCEEDED(vreader->GetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  &cur_vtype))) {
            MFGetAttributeSize(cur_vtype.Get(), MF_MT_FRAME_SIZE, &vw, &vh);
            UINT32 us = 0;
            if (SUCCEEDED(cur_vtype->GetUINT32(MF_MT_DEFAULT_STRIDE, &us))) {
              def_stride = static_cast<INT32>(us);
            } else {
              def_stride = static_cast<INT32>(vw * 4u);
            }
          }

          const UINT32 crop_side = (std::min)(vw, vh) & ~1u;
          const UINT32 out_w = (record && crop_side >= 2u) ? crop_side : vw;
          const UINT32 out_h = (record && crop_side >= 2u) ? crop_side : vh;
          const UINT32 x_off = out_w < vw ? (vw - out_w) / 2u : 0u;
          const UINT32 y_off = out_h < vh ? (vh - out_h) / 2u : 0u;

          auto sess = std::make_shared<Session>();
          sess->current_id = chosen_id;
          sess->current_sym = chosen_sym;
          sess->recording = record;
          sess->width.store(static_cast<int>(out_w));
          sess->height.store(static_cast<int>(out_h));
          sess->started_at = std::chrono::steady_clock::now();

          ComPtr<IMFSourceReader> areader;
          UINT32 audio_rate = 48000;
          UINT32 audio_channels = 1;
          UINT32 audio_block_align = 2;
          if (record) {
            sess->video_path = MakeTempPathW(L"burrow-vn", L".mp4");
            auto create_video_sink_writer = [&]() -> bool {
              sess->sink_writer.Reset();
              sess->has_audio_stream = false;
              sess->audio_stream_idx = 0;
              ::DeleteFileW(sess->video_path.c_str());

              ComPtr<IMFAttributes> sattrs;
              MFCreateAttributes(&sattrs, 1);
              if (sattrs) {
                sattrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS,
                                  TRUE);
              }
              if (FAILED(MFCreateSinkWriterFromURL(
                      sess->video_path.c_str(), nullptr, sattrs.Get(),
                      &sess->sink_writer))) {
                return false;
              }

              ComPtr<IMFMediaType> h264;
              MFCreateMediaType(&h264);
              h264->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
              h264->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
              h264->SetUINT32(MF_MT_AVG_BITRATE, 900000);
              h264->SetUINT32(MF_MT_INTERLACE_MODE,
                              MFVideoInterlace_Progressive);
              MFSetAttributeSize(h264.Get(), MF_MT_FRAME_SIZE, out_w, out_h);
              MFSetAttributeRatio(h264.Get(), MF_MT_FRAME_RATE, 30, 1);
              MFSetAttributeRatio(h264.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

              ComPtr<IMFMediaType> vin;
              MFCreateMediaType(&vin);
              vin->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
              vin->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
              vin->SetUINT32(MF_MT_INTERLACE_MODE,
                             MFVideoInterlace_Progressive);
              vin->SetUINT32(MF_MT_DEFAULT_STRIDE, out_w * 4u);
              MFSetAttributeSize(vin.Get(), MF_MT_FRAME_SIZE, out_w, out_h);
              MFSetAttributeRatio(vin.Get(), MF_MT_FRAME_RATE, 30, 1);
              MFSetAttributeRatio(vin.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

              if (FAILED(sess->sink_writer->AddStream(
                      h264.Get(), &sess->video_stream_idx)) ||
                  FAILED(sess->sink_writer->SetInputMediaType(
                      sess->video_stream_idx, vin.Get(), nullptr))) {
                sess->sink_writer.Reset();
                ::DeleteFileW(sess->video_path.c_str());
                return false;
              }
              return true;
            };

            if (!create_video_sink_writer()) {
              result->Error("record_failed", "Не удалось настроить видеокодек");
              return;
            }

            // Подключаем микрофон с параметрами как в голосовых (48 кГц, 128 кбит/с AAC).
            ComPtr<IMFMediaSource> asrc;
            UINT32 audio_bits = 16;
            if (CreateDefaultAudioSource(&asrc) &&
                SUCCEEDED(MFCreateSourceReaderFromMediaSource(
                    asrc.Get(), nullptr, &areader))) {
              ComPtr<IMFMediaType> apcm;
              bool pcm_ok = false;
              const UINT32 kRates[] = {48000u, 44100u};
              for (const UINT32 rate : kRates) {
                ComPtr<IMFMediaType> try_pcm;
                if (FAILED(MFCreateMediaType(&try_pcm))) continue;
                try_pcm->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
                try_pcm->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
                try_pcm->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
                try_pcm->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
                try_pcm->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 1);
                try_pcm->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 2);
                try_pcm->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate * 2u);
                try_pcm->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, TRUE);
                if (SUCCEEDED(areader->SetCurrentMediaType(
                        static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                        nullptr, try_pcm.Get()))) {
                  apcm = try_pcm;
                  audio_rate = rate;
                  pcm_ok = true;
                  break;
                }
              }
              if (pcm_ok) {
                ComPtr<IMFMediaType> actual_pcm;
                if (SUCCEEDED(areader->GetCurrentMediaType(
                        static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                        &actual_pcm)) &&
                    actual_pcm) {
                  UINT32 r = 0;
                  UINT32 ch = 0;
                  UINT32 bits = 0;
                  UINT32 ba = 0;
                  if (SUCCEEDED(actual_pcm->GetUINT32(
                          MF_MT_AUDIO_SAMPLES_PER_SECOND, &r)) &&
                      r > 0) {
                    audio_rate = r;
                  }
                  if (SUCCEEDED(actual_pcm->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS,
                                                      &ch)) &&
                      ch > 0) {
                    audio_channels = ch;
                  }
                  if (SUCCEEDED(actual_pcm->GetUINT32(
                          MF_MT_AUDIO_BITS_PER_SAMPLE, &bits)) &&
                      bits > 0) {
                    audio_bits = bits;
                  }
                  if (SUCCEEDED(actual_pcm->GetUINT32(
                          MF_MT_AUDIO_BLOCK_ALIGNMENT, &ba)) &&
                      ba > 0) {
                    audio_block_align = ba;
                  } else {
                    audio_block_align = audio_channels * (audio_bits / 8u);
                  }
                  apcm = actual_pcm;
                }
                if (audio_bits == 16u && audio_channels >= 1u &&
                    audio_channels <= 2u && audio_block_align > 0u) {
                  const UINT32 kBitrates[] = {16000u, 12000u};
                  for (const UINT32 avg_bytes : kBitrates) {
                    ComPtr<IMFMediaType> aac;
                    if (FAILED(MFCreateMediaType(&aac))) continue;
                    aac->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
                    aac->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
                    aac->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
                    aac->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, audio_rate);
                    aac->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, audio_channels);
                    aac->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, avg_bytes);
                    aac->SetUINT32(MF_MT_AAC_PAYLOAD_TYPE, 0);
                    aac->SetUINT32(MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION,
                                   0x29);
                    DWORD idx = 0;
                    if (FAILED(sess->sink_writer->AddStream(aac.Get(), &idx))) {
                      continue;
                    }
                    if (SUCCEEDED(sess->sink_writer->SetInputMediaType(
                            idx, apcm.Get(), nullptr))) {
                      sess->audio_stream_idx = idx;
                      sess->has_audio_stream = true;
                      break;
                    }
                    // Пересоздаём IMFSinkWriter без неполного аудиопотока.
                    if (!create_video_sink_writer()) {
                      result->Error("record_failed",
                                    "Не удалось настроить видеокодек");
                      return;
                    }
                  }
                }
              }
            }

            if (FAILED(sess->sink_writer->BeginWriting())) {
              sess->sink_writer.Reset();
              ::DeleteFileW(sess->video_path.c_str());
              result->Error("record_failed", "Не удалось начать запись видео");
              return;
            }
          }

          std::shared_ptr<WinCamFrameStore> store = sess->frame_store;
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
          session_ = sess;

          const bool rec_audio = sess->has_audio_stream;
          sess->video_worker = std::thread([this, sess, vreader, vw, vh,
                                            def_stride, out_w, out_h, x_off,
                                            y_off]() mutable {
            CoInitGuard co_init;
            LONGLONG first_ts = -1;
            const size_t row_bytes = static_cast<size_t>(out_w) * 4u;
            const size_t src_min_stride = static_cast<size_t>(vw) * 4u;
            const int32_t abs_stride =
                def_stride < 0 ? -def_stride : def_stride;

            while (!sess->stop_requested.load()) {
              DWORD flags = 0;
              LONGLONG ts = 0;
              ComPtr<IMFSample> sample;
              const HRESULT hr = vreader->ReadSample(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0,
                  nullptr, &flags, &ts, &sample);
              if (FAILED(hr) ||
                  (flags & (MF_SOURCE_READERF_ENDOFSTREAM |
                            MF_SOURCE_READERF_ERROR)) != 0) {
                break;
              }
              if ((flags & MF_SOURCE_READERF_STREAMTICK) != 0 || !sample) {
                ::Sleep(5);
                continue;
              }
              ComPtr<IMFMediaBuffer> buf;
              if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buf))) {
                BYTE* raw = nullptr;
                DWORD len = 0;
                if (SUCCEEDED(buf->Lock(&raw, nullptr, &len))) {
                  if (raw != nullptr &&
                      abs_stride >= static_cast<int32_t>(src_min_stride) &&
                      static_cast<size_t>(len) >=
                          static_cast<size_t>(abs_stride) *
                              static_cast<size_t>(vh)) {
                    {
                      std::lock_guard<std::mutex> lock(sess->frame_store->mu);
                      const bool mirror_frame = sess->recording;
                      sess->frame_store->staging.resize(
                          row_bytes * static_cast<size_t>(out_h));
                      for (UINT32 y = 0; y < out_h; ++y) {
                        const UINT32 ry = y + y_off;
                        const UINT32 src_y =
                            def_stride < 0 ? (vh - 1u - ry) : ry;
                        const BYTE* src_row =
                            raw +
                            static_cast<size_t>(src_y) *
                                static_cast<size_t>(abs_stride) +
                            static_cast<size_t>(x_off) * 4u;
                        uint8_t* dst_row =
                            sess->frame_store->staging.data() +
                            static_cast<size_t>(y) * row_bytes;
                        for (UINT32 x = 0; x < out_w; ++x) {
                          const UINT32 sx =
                              mirror_frame ? (out_w - 1u - x) : x;
                          dst_row[x * 4u + 0u] = src_row[sx * 4u + 2u];
                          dst_row[x * 4u + 1u] = src_row[sx * 4u + 1u];
                          dst_row[x * 4u + 2u] = src_row[sx * 4u + 0u];
                          dst_row[x * 4u + 3u] = 255u;
                        }
                      }
                      sess->frame_store->staging_w = out_w;
                      sess->frame_store->staging_h = out_h;
                      sess->frame_store->dirty = true;
                    }
                    PostFrame(sess->texture_id);

                    if (sess->recording && !sess->stop_requested.load()) {
                      if (first_ts < 0) first_ts = ts;
                      const LONGLONG rel = ts >= first_ts ? (ts - first_ts) : 0;
                      ComPtr<IMFSample> out_s;
                      ComPtr<IMFMediaBuffer> out_b;
                      const DWORD sz = static_cast<DWORD>(row_bytes * out_h);
                      if (SUCCEEDED(MFCreateSample(&out_s)) &&
                          SUCCEEDED(MFCreateMemoryBuffer(sz, &out_b))) {
                        BYTE* dst = nullptr;
                        if (SUCCEEDED(out_b->Lock(&dst, nullptr, nullptr))) {
                          for (UINT32 y = 0; y < out_h; ++y) {
                            const UINT32 ry = y + y_off;
                            const UINT32 src_y =
                                def_stride < 0 ? (vh - 1u - ry) : ry;
                            const BYTE* src_row =
                                raw +
                                static_cast<size_t>(src_y) *
                                    static_cast<size_t>(abs_stride) +
                                static_cast<size_t>(x_off) * 4u;
                            BYTE* dst_row =
                                dst + static_cast<size_t>(y) * row_bytes;
                            for (UINT32 x = 0; x < out_w; ++x) {
                              const UINT32 sx = out_w - 1u - x;
                              dst_row[x * 4u + 0u] = src_row[sx * 4u + 0u];
                              dst_row[x * 4u + 1u] = src_row[sx * 4u + 1u];
                              dst_row[x * 4u + 2u] = src_row[sx * 4u + 2u];
                              dst_row[x * 4u + 3u] = src_row[sx * 4u + 3u];
                            }
                          }
                          out_b->Unlock();
                          out_b->SetCurrentLength(sz);
                          out_s->AddBuffer(out_b.Get());
                          out_s->SetSampleTime(rel);
                          out_s->SetSampleDuration(333333LL);
                          std::lock_guard<std::mutex> wlock(sess->writer_mu);
                          if (sess->sink_writer) {
                            sess->sink_writer->WriteSample(
                                sess->video_stream_idx, out_s.Get());
                          }
                        }
                      }
                    }
                  }
                  buf->Unlock();
                }
              }
            }
            vreader.Reset();
          });

          if (rec_audio && areader && audio_rate > 0u && audio_channels > 0u &&
              audio_block_align > 0u) {
            sess->audio_worker = std::thread(
                [sess, areader, audio_rate, audio_block_align]() mutable {
                  CoInitGuard co_init;
                  ULONGLONG total_frames = 0;
                  const ULONGLONG bytes_per_frame =
                      static_cast<ULONGLONG>(audio_block_align);
                  while (!sess->stop_requested.load()) {
                    DWORD flags = 0;
                    ComPtr<IMFSample> sample;
                    const HRESULT hr = areader->ReadSample(
                        static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                        0, nullptr, &flags, nullptr, &sample);
                    if (FAILED(hr) ||
                        (flags & (MF_SOURCE_READERF_ENDOFSTREAM |
                                  MF_SOURCE_READERF_ERROR)) != 0) {
                      break;
                    }
                    if ((flags & MF_SOURCE_READERF_STREAMTICK) != 0 ||
                        !sample) {
                      ::Sleep(5);
                      continue;
                    }
                    DWORD total_len = 0;
                    if (FAILED(sample->GetTotalLength(&total_len)) ||
                        total_len == 0) {
                      continue;
                    }
                    const ULONGLONG frames =
                        static_cast<ULONGLONG>(total_len) / bytes_per_frame;
                    if (frames == 0ULL) continue;
                    const LONGLONG pts = static_cast<LONGLONG>(
                        (total_frames * 10000000ULL) /
                        static_cast<ULONGLONG>(audio_rate));
                    const LONGLONG dur = static_cast<LONGLONG>(
                        (frames * 10000000ULL) /
                        static_cast<ULONGLONG>(audio_rate));
                    total_frames += frames;
                    sample->SetSampleTime(pts);
                    sample->SetSampleDuration(dur);
                    std::lock_guard<std::mutex> wlock(sess->writer_mu);
                    if (sess->sink_writer) {
                      sess->sink_writer->WriteSample(sess->audio_stream_idx,
                                                     sample.Get());
                    }
                  }
                  areader.Reset();
                });
          }

          flutter::EncodableMap map;
          map[flutter::EncodableValue("textureId")] =
              flutter::EncodableValue(sess->texture_id);
          map[flutter::EncodableValue("width")] =
              flutter::EncodableValue(static_cast<int32_t>(out_w));
          map[flutter::EncodableValue("height")] =
              flutter::EncodableValue(static_cast<int32_t>(out_h));
          map[flutter::EncodableValue("camera")] =
              flutter::EncodableValue(chosen_id);
          if (record) {
            map[flutter::EncodableValue("mirrored")] =
                flutter::EncodableValue(false);
          }
          result->Success(flutter::EncodableValue(map));
          return;
        }

        if (m == "stopVideoNote") {
          auto sess = session_;
          if (!sess || !sess->recording || sess->video_path.empty()) {
            result->Error("not_recording", "Запись не активна");
            return;
          }
          std::vector<uint8_t> rgba;
          size_t w = 0;
          size_t h = 0;
          {
            std::lock_guard<std::mutex> lock(sess->frame_store->mu);
            auto* st = sess->frame_store.get();
            if (!st->staging.empty() && st->staging_w > 0 && st->staging_h > 0) {
              rgba = st->staging;
              w = st->staging_w;
              h = st->staging_h;
            } else if (!st->front.empty() && st->front_w > 0 &&
                       st->front_h > 0) {
              rgba = st->front;
              w = st->front_w;
              h = st->front_h;
            }
          }

          const std::wstring vpath = sess->video_path;
          const int64_t dur_ms = std::max<int64_t>(
              500, std::chrono::duration_cast<std::chrono::milliseconds>(
                       std::chrono::steady_clock::now() - sess->started_at)
                       .count());
          StopSession(false);

          std::wstring tpath;
          if (!rgba.empty() && w > 0 && h > 0) {
            std::wstring candidate = MakeTempPathW(L"burrow-vn-thumb", L".jpg");
            if (SaveRgbaJpegW(rgba, w, h, candidate)) {
              tpath = std::move(candidate);
            }
          }

          flutter::EncodableMap map;
          map[flutter::EncodableValue("videoPath")] =
              flutter::EncodableValue(WideToUtf8(vpath.c_str()));
          map[flutter::EncodableValue("thumbPath")] =
              flutter::EncodableValue(WideToUtf8(tpath.c_str()));
          map[flutter::EncodableValue("durationMs")] =
              flutter::EncodableValue(dur_ms);
          map[flutter::EncodableValue("width")] = flutter::EncodableValue(
              static_cast<int32_t>(w > 0 ? w : sess->width.load()));
          map[flutter::EncodableValue("height")] = flutter::EncodableValue(
              static_cast<int32_t>(h > 0 ? h : sess->height.load()));
          result->Success(flutter::EncodableValue(map));
          return;
        }

        result->NotImplemented();
      });
}

CameraController::~CameraController() {
  StopSession(true);
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }
}

void CameraController::StopSession(bool delete_video) {
  auto s = session_;
  session_.reset();
  if (!s) return;
  s->stop_requested.store(true);
  if (s->video_worker.joinable()) s->video_worker.join();
  if (s->audio_worker.joinable()) s->audio_worker.join();
  {
    std::lock_guard<std::mutex> wlock(s->writer_mu);
    if (s->sink_writer) {
      if (!delete_video) {
        s->sink_writer->Finalize();
      }
      s->sink_writer.Reset();
    }
  }
  if (delete_video && !s->video_path.empty()) {
    ::DeleteFileW(s->video_path.c_str());
  }
  auto tex = std::move(s->texture);
  if (s->texture_id != 0 && texture_registrar_ != nullptr) {
    texture_registrar_->UnregisterTexture(s->texture_id, [tex]() {});
  }
}

void CameraController::PostFrame(int64_t texture_id) {
  {
    std::lock_guard<std::mutex> lock(frames_mu_);
    pending_frames_.push_back(texture_id);
  }
  if (hwnd_ != nullptr) ::PostMessageW(hwnd_, kCameraCallbackMsg, 0, 0);
}

void CameraController::DrainFrames() {
  std::deque<int64_t> batch;
  {
    std::lock_guard<std::mutex> lock(frames_mu_);
    batch.swap(pending_frames_);
  }
  if (texture_registrar_ == nullptr) return;
  for (int64_t id : batch) {
    texture_registrar_->MarkTextureFrameAvailable(id);
  }
}

std::optional<LRESULT> CameraController::HandleMessage(HWND hwnd,
                                                       UINT message,
                                                       WPARAM wparam,
                                                       LPARAM lparam) {
  if (message == kCameraCallbackMsg) {
    DrainFrames();
    return 0;
  }
  return std::nullopt;
}
