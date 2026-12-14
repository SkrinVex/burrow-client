#ifndef RUNNER_CAMERA_CHANNEL_H_
#define RUNNER_CAMERA_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <glib-object.h>

// Регистрирует канал работы с камерой (фото и видеосообщения-кружки) на Linux (`burrow/camera`).
void burrow_camera_channel_register(FlEngine* engine, GObject* owner);

#endif  // RUNNER_CAMERA_CHANNEL_H_
