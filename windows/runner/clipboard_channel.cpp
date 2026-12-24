#include "clipboard_channel.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <shellapi.h>

#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr SIZE_T kMaxClipboardImageBytes = 100u * 1024u * 1024u;
constexpr LONG kMaxClipboardImageSide = 16384;

struct ImageFormats {
  UINT png;
  UINT mime_png;
  UINT gif;
  UINT mime_gif;
  UINT jfif;
  UINT mime_jpeg;
};

const ImageFormats& GetImageFormats() {
  static const ImageFormats kFormats = {
      RegisterClipboardFormatW(L"PNG"),
      RegisterClipboardFormatW(L"image/png"),
      RegisterClipboardFormatW(L"GIF"),
      RegisterClipboardFormatW(L"image/gif"),
      RegisterClipboardFormatW(L"JFIF"),
      RegisterClipboardFormatW(L"image/jpeg"),
  };
  return kFormats;
}

class ClipboardGuard {
 public:
  explicit ClipboardGuard(HWND hwnd) {
    for (int attempt = 0; attempt < 3; ++attempt) {
      if (OpenClipboard(hwnd)) {
        opened_ = true;
        return;
      }
      if (attempt < 2) Sleep(10);
    }
  }

  ~ClipboardGuard() {
    if (opened_) CloseClipboard();
  }

  bool opened() const { return opened_; }

  ClipboardGuard(const ClipboardGuard&) = delete;
  ClipboardGuard& operator=(const ClipboardGuard&) = delete;

 private:
  bool opened_ = false;
};

class GlobalLockGuard {
 public:
  explicit GlobalLockGuard(HANDLE handle)
      : handle_(handle), ptr_(handle != nullptr ? GlobalLock(handle) : nullptr) {}

  ~GlobalLockGuard() {
    if (ptr_ != nullptr) GlobalUnlock(handle_);
  }

  void* data() const { return ptr_; }

  GlobalLockGuard(const GlobalLockGuard&) = delete;
  GlobalLockGuard& operator=(const GlobalLockGuard&) = delete;

 private:
  HANDLE handle_;
  void* ptr_;
};

class ScreenDcGuard {
 public:
  ScreenDcGuard() : hdc_(GetDC(nullptr)) {}
  ~ScreenDcGuard() {
    if (hdc_ != nullptr) ReleaseDC(nullptr, hdc_);
  }

  HDC get() const { return hdc_; }

  ScreenDcGuard(const ScreenDcGuard&) = delete;
  ScreenDcGuard& operator=(const ScreenDcGuard&) = delete;

 private:
  HDC hdc_;
};

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  int needed = WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), out.data(), needed, nullptr, nullptr);
  return out;
}

bool HasMedia() {
  if (IsClipboardFormatAvailable(CF_HDROP) ||
      IsClipboardFormatAvailable(CF_BITMAP) ||
      IsClipboardFormatAvailable(CF_DIBV5) ||
      IsClipboardFormatAvailable(CF_DIB)) {
    return true;
  }
  const ImageFormats& fmt = GetImageFormats();
  return (fmt.png != 0 && IsClipboardFormatAvailable(fmt.png)) ||
         (fmt.mime_png != 0 && IsClipboardFormatAvailable(fmt.mime_png)) ||
         (fmt.gif != 0 && IsClipboardFormatAvailable(fmt.gif)) ||
         (fmt.mime_gif != 0 && IsClipboardFormatAvailable(fmt.mime_gif)) ||
         (fmt.jfif != 0 && IsClipboardFormatAvailable(fmt.jfif)) ||
         (fmt.mime_jpeg != 0 && IsClipboardFormatAvailable(fmt.mime_jpeg));
}

bool ReadFiles(flutter::EncodableValue* out) {
  if (!IsClipboardFormatAvailable(CF_HDROP)) return false;
  HANDLE handle = GetClipboardData(CF_HDROP);
  if (handle == nullptr) return false;

  HDROP hdrop = static_cast<HDROP>(handle);
  UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  if (count == 0) return false;

  flutter::EncodableList items;
  int skipped_dirs = 0;

  for (UINT i = 0; i < count; ++i) {
    UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring wpath(len + 1, L'\0');
    if (DragQueryFileW(hdrop, i, wpath.data(), len + 1) == 0) continue;
    wpath.resize(len);

    DWORD attr = GetFileAttributesW(wpath.c_str());
    if (attr == INVALID_FILE_ATTRIBUTES) continue;
    if ((attr & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      ++skipped_dirs;
      continue;
    }

    std::string utf8 = WideToUtf8(wpath);
    if (utf8.empty()) continue;

    flutter::EncodableMap entry;
    entry[flutter::EncodableValue("path")] = flutter::EncodableValue(std::move(utf8));
    entry[flutter::EncodableValue("temporary")] = flutter::EncodableValue(false);
    items.emplace_back(std::move(entry));
  }

  if (items.empty() && skipped_dirs == 0) return false;

  flutter::EncodableMap res;
  res[flutter::EncodableValue("kind")] = flutter::EncodableValue("files");
  res[flutter::EncodableValue("items")] = flutter::EncodableValue(std::move(items));
  res[flutter::EncodableValue("skippedDirs")] = flutter::EncodableValue(skipped_dirs);
  *out = flutter::EncodableValue(std::move(res));
  return true;
}

bool ReadEncodedImage(flutter::EncodableValue* out) {
  const ImageFormats& fmt = GetImageFormats();
  struct Candidate {
    UINT id;
    const char* mime;
  };
  const Candidate candidates[] = {
      {fmt.gif, "image/gif"},
      {fmt.mime_gif, "image/gif"},
      {fmt.png, "image/png"},
      {fmt.mime_png, "image/png"},
      {fmt.jfif, "image/jpeg"},
      {fmt.mime_jpeg, "image/jpeg"},
  };

  for (const Candidate& c : candidates) {
    if (c.id == 0 || !IsClipboardFormatAvailable(c.id)) continue;
    HANDLE handle = GetClipboardData(c.id);
    if (handle == nullptr) continue;
    SIZE_T size = GlobalSize(handle);
    if (size == 0 || size > kMaxClipboardImageBytes) continue;
    GlobalLockGuard lock(handle);
    if (lock.data() == nullptr) continue;

    const auto* raw = static_cast<const uint8_t*>(lock.data());
    std::vector<uint8_t> bytes(raw, raw + size);

    flutter::EncodableMap res;
    res[flutter::EncodableValue("kind")] = flutter::EncodableValue("image");
    res[flutter::EncodableValue("mime")] = flutter::EncodableValue(c.mime);
    res[flutter::EncodableValue("bytes")] = flutter::EncodableValue(std::move(bytes));
    *out = flutter::EncodableValue(std::move(res));
    return true;
  }
  return false;
}

bool ReadBitmapFallback(flutter::EncodableValue* out) {
  if (!IsClipboardFormatAvailable(CF_BITMAP) &&
      !IsClipboardFormatAvailable(CF_DIBV5) &&
      !IsClipboardFormatAvailable(CF_DIB)) {
    return false;
  }

  HBITMAP hbmp = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  if (hbmp == nullptr) return false;

  BITMAP bm{};
  if (GetObjectW(hbmp, sizeof(BITMAP), &bm) == 0) return false;
  if (bm.bmWidth <= 0 || bm.bmWidth > kMaxClipboardImageSide ||
      bm.bmHeight == 0 || bm.bmHeight < -kMaxClipboardImageSide ||
      bm.bmHeight > kMaxClipboardImageSide) {
    return false;
  }
  const LONG height_px = bm.bmHeight < 0 ? -bm.bmHeight : bm.bmHeight;

  const uint64_t width = static_cast<uint64_t>(bm.bmWidth);
  const uint64_t height = static_cast<uint64_t>(height_px);
  const uint64_t stride = (width * 3ULL + 3ULL) & ~uint64_t{3};
  const uint64_t pixel_bytes = stride * height;
  if (pixel_bytes == 0 || pixel_bytes > kMaxClipboardImageBytes) return false;

  const DWORD header_bytes = static_cast<DWORD>(sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER));
  const size_t total_bytes = static_cast<size_t>(header_bytes) + static_cast<size_t>(pixel_bytes);
  std::vector<uint8_t> bmp(total_bytes, 0);

  BITMAPFILEHEADER bfh{};
  bfh.bfType = 0x4D42;
  bfh.bfOffBits = header_bytes;
  bfh.bfSize = static_cast<DWORD>(total_bytes);
  std::memcpy(bmp.data(), &bfh, sizeof(BITMAPFILEHEADER));

  BITMAPINFOHEADER bih{};
  bih.biSize = sizeof(BITMAPINFOHEADER);
  bih.biWidth = bm.bmWidth;
  bih.biHeight = height_px;
  bih.biPlanes = 1;
  bih.biBitCount = 24;
  bih.biCompression = BI_RGB;
  bih.biSizeImage = static_cast<DWORD>(pixel_bytes);
  std::memcpy(bmp.data() + sizeof(BITMAPFILEHEADER), &bih, sizeof(BITMAPINFOHEADER));

  ScreenDcGuard hdc;
  if (hdc.get() == nullptr) return false;

  BITMAPINFO bmi{};
  bmi.bmiHeader = bih;
  int lines = GetDIBits(
      hdc.get(),
      hbmp,
      0,
      static_cast<UINT>(height_px),
      bmp.data() + header_bytes,
      &bmi,
      DIB_RGB_COLORS);
  if (lines <= 0) return false;

  flutter::EncodableMap res;
  res[flutter::EncodableValue("kind")] = flutter::EncodableValue("image");
  res[flutter::EncodableValue("mime")] = flutter::EncodableValue("image/bmp");
  res[flutter::EncodableValue("bytes")] = flutter::EncodableValue(std::move(bmp));
  *out = flutter::EncodableValue(std::move(res));
  return true;
}

bool WriteImage(HWND hwnd, const flutter::EncodableValue* args) {
  if (!args) return false;
  const auto* values = std::get_if<flutter::EncodableList>(args);
  if (!values || values->size() != 3) return false;
  const auto* w = std::get_if<int32_t>(&(*values)[0]);
  const auto* h = std::get_if<int32_t>(&(*values)[1]);
  const auto* rgba = std::get_if<std::vector<uint8_t>>(&(*values)[2]);
  if (!w || !h || !rgba || *w <= 0 || *h <= 0 ||
      *w > kMaxClipboardImageSide || *h > kMaxClipboardImageSide ||
      rgba->size() > kMaxClipboardImageBytes ||
      rgba->size() != static_cast<size_t>(*w) * *h * 4) return false;

  // Top-down DIB. Windows synthesizes CF_BITMAP for applications that need it.
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(BITMAPINFOHEADER) + rgba->size());
  if (!memory) return false;
  auto* header = static_cast<BITMAPINFOHEADER*>(GlobalLock(memory));
  if (!header) {
    GlobalFree(memory);
    return false;
  }
  header->biSize = sizeof(BITMAPINFOHEADER);
  header->biWidth = *w;
  header->biHeight = -*h;
  header->biPlanes = 1;
  header->biBitCount = 32;
  header->biCompression = BI_RGB;
  auto* bgra = reinterpret_cast<uint8_t*>(header + 1);
  for (size_t i = 0; i < rgba->size(); i += 4) {
    bgra[i] = (*rgba)[i + 2];
    bgra[i + 1] = (*rgba)[i + 1];
    bgra[i + 2] = (*rgba)[i];
    bgra[i + 3] = (*rgba)[i + 3];
  }
  GlobalUnlock(memory);
  ClipboardGuard guard(hwnd);
  if (guard.opened() && EmptyClipboard() && SetClipboardData(CF_DIB, memory)) return true;
  GlobalFree(memory);
  return false;
}

flutter::EncodableValue ReadClipboard(HWND hwnd) {
  if (!HasMedia()) return flutter::EncodableValue();

  ClipboardGuard guard(hwnd);
  if (!guard.opened()) return flutter::EncodableValue();

  flutter::EncodableValue out;
  if (ReadFiles(&out)) return out;
  if (ReadEncodedImage(&out)) return out;
  if (ReadBitmapFallback(&out)) return out;
  return flutter::EncodableValue();
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterClipboardChannel(flutter::BinaryMessenger* messenger, HWND hwnd) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "burrow/clipboard", &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [hwnd](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "writeImage") {
          result->Success(flutter::EncodableValue(WriteImage(hwnd, call.arguments())));
        } else if (call.method_name() == "hasMedia") {
          result->Success(flutter::EncodableValue(HasMedia()));
        } else if (call.method_name() == "read") {
          result->Success(ReadClipboard(hwnd));
        } else {
          result->NotImplemented();
        }
      });

  return channel;
}
