#ifndef RUNNER_TRAY_CHANNEL_H_
#define RUNNER_TRAY_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

class TrayController {
 public:
  TrayController(flutter::BinaryMessenger* messenger, HWND hwnd,
                 std::vector<std::string> initial_args);
  ~TrayController();

  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  void EnsureIcon();
  void RemoveIcon();
  void ShowContextMenu();
  void RestoreWindow();
  void UpdateIcon();
  void EmitMethod(const char* name);

  HWND hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> tray_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> share_channel_;
  UINT taskbar_created_msg_ = 0;
  bool minimize_to_tray_ = true;
  bool tray_created_ = false;
  bool quitting_ = false;
  bool hidden_ = false;
  int unread_count_ = 0;
  HICON unread_icon_ = nullptr;
  std::vector<std::string> pending_share_;
};

#endif  // RUNNER_TRAY_CHANNEL_H_
