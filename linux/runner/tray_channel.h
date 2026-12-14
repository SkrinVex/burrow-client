#ifndef RUNNER_TRAY_CHANNEL_H_
#define RUNNER_TRAY_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Регистрирует каналы системного трея (burrow/tray) и приёма файлов (burrow/share).
void burrow_tray_channel_register(FlEngine* engine,
                                  GtkWindow* window,
                                  const gchar* const* initial_args);

// Передаёт аргументы командной строки в работающий экземпляр приложения.
void burrow_tray_handle_cli_args(GtkWindow* window,
                                 const gchar* const* args);

#endif  // RUNNER_TRAY_CHANNEL_H_
