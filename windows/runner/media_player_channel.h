#ifndef RUNNER_MEDIA_PLAYER_CHANNEL_H_
#define RUNNER_MEDIA_PLAYER_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/texture_registrar.h>
#include <windows.h>

#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

// Контроллер нативного воспроизведения голоса (WSOLA/Sonic + Media Foundation)
// и встроенного видеоплеера (Media Foundation + PixelBufferTexture) на Windows.
class MediaPlayerController {
 public:
  MediaPlayerController(flutter::PluginRegistrarWindows* registrar, HWND hwnd);
  ~MediaPlayerController();

  std::optional<LRESULT> HandleMessage(HWND hwnd,
                                       UINT message,
                                       WPARAM wparam,
                                       LPARAM lparam);

 private:
  struct PendingEvent {
    bool is_video = false;
    bool is_frame = false;
    int64_t texture_id = 0;
    std::string method;
    flutter::EncodableValue arg;
  };

  struct VoiceSession;
  struct VideoSession;

  void PostVoiceEvent(const char* method, flutter::EncodableValue arg);
  void PostVideoState(const std::shared_ptr<VideoSession>& v,
                      const char* error_msg = nullptr);
  void PostVideoFrame(int64_t texture_id);
  void StopVoice();
  void DrainEvents();

  HWND hwnd_;
  flutter::TextureRegistrar* texture_registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> voice_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> video_channel_;

  std::mutex events_mu_;
  std::deque<PendingEvent> events_;
  bool mf_started_ = false;

  std::shared_ptr<VoiceSession> voice_;
  int64_t next_video_id_ = 1;
  std::map<int64_t, std::shared_ptr<VideoSession>> videos_;
};

#endif  // RUNNER_MEDIA_PLAYER_CHANNEL_H_
