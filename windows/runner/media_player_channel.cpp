#include "media_player_channel.h"
#include "app_messages.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfobjects.h>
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

bool HasFileExtensionW(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  const size_t base_start = slash == std::wstring::npos ? 0u : slash + 1u;
  const size_t dot = path.find_last_of(L'.');
  return dot != std::wstring::npos && dot > base_start &&
         dot + 1u < path.size();
}

bool SniffMediaHeader(const std::wstring& path,
                      const wchar_t** out_mime,
                      const wchar_t** out_name) {
  HANDLE hf = ::CreateFileW(path.c_str(), GENERIC_READ,
                            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                            nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (hf == INVALID_HANDLE_VALUE) return false;
  uint8_t buf[64] = {};
  DWORD n = 0;
  const BOOL ok = ::ReadFile(hf, buf, static_cast<DWORD>(sizeof(buf)), &n, nullptr);
  ::CloseHandle(hf);
  if (!ok || n < 4) return false;

  if (n >= 12 && std::memcmp(buf + 4, "ftyp", 4) == 0) {
    if (std::memcmp(buf + 8, "M4A ", 4) == 0) {
      *out_mime = L"audio/mp4";
      *out_name = L"media.m4a";
      return true;
    }
    if (std::memcmp(buf + 8, "qt  ", 4) == 0) {
      *out_mime = L"video/quicktime";
      *out_name = L"media.mov";
      return true;
    }
    *out_mime = L"video/mp4";
    *out_name = L"media.mp4";
    return true;
  }
  if (buf[0] == 0x1Au && buf[1] == 0x45u && buf[2] == 0xDFu && buf[3] == 0xA3u) {
    const std::string head(reinterpret_cast<const char*>(buf), n);
    if (head.find("webm") != std::string::npos) {
      *out_mime = L"video/webm";
      *out_name = L"media.webm";
    } else {
      *out_mime = L"video/x-matroska";
      *out_name = L"media.mkv";
    }
    return true;
  }
  if (std::memcmp(buf, "OggS", 4) == 0) {
    *out_mime = L"audio/ogg";
    *out_name = L"media.ogg";
    return true;
  }
  if (n >= 12 && std::memcmp(buf, "RIFF", 4) == 0 &&
      std::memcmp(buf + 8, "WAVE", 4) == 0) {
    *out_mime = L"audio/wav";
    *out_name = L"media.wav";
    return true;
  }
  if (std::memcmp(buf, "fLaC", 4) == 0) {
    *out_mime = L"audio/flac";
    *out_name = L"media.flac";
    return true;
  }
  if (std::memcmp(buf, "ID3", 3) == 0) {
    *out_mime = L"audio/mpeg";
    *out_name = L"media.mp3";
    return true;
  }
  if (buf[0] == 0xFFu && (buf[1] & 0xF6u) == 0xF0u) {
    *out_mime = L"audio/aac";
    *out_name = L"media.aac";
    return true;
  }
  if (buf[0] == 0xFFu && (buf[1] & 0xE0u) == 0xE0u && (buf[1] & 0x06u) != 0) {
    *out_mime = L"audio/mpeg";
    *out_name = L"media.mp3";
    return true;
  }
  return false;
}

HRESULT CreateSourceReaderForFile(const std::wstring& path,
                                  IMFAttributes* attrs,
                                  IMFSourceReader** out_reader) {
  auto open_sniffed = [&]() -> HRESULT {
    const wchar_t* mime = nullptr;
    const wchar_t* origin_name = nullptr;
    if (!SniffMediaHeader(path, &mime, &origin_name)) {
      return MF_E_UNSUPPORTED_BYTESTREAM_TYPE;
    }
    ComPtr<IMFByteStream> bs;
    const HRESULT hr = MFCreateFile(MF_ACCESSMODE_READ,
                                    MF_OPENMODE_FAIL_IF_NOT_EXIST,
                                    MF_FILEFLAGS_NONE, path.c_str(), &bs);
    if (FAILED(hr)) return hr;
    ComPtr<IMFAttributes> bs_attrs;
    if (SUCCEEDED(bs.As(&bs_attrs))) {
      bs_attrs->SetString(MF_BYTESTREAM_CONTENT_TYPE, mime);
      bs_attrs->SetString(MF_BYTESTREAM_ORIGIN_NAME, origin_name);
    }
    return MFCreateSourceReaderFromByteStream(bs.Get(), attrs, out_reader);
  };

  if (!HasFileExtensionW(path)) {
    const HRESULT hr = open_sniffed();
    if (SUCCEEDED(hr)) return hr;
  }
  const HRESULT url_hr =
      MFCreateSourceReaderFromURL(path.c_str(), attrs, out_reader);
  if (SUCCEEDED(url_hr)) return url_hr;
  if (HasFileExtensionW(path)) {
    const HRESULT sniff_hr = open_sniffed();
    if (SUCCEEDED(sniff_hr)) return sniff_hr;
  }
  return url_hr;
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

struct VideoFrameTransform {
  UINT32 rot = 0;
  UINT32 crop_x = 0;
  UINT32 crop_y = 0;
  UINT32 crop_w = 0;
  UINT32 crop_h = 0;
  UINT32 par_num = 1;
  UINT32 par_den = 1;
};

VideoFrameTransform ReadVideoTransform(IMFSourceReader* reader,
                                       UINT32 cur_w,
                                       UINT32 cur_h,
                                       IMFMediaType* cur_t) {
  VideoFrameTransform xf;
  xf.crop_w = cur_w;
  xf.crop_h = cur_h;
  if (reader == nullptr || cur_w == 0 || cur_h == 0) return xf;

  ComPtr<IMFMediaType> nat_t;
  UINT32 nat_w = cur_w;
  UINT32 nat_h = cur_h;
  if (SUCCEEDED(reader->GetNativeMediaType(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0,
          &nat_t)) &&
      nat_t) {
    MFGetAttributeSize(nat_t.Get(), MF_MT_FRAME_SIZE, &nat_w, &nat_h);
  }

  UINT32 c_rot = 0;
  const HRESULT hr_c =
      cur_t ? cur_t->GetUINT32(MF_MT_VIDEO_ROTATION, &c_rot) : E_FAIL;
  UINT32 n_rot = 0;
  const HRESULT hr_n =
      nat_t ? nat_t->GetUINT32(MF_MT_VIDEO_ROTATION, &n_rot) : E_FAIL;
  if (SUCCEEDED(hr_c) && (c_rot == 90u || c_rot == 180u || c_rot == 270u)) {
    xf.rot = c_rot;
  } else if (FAILED(hr_c) && SUCCEEDED(hr_n)) {
    if ((n_rot == 90u || n_rot == 270u) && cur_w == nat_w && cur_h == nat_h) {
      xf.rot = n_rot;
    } else if (n_rot == 180u) {
      xf.rot = 180u;
    }
  }

  MFVideoArea area = {};
  UINT32 area_sz = 0;
  bool has_ap =
      cur_t &&
      SUCCEEDED(cur_t->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE,
                               reinterpret_cast<UINT8*>(&area), sizeof(area),
                               &area_sz)) &&
      area_sz == sizeof(area);
  if (!has_ap && nat_t && cur_w == nat_w && cur_h == nat_h) {
    has_ap =
        SUCCEEDED(nat_t->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE,
                                 reinterpret_cast<UINT8*>(&area), sizeof(area),
                                 &area_sz)) &&
        area_sz == sizeof(area);
  }
  if (has_ap && area.OffsetX.value >= 0 && area.OffsetY.value >= 0 &&
      area.Area.cx > 0 && area.Area.cy > 0 &&
      static_cast<UINT32>(area.OffsetX.value) +
              static_cast<UINT32>(area.Area.cx) <=
          cur_w &&
      static_cast<UINT32>(area.OffsetY.value) +
              static_cast<UINT32>(area.Area.cy) <=
          cur_h) {
    xf.crop_x = static_cast<UINT32>(area.OffsetX.value);
    xf.crop_y = static_cast<UINT32>(area.OffsetY.value);
    xf.crop_w = static_cast<UINT32>(area.Area.cx);
    xf.crop_h = static_cast<UINT32>(area.Area.cy);
  }

  UINT32 pn = 1;
  UINT32 pd = 1;
  if (!(cur_t &&
        SUCCEEDED(MFGetAttributeRatio(cur_t, MF_MT_PIXEL_ASPECT_RATIO, &pn,
                                      &pd)) &&
        pn > 0 && pd > 0)) {
    if (!(nat_t &&
          SUCCEEDED(MFGetAttributeRatio(nat_t.Get(), MF_MT_PIXEL_ASPECT_RATIO,
                                        &pn, &pd)) &&
          pn > 0 && pd > 0)) {
      pn = 1;
      pd = 1;
    }
  }
  xf.par_num = pn;
  xf.par_den = pd;
  return xf;
}

void ComputeTransformedDims(const VideoFrameTransform& xf,
                            UINT32* out_w,
                            UINT32* out_h) {
  const bool swap90 = (xf.rot == 90u || xf.rot == 270u);
  const UINT32 rot_w = (std::min)(UINT32{8192u},
      (std::max)(UINT32{1u}, swap90 ? xf.crop_h : xf.crop_w));
  const UINT32 rot_h = (std::min)(UINT32{8192u},
      (std::max)(UINT32{1u}, swap90 ? xf.crop_w : xf.crop_h));
  UINT32 disp_w = rot_w;
  UINT32 disp_h = rot_h;
  if (xf.par_num > 0u && xf.par_den > 0u && xf.par_num != xf.par_den) {
    const double raw_par =
        static_cast<double>(xf.par_num) / static_cast<double>(xf.par_den);
    const double par = (std::min)(4.0, (std::max)(0.25, raw_par));
    if (swap90) {
      const UINT32 scaled_h = static_cast<UINT32>(
          std::llround(static_cast<double>(rot_h) * par));
      disp_h = (std::min)(UINT32{8192u}, (std::max)(UINT32{1u}, scaled_h));
    } else {
      const UINT32 scaled_w = static_cast<UINT32>(
          std::llround(static_cast<double>(rot_w) * par));
      disp_w = (std::min)(UINT32{8192u}, (std::max)(UINT32{1u}, scaled_w));
    }
  }
  *out_w = disp_w;
  *out_h = disp_h;
}

bool CopyTransformRgb32ToRgba(const BYTE* raw,
                              DWORD raw_bytes,
                              INT32 raw_stride,
                              UINT32 cur_w,
                              UINT32 cur_h,
                              const VideoFrameTransform& xf,
                              std::vector<uint8_t>* out_staging,
                              size_t* out_w,
                              size_t* out_h) {
  if (raw == nullptr || cur_w == 0 || cur_h == 0 || cur_w > 8192u ||
      cur_h > 8192u || xf.crop_w == 0 || xf.crop_h == 0) {
    return false;
  }
  const int32_t abs_stride = raw_stride < 0 ? -raw_stride : raw_stride;
  if (abs_stride < static_cast<int32_t>(cur_w * 4u) ||
      static_cast<size_t>(raw_bytes) <
          static_cast<size_t>(abs_stride) * static_cast<size_t>(cur_h)) {
    return false;
  }

  const bool swap90 = (xf.rot == 90u || xf.rot == 270u);
  const UINT32 rot_w = swap90 ? xf.crop_h : xf.crop_w;
  const UINT32 rot_h = swap90 ? xf.crop_w : xf.crop_h;
  UINT32 disp_w = rot_w;
  UINT32 disp_h = rot_h;
  ComputeTransformedDims(xf, &disp_w, &disp_h);

  const bool need_scale = (disp_w != rot_w || disp_h != rot_h);
  std::vector<uint8_t> rot_tmp;
  std::vector<uint8_t>& target = need_scale ? rot_tmp : *out_staging;
  target.resize(static_cast<size_t>(rot_w) * static_cast<size_t>(rot_h) * 4u);

  for (UINT32 dy = 0; dy < rot_h; ++dy) {
    for (UINT32 dx = 0; dx < rot_w; ++dx) {
      UINT32 rx = dx;
      UINT32 ry = dy;
      if (xf.rot == 90u) {
        rx = dy;
        ry = xf.crop_h - 1u - dx;
      } else if (xf.rot == 180u) {
        rx = xf.crop_w - 1u - dx;
        ry = xf.crop_h - 1u - dy;
      } else if (xf.rot == 270u) {
        rx = xf.crop_w - 1u - dy;
        ry = dx;
      }
      const UINT32 sx = xf.crop_x + rx;
      const UINT32 sy = xf.crop_y + ry;
      const UINT32 line_y = raw_stride < 0 ? (cur_h - 1u - sy) : sy;
      const BYTE* src = raw +
                        static_cast<size_t>(line_y) *
                            static_cast<size_t>(abs_stride) +
                        static_cast<size_t>(sx) * 4u;
      const size_t di =
          (static_cast<size_t>(dy) * static_cast<size_t>(rot_w) + dx) * 4u;
      target[di + 0u] = src[2];
      target[di + 1u] = src[1];
      target[di + 2u] = src[0];
      target[di + 3u] = 255u;
    }
  }

  if (need_scale) {
    out_staging->resize(static_cast<size_t>(disp_w) *
                        static_cast<size_t>(disp_h) * 4u);
    for (UINT32 y = 0; y < disp_h; ++y) {
      const UINT32 sy = (std::min)(
          rot_h - 1u, static_cast<UINT32>((static_cast<uint64_t>(y) * rot_h) /
                                          disp_h));
      const uint8_t* srow = rot_tmp.data() +
                            static_cast<size_t>(sy) *
                                static_cast<size_t>(rot_w) * 4u;
      uint8_t* drow = out_staging->data() +
                      static_cast<size_t>(y) * static_cast<size_t>(disp_w) * 4u;
      for (UINT32 x = 0; x < disp_w; ++x) {
        const UINT32 sx = (std::min)(
            rot_w - 1u, static_cast<UINT32>((static_cast<uint64_t>(x) * rot_w) /
                                            disp_w));
        std::memcpy(drow + static_cast<size_t>(x) * 4u,
                    srow + static_cast<size_t>(sx) * 4u, 4u);
      }
    }
  }

  *out_w = static_cast<size_t>(disp_w);
  *out_h = static_cast<size_t>(disp_h);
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
      } else {
        slot.hdr.dwFlags = WHDR_DONE;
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
              FAILED(CreateSourceReaderForFile(wpath, nullptr, &probe)) ||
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
            CoInitGuard co_init;
            ComPtr<IMFSourceReader> reader;
            WaveOutRing wave;
            bool ok = SUCCEEDED(CreateSourceReaderForFile(sess->path, nullptr,
                                                          &reader)) &&
                      ConfigurePcmAudioReader(reader.Get(), &sess->sample_rate,
                                              &sess->channels) &&
                      wave.Open(sess->sample_rate, sess->channels);
            if (!ok) {
              PostVoiceEvent("error",
                             flutter::EncodableValue("playback failed"));
              wave.Close();
              reader.Reset();
              return;
            }

            SonicStream sonic(sess->sample_rate, sess->channels);
            sonic.SetSpeed(static_cast<float>(sess->speed));
            int64_t played_base_ms = sess->seek_ms;
            int64_t cur_pos_ms = sess->seek_ms;
            double active_speed = sess->speed;
            if (cur_pos_ms > 0) {
              SeekReaderMs(reader.Get(), cur_pos_ms);
            }

            bool eof = false;
            bool read_error = false;
            bool was_paused = false;
            auto clock_start = std::chrono::steady_clock::now();
            auto last_tick = clock_start;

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
                played_base_ms = new_seek;
                cur_pos_ms = new_seek;
                clock_start = std::chrono::steady_clock::now();
                eof = false;
                PostVoiceEvent("position", flutter::EncodableValue(cur_pos_ms));
              }
              if (do_speed) {
                const auto spd_now = std::chrono::steady_clock::now();
                if (!was_paused) {
                  const auto el =
                      std::chrono::duration_cast<std::chrono::milliseconds>(
                          spd_now - clock_start)
                          .count();
                  played_base_ms += static_cast<int64_t>(
                      static_cast<double>(el) * active_speed);
                  clock_start = spd_now;
                }
                active_speed = new_speed;
                sonic.SetSpeed(static_cast<float>(new_speed));
              }
              if (is_paused != was_paused) {
                was_paused = is_paused;
                const auto st_now = std::chrono::steady_clock::now();
                if (is_paused) {
                  const auto el =
                      std::chrono::duration_cast<std::chrono::milliseconds>(
                          st_now - clock_start)
                          .count();
                  played_base_ms += static_cast<int64_t>(
                      static_cast<double>(el) * active_speed);
                  cur_pos_ms = sess->duration_ms > 0
                                   ? (std::min)(sess->duration_ms,
                                                played_base_ms)
                                   : played_base_ms;
                  wave.Pause();
                } else {
                  clock_start = st_now;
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
                if (FAILED(hr) || (flags & MF_SOURCE_READERF_ERROR) != 0) {
                  read_error = true;
                  break;
                }
                if ((flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
                  eof = true;
                  sonic.Flush();
                  break;
                }
                if (sample) {
                  ComPtr<IMFMediaBuffer> buf;
                  if (SUCCEEDED(sample->ConvertToContiguousBuffer(&buf))) {
                    BYTE* data = nullptr;
                    DWORD bytes = 0;
                    if (SUCCEEDED(buf->Lock(&data, nullptr, &bytes))) {
                      if (data != nullptr && bytes > 0) {
                        const int frames = static_cast<int>(
                            bytes / static_cast<DWORD>(sess->channels * 2));
                        if (frames > 0) {
                          sonic.WriteShort(
                              reinterpret_cast<const int16_t*>(data), frames);
                        }
                      }
                      buf->Unlock();
                    }
                  }
                }
              }
              if (read_error) {
                PostVoiceEvent("error",
                               flutter::EncodableValue("playback failed"));
                break;
              }

              bool wrote_any = false;
              wave.DrainSonic(&sonic, 1.0, &wrote_any);

              const auto now = std::chrono::steady_clock::now();
              const auto wall_ms =
                  std::chrono::duration_cast<std::chrono::milliseconds>(
                      now - clock_start)
                      .count();
              cur_pos_ms = played_base_ms +
                           static_cast<int64_t>(static_cast<double>(wall_ms) *
                                                active_speed);
              if (sess->duration_ms > 0 && cur_pos_ms > sess->duration_ms) {
                cur_pos_ms = sess->duration_ms;
              }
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
          if (FAILED(CreateSourceReaderForFile(wpath, attrs.Get(), &vreader))) {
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
            if (vw > 0 && vh > 0) {
              const VideoFrameTransform xf =
                  ReadVideoTransform(vreader.Get(), vw, vh, actual_vtype.Get());
              ComputeTransformedDims(xf, &vw, &vh);
            }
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
          if (SUCCEEDED(CreateSourceReaderForFile(wpath, nullptr, &areader)) &&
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
            CoInitGuard co_init;

            ComPtr<IMFAttributes> a;
            MFCreateAttributes(&a, 1);
            if (a) a->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);

            ComPtr<IMFSourceReader> vr;
            if (FAILED(CreateSourceReaderForFile(sess->path, a.Get(), &vr))) {
              {
                std::lock_guard<std::mutex> lock(sess->mu);
                sess->playing = false;
              }
              PostVideoState(sess, "video decode failed");
              return;
            }
            ComPtr<IMFMediaType> rtype;
            MFCreateMediaType(&rtype);
            rtype->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
            rtype->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
            if (FAILED(vr->SetCurrentMediaType(
                    static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                    nullptr, rtype.Get()))) {
              {
                std::lock_guard<std::mutex> lock(sess->mu);
                sess->playing = false;
              }
              PostVideoState(sess, "video decode failed");
              vr.Reset();
              return;
            }

            ComPtr<IMFSourceReader> ar;
            WaveOutRing wave;
            bool audio_ok = false;
            if (sess->has_audio &&
                SUCCEEDED(
                    CreateSourceReaderForFile(sess->path, nullptr, &ar)) &&
                ConfigurePcmAudioReader(ar.Get(), &sess->sample_rate,
                                        &sess->channels) &&
                wave.Open(sess->sample_rate, sess->channels)) {
              audio_ok = true;
            }

            SonicStream sonic(sess->sample_rate, sess->channels);
            sonic.SetSpeed(static_cast<float>(sess->speed));

            auto decode_one_video = [&](int64_t* out_pts_ms, bool* out_eof,
                                        bool* out_err) -> bool {
              if (out_err) *out_err = false;
              while (true) {
                DWORD flags = 0;
                LONGLONG ts = 0;
                ComPtr<IMFSample> sample;
                const HRESULT hr = vr->ReadSample(
                    static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                    0, nullptr, &flags, &ts, &sample);
                if (FAILED(hr) || (flags & MF_SOURCE_READERF_ERROR) != 0) {
                  *out_eof = true;
                  if (out_err) *out_err = true;
                  return false;
                }
                if ((flags & MF_SOURCE_READERF_ENDOFSTREAM) != 0) {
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
                  if (SUCCEEDED(buf->Lock(&raw, nullptr, &len))) {
                    size_t out_w = 0;
                    size_t out_h = 0;
                    std::vector<uint8_t> work_rgba;
                    bool transformed = false;
                    if (raw != nullptr) {
                      const VideoFrameTransform xf =
                          ReadVideoTransform(vr.Get(), w, h, cur_t.Get());
                      transformed = CopyTransformRgb32ToRgba(
                          raw, len, stride, w, h, xf, &work_rgba, &out_w,
                          &out_h);
                    }
                    buf->Unlock();
                    if (transformed) {
                      {
                        std::lock_guard<std::mutex> lock(
                            sess->frame_store->mu);
                        sess->frame_store->staging.swap(work_rgba);
                        sess->frame_store->staging_w = out_w;
                        sess->frame_store->staging_h = out_h;
                        sess->frame_store->dirty = true;
                      }
                      if (out_w > 0 && out_h > 0) {
                        sess->width.store(static_cast<int>(out_w));
                        sess->height.store(static_cast<int>(out_h));
                        PostVideoFrame(sess->texture_id);
                      }
                    }
                  }
                }
                *out_pts_ms = ts >= 0 ? static_cast<int64_t>(ts / 10000LL) : 0;
                *out_eof = false;
                return true;
              }
            };

            bool v_eof = false;
            bool v_err = false;
            bool a_eof = !audio_ok;
            int64_t next_v_pts = 0;
            bool have_initial =
                decode_one_video(&next_v_pts, &v_eof, &v_err);
            if (v_err) {
              {
                std::lock_guard<std::mutex> lock(sess->mu);
                sess->playing = false;
              }
              PostVideoState(sess, "video decode failed");
              wave.Close();
              ar.Reset();
              vr.Reset();
              return;
            }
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
                v_err = false;
                base_media_ms = new_seek;
                clock_start = std::chrono::steady_clock::now();
                {
                  std::lock_guard<std::mutex> lock(sess->mu);
                  sess->current_pos_ms = new_seek;
                  sess->completed = false;
                }
                decode_one_video(&next_v_pts, &v_eof, &v_err);
                if (v_err) {
                  {
                    std::lock_guard<std::mutex> lock(sess->mu);
                    sess->playing = false;
                  }
                  PostVideoState(sess, "video decode failed");
                  break;
                }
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
                decode_one_video(&next_v_pts, &v_eof, &v_err);
              }
              if (v_err) {
                {
                  std::lock_guard<std::mutex> lock(sess->mu);
                  sess->playing = false;
                }
                PostVideoState(sess, "video decode failed");
                break;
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
                      (flags & (MF_SOURCE_READERF_ENDOFSTREAM |
                                MF_SOURCE_READERF_ERROR)) != 0) {
                    a_eof = true;
                    sonic.Flush();
                    break;
                  }
                  if (asample) {
                    ComPtr<IMFMediaBuffer> buf;
                    if (SUCCEEDED(asample->ConvertToContiguousBuffer(&buf))) {
                      BYTE* data = nullptr;
                      DWORD bytes = 0;
                      if (SUCCEEDED(buf->Lock(&data, nullptr, &bytes))) {
                        if (data != nullptr && bytes > 0) {
                          const int frames = static_cast<int>(
                              bytes / static_cast<DWORD>(sess->channels * 2));
                          if (frames > 0) {
                            sonic.WriteShort(
                                reinterpret_cast<const int16_t*>(data), frames);
                          }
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
                  v_err = false;
                  base_media_ms = 0;
                  clock_start = std::chrono::steady_clock::now();
                  {
                    std::lock_guard<std::mutex> lock(sess->mu);
                    sess->current_pos_ms = 0;
                    sess->completed = false;
                  }
                  decode_one_video(&next_v_pts, &v_eof, &v_err);
                  if (v_err) {
                    {
                      std::lock_guard<std::mutex> lock(sess->mu);
                      sess->playing = false;
                    }
                    PostVideoState(sess, "video decode failed");
                    break;
                  }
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
