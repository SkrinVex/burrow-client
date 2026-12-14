#ifndef RUNNER_MEDIA_PLAYER_CHANNEL_H_
#define RUNNER_MEDIA_PLAYER_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <glib-object.h>

// Регистрирует каналы воспроизведения голосовых без сдвига тона (burrow/voice)
// и встроенного видеоплеера с текстурой Flutter (burrow/media_player) на Linux.
void burrow_media_player_channel_register(FlEngine* engine, GObject* owner);

#endif  // RUNNER_MEDIA_PLAYER_CHANNEL_H_
