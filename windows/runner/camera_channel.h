#ifndef RUNNER_CAMERA_CHANNEL_H_
#define RUNNER_CAMERA_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/texture_registrar.h>
#include <windows.h>

#include <deque>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

// Контроллер камеры на Windows (Media Foundation + PixelBufferTexture + WIC JPEG, канал `burrow/camera`).
class CameraController {
 public:
  CameraController(flutter::PluginRegistrarWindows* registrar, HWND hwnd);
  ~CameraController();

  std::optional<LRESULT> HandleMessage(HWND hwnd,
                                       UINT message,
                                       WPARAM wparam,
                                       LPARAM lparam);

 private:
  struct Session;

  void StopSession(bool delete_video);
  void PostFrame(int64_t texture_id);
  void DrainFrames();

  HWND hwnd_;
  flutter::TextureRegistrar* texture_registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool mf_started_ = false;

  std::shared_ptr<Session> session_;
  std::mutex frames_mu_;
  std::deque<int64_t> pending_frames_;
};

#endif  // RUNNER_CAMERA_CHANNEL_H_
