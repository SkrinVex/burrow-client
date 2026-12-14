#include "flutter_window.h"

#include <optional>

#include "clipboard_channel.h"
#include "utils.h"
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
  clipboard_channel_ = RegisterClipboardChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  tray_controller_ = std::make_unique<TrayController>(
      flutter_controller_->engine()->messenger(), GetHandle(),
      GetCommandLineArguments());
  media_registrar_ = std::make_unique<flutter::PluginRegistrarWindows>(
      flutter_controller_->engine()->GetRegistrarForPlugin("BurrowMedia"));
  media_controller_ =
      std::make_unique<MediaPlayerController>(media_registrar_.get(), GetHandle());
  camera_registrar_ = std::make_unique<flutter::PluginRegistrarWindows>(
      flutter_controller_->engine()->GetRegistrarForPlugin("BurrowCamera"));
  camera_controller_ =
      std::make_unique<CameraController>(camera_registrar_.get(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (clipboard_channel_) {
    clipboard_channel_->SetMethodCallHandler(nullptr);
    clipboard_channel_.reset();
  }
  camera_controller_.reset();
  camera_registrar_.reset();
  media_controller_.reset();
  media_registrar_.reset();
  tray_controller_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE && tray_controller_) {
    std::optional<LRESULT> tray_res =
        tray_controller_->HandleMessage(hwnd, message, wparam, lparam);
    if (tray_res) {
      return *tray_res;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message != WM_CLOSE && tray_controller_) {
    std::optional<LRESULT> tray_res =
        tray_controller_->HandleMessage(hwnd, message, wparam, lparam);
    if (tray_res) {
      return *tray_res;
    }
  }

  if (media_controller_) {
    std::optional<LRESULT> media_res =
        media_controller_->HandleMessage(hwnd, message, wparam, lparam);
    if (media_res) {
      return *media_res;
    }
  }

  if (camera_controller_) {
    std::optional<LRESULT> cam_res =
        camera_controller_->HandleMessage(hwnd, message, wparam, lparam);
    if (cam_res) {
      return *cam_res;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
