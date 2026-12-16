#include "tray_channel.h"
#include "../../desktop/tray_badge.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <cwchar>
#include <string>
#include <utility>
#include <variant>

#include "app_messages.h"
#include "resource.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kMenuOpenId = 1001;
constexpr UINT kMenuQuitId = 1002;
constexpr DWORD kShareCopyDataMagic = 0x42525753;

HICON AppIcon() {
  return ::LoadIconW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
}

// Draw into a private 32-bit top-down DIB. The shared application icon
// must remain unchanged in the taskbar and in the window caption.
HICON CreateUnreadIcon() {
  constexpr int size = 32;
  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = size;
  bmi.bmiHeader.biHeight = -size;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  HDC dc = ::CreateCompatibleDC(nullptr);
  if (!dc) return nullptr;
  void* bits = nullptr;
  HBITMAP color = ::CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  HICON result = nullptr;
  if (color && bits) {
    HGDIOBJ old = ::SelectObject(dc, color);
    ::ZeroMemory(bits, size * size * 4);
    const BOOL drawn = ::DrawIconEx(dc, 0, 0, AppIcon(), size, size, 0, nullptr, DI_NORMAL);
    ::GdiFlush();
    ::SelectObject(dc, old);
    if (drawn) {
      burrow::DrawUnreadDot(static_cast<unsigned char*>(bits), size, size,
                            burrow::PixelOrder::Bgra);
      const unsigned char mask[size * size / 8] = {};
      ICONINFO info = {};
      info.fIcon = TRUE;
      info.hbmColor = color;
      info.hbmMask = ::CreateBitmap(size, size, 1, 1, mask);
      if (info.hbmMask) {
        result = ::CreateIconIndirect(&info);
        ::DeleteObject(info.hbmMask);
      }
    }
  }
  if (color) ::DeleteObject(color);
  ::DeleteDC(dc);
  return result;
}

bool StartsWithBurrowScheme(const std::string& s) {
  static constexpr char kScheme[] = "burrow://";
  static constexpr size_t kLen = sizeof(kScheme) - 1;
  if (s.size() < kLen) return false;
  for (size_t i = 0; i < kLen; ++i) {
    char c = s[i];
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    if (c != kScheme[i]) return false;
  }
  return true;
}

std::vector<std::string> FilterShareArgs(const std::vector<std::string>& args) {
  std::vector<std::string> out;
  for (const auto& s : args) {
    if (s.empty() || s[0] == '-' || s[0] == '/' || StartsWithBurrowScheme(s)) {
      continue;
    }
    out.push_back(s);
  }
  return out;
}

flutter::EncodableList StringsToList(const std::vector<std::string>& items) {
  flutter::EncodableList list;
  list.reserve(items.size());
  for (const auto& s : items) {
    list.push_back(flutter::EncodableValue(s));
  }
  return list;
}

}  // namespace

TrayController::TrayController(flutter::BinaryMessenger* messenger, HWND hwnd,
                               std::vector<std::string> initial_args)
    : hwnd_(hwnd), pending_share_(FilterShareArgs(initial_args)) {
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "burrow/tray",
          &flutter::StandardMethodCodec::GetInstance());

  tray_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& m = call.method_name();
        if (m == "init") {
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("minimizeToTray"));
            if (it != map->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) {
                minimize_to_tray_ = *b;
              }
            }
          }
          EnsureIcon();
          result->Success(flutter::EncodableValue(tray_created_));
          return;
        }
        if (m == "setMinimizeToTray") {
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("value"));
            if (it != map->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) {
                minimize_to_tray_ = *b;
              }
            }
          }
          result->Success();
          return;
        }
        if (m == "setUnreadCount") {
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("count"));
            if (it != map->end()) {
              if (const auto* n = std::get_if<int32_t>(&it->second)) {
                unread_count_ = *n > 0 ? *n : 0;
                UpdateIcon();
              }
            }
          }
          result->Success();
          return;
        }
        if (m == "showWindow") {
          RestoreWindow();
          result->Success();
          return;
        }
        if (m == "quit") {
          quitting_ = true;
          RemoveIcon();
          ::PostMessageW(hwnd_, WM_CLOSE, 0, 0);
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  share_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "burrow/share",
          &flutter::StandardMethodCodec::GetInstance());

  share_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "takeInitial") {
          flutter::EncodableMap map;
          map[flutter::EncodableValue("paths")] = StringsToList(pending_share_);
          pending_share_.clear();
          result->Success(flutter::EncodableValue(map));
          return;
        }
        result->NotImplemented();
      });
}

TrayController::~TrayController() {
  if (tray_channel_) {
    tray_channel_->SetMethodCallHandler(nullptr);
    tray_channel_.reset();
  }
  if (share_channel_) {
    share_channel_->SetMethodCallHandler(nullptr);
    share_channel_.reset();
  }
  RemoveIcon();
  if (unread_icon_) ::DestroyIcon(unread_icon_);
}

void TrayController::EnsureIcon() {
  if (tray_created_ || hwnd_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMsg;
  nid.hIcon = AppIcon();
  wcscpy_s(nid.szTip, L"Burrow");
  if (::Shell_NotifyIconW(NIM_ADD, &nid)) {
    nid.uVersion = NOTIFYICON_VERSION_4;
    ::Shell_NotifyIconW(NIM_SETVERSION, &nid);
    tray_created_ = true;
    UpdateIcon();
  }
}

void TrayController::RemoveIcon() {
  if (!tray_created_ || hwnd_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_created_ = false;
}

void TrayController::UpdateIcon() {
  if (!tray_created_ || hwnd_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_TIP | NIF_SHOWTIP | NIF_ICON;
  if (unread_count_ > 0 && !unread_icon_) unread_icon_ = CreateUnreadIcon();
  nid.hIcon = unread_count_ > 0 && unread_icon_ ? unread_icon_ : AppIcon();
  if (unread_count_ > 0) {
    swprintf_s(nid.szTip, L"Burrow (%d)", unread_count_);
  } else {
    wcscpy_s(nid.szTip, L"Burrow");
  }
  ::Shell_NotifyIconW(NIM_MODIFY, &nid);
}

void TrayController::RestoreWindow() {
  if (hwnd_ == nullptr) {
    return;
  }
  if (::IsIconic(hwnd_)) {
    ::ShowWindow(hwnd_, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd_, SW_SHOW);
  }
  ::SetWindowPos(hwnd_, HWND_TOP, 0, 0, 0, 0,
                 SWP_SHOWWINDOW | SWP_NOSIZE | SWP_NOMOVE);
  ::SetForegroundWindow(hwnd_);
  if (hidden_) {
    hidden_ = false;
    EmitMethod("onRestoredFromTray");
  }
}

void TrayController::ShowContextMenu() {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kMenuOpenId, L"Открыть Burrow");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuQuitId, L"Выход");

  POINT pt = {};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd_);
  ::TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, pt.x, pt.y, 0,
                   hwnd_, nullptr);
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
}

void TrayController::EmitMethod(const char* name) {
  if (tray_channel_) {
    tray_channel_->InvokeMethod(name, nullptr);
  }
}

std::optional<LRESULT> TrayController::HandleMessage(HWND hwnd, UINT message,
                                                     WPARAM wparam,
                                                     LPARAM lparam) {
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_created_ = false;
    EnsureIcon();
    return 0;
  }

  switch (message) {
    case kTrayCallbackMsg: {
      UINT ev = LOWORD(lparam);
      if (ev == WM_LBUTTONUP || ev == WM_LBUTTONDBLCLK || ev == NIN_SELECT) {
        RestoreWindow();
      } else if (ev == WM_RBUTTONUP || ev == WM_CONTEXTMENU) {
        ShowContextMenu();
      }
      return 0;
    }
    case WM_COMMAND: {
      WORD cmd = LOWORD(wparam);
      if (cmd == kMenuOpenId) {
        RestoreWindow();
        return 0;
      }
      if (cmd == kMenuQuitId) {
        quitting_ = true;
        RemoveIcon();
        ::DestroyWindow(hwnd);
        return 0;
      }
      break;
    }
    case WM_CLOSE: {
      if (!quitting_ && minimize_to_tray_ && tray_created_) {
        hidden_ = true;
        ::ShowWindow(hwnd, SW_HIDE);
        EmitMethod("onHiddenToTray");
        return 0;
      }
      RemoveIcon();
      break;
    }
    case kTrayRestoreMsg: {
      RestoreWindow();
      return 0;
    }
    case WM_SHOWWINDOW: {
      if (wparam == TRUE && hidden_) {
        hidden_ = false;
        EmitMethod("onRestoredFromTray");
      }
      break;
    }
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wparam != FALSE) {
        quitting_ = true;
        RemoveIcon();
      }
      break;
    case WM_COPYDATA: {
      const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (cds != nullptr && cds->dwData == kShareCopyDataMagic &&
          cds->lpData != nullptr && cds->cbData > 0) {
        std::string raw(static_cast<const char*>(cds->lpData),
                        static_cast<size_t>(cds->cbData));
        std::vector<std::string> raw_items;
        size_t start = 0;
        while (start <= raw.size()) {
          size_t end = raw.find('\n', start);
          if (end == std::string::npos) {
            end = raw.size();
          }
          if (end > start) {
            raw_items.push_back(raw.substr(start, end - start));
          }
          if (end >= raw.size()) {
            break;
          }
          start = end + 1;
        }
        const auto items = FilterShareArgs(raw_items);
        if (!items.empty() && share_channel_) {
          flutter::EncodableMap args;
          args[flutter::EncodableValue("paths")] = StringsToList(items);
          share_channel_->InvokeMethod(
              "onShare", std::make_unique<flutter::EncodableValue>(args));
        }
        RestoreWindow();
        return TRUE;
      }
      break;
    }
  }
  return std::nullopt;
}
