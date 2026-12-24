#include "clipboard_channel.h"

#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gtk/gtk.h>

#include <cstring>
#include <set>
#include <sstream>
#include <string>

namespace {

constexpr size_t kMaxClipboardImageBytes = 100u * 1024u * 1024u;

struct PriorityMime {
  const char* mime;
};

constexpr PriorityMime kImagePriority[] = {
    {"image/gif"},
    {"image/png"},
    {"image/jpeg"},
    {"image/webp"},
};

bool has_media_clipboard(GtkClipboard* cb) {
  GdkAtom* targets = nullptr;
  gint n_targets = 0;
  if (!gtk_clipboard_wait_for_targets(cb, &targets, &n_targets) || targets == nullptr) {
    return false;
  }
  bool found = false;
  for (gint i = 0; i < n_targets && !found; ++i) {
    gchar* name = gdk_atom_name(targets[i]);
    if (name != nullptr) {
      if (std::strcmp(name, "text/uri-list") == 0 ||
          std::strcmp(name, "x-special/gnome-copied-files") == 0 ||
          std::strncmp(name, "image/", 6) == 0) {
        found = true;
      }
      g_free(name);
    }
  }
  g_free(targets);
  return found;
}

void append_local_uri(const char* uri,
                      FlValue* items,
                      std::set<std::string>* seen,
                      int64_t* skipped_dirs) {
  if (uri == nullptr || uri[0] == '\0') return;
  gchar* path = g_filename_from_uri(uri, nullptr, nullptr);
  if (path == nullptr) return;
  if (g_file_test(path, G_FILE_TEST_IS_DIR)) {
    ++(*skipped_dirs);
  } else if (g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
    std::string p(path);
    if (seen->insert(p).second) {
      g_autoptr(FlValue) item = fl_value_new_map();
      fl_value_set_string_take(item, "path", fl_value_new_string(path));
      fl_value_set_string_take(item, "temporary", fl_value_new_bool(FALSE));
      fl_value_append(items, item);
    }
  }
  g_free(path);
}

FlValue* read_clipboard_files(GtkClipboard* cb) {
  g_autoptr(FlValue) items = fl_value_new_list();
  std::set<std::string> seen;
  int64_t skipped_dirs = 0;

  gchar** uris = gtk_clipboard_wait_for_uris(cb);
  if (uris != nullptr) {
    for (gsize i = 0; uris[i] != nullptr; ++i) {
      append_local_uri(uris[i], items, &seen, &skipped_dirs);
    }
    g_strfreev(uris);
  } else {
    GdkAtom gnome_atom = gdk_atom_intern_static_string("x-special/gnome-copied-files");
    GtkSelectionData* gnome = gtk_clipboard_wait_for_contents(cb, gnome_atom);
    if (gnome != nullptr) {
      const guchar* raw = gtk_selection_data_get_data(gnome);
      gint len = gtk_selection_data_get_length(gnome);
      if (raw != nullptr && len > 0) {
        std::string payload(reinterpret_cast<const char*>(raw), static_cast<size_t>(len));
        std::istringstream stream(payload);
        std::string line;
        bool first = true;
        while (std::getline(stream, line)) {
          if (!line.empty() && line.back() == '\r') line.pop_back();
          if (first) {
            first = false;
            if (line == "copy" || line == "cut") continue;
          }
          if (!line.empty()) append_local_uri(line.c_str(), items, &seen, &skipped_dirs);
        }
      }
      gtk_selection_data_free(gnome);
    }
  }

  if (fl_value_get_length(items) == 0 && skipped_dirs == 0) {
    return nullptr;
  }

  FlValue* result = fl_value_new_map();
  fl_value_set_string_take(result, "kind", fl_value_new_string("files"));
  fl_value_set_string(result, "items", items);
  fl_value_set_string_take(result, "skippedDirs", fl_value_new_int(skipped_dirs));
  return result;
}

FlValue* read_clipboard_image(GtkClipboard* cb) {
  GdkAtom* targets = nullptr;
  gint n_targets = 0;
  if (!gtk_clipboard_wait_for_targets(cb, &targets, &n_targets) || targets == nullptr) {
    return nullptr;
  }

  const char* best_mime = nullptr;
  GdkAtom best_atom = GDK_NONE;
  size_t best_rank = sizeof(kImagePriority) / sizeof(kImagePriority[0]);
  bool has_any_image = false;

  for (gint i = 0; i < n_targets; ++i) {
    gchar* name = gdk_atom_name(targets[i]);
    if (name == nullptr) continue;
    if (std::strncmp(name, "image/", 6) == 0) {
      has_any_image = true;
      for (size_t rank = 0; rank < best_rank; ++rank) {
        if (std::strcmp(name, kImagePriority[rank].mime) == 0) {
          best_rank = rank;
          best_mime = kImagePriority[rank].mime;
          best_atom = targets[i];
          break;
        }
      }
    }
    g_free(name);
  }
  g_free(targets);

  if (best_mime != nullptr && best_atom != GDK_NONE) {
    GtkSelectionData* sd = gtk_clipboard_wait_for_contents(cb, best_atom);
    if (sd != nullptr) {
      const guchar* data = gtk_selection_data_get_data(sd);
      gint len = gtk_selection_data_get_length(sd);
      FlValue* result = nullptr;
      if (data != nullptr && len > 0 && static_cast<size_t>(len) <= kMaxClipboardImageBytes) {
        result = fl_value_new_map();
        fl_value_set_string_take(result, "kind", fl_value_new_string("image"));
        fl_value_set_string_take(result, "mime", fl_value_new_string(best_mime));
        fl_value_set_string_take(result, "bytes", fl_value_new_uint8_list(data, static_cast<size_t>(len)));
      }
      gtk_selection_data_free(sd);
      if (result != nullptr) return result;
    }
  }

  if (!has_any_image) return nullptr;

  GdkPixbuf* pixbuf = gtk_clipboard_wait_for_image(cb);
  if (pixbuf == nullptr) return nullptr;
  gchar* png_buf = nullptr;
  gsize png_len = 0;
  FlValue* result = nullptr;
  if (gdk_pixbuf_save_to_buffer(pixbuf, &png_buf, &png_len, "png", nullptr, nullptr) &&
      png_buf != nullptr && png_len > 0 && png_len <= kMaxClipboardImageBytes) {
    result = fl_value_new_map();
    fl_value_set_string_take(result, "kind", fl_value_new_string("image"));
    fl_value_set_string_take(result, "mime", fl_value_new_string("image/png"));
    fl_value_set_string_take(
        result, "bytes", fl_value_new_uint8_list(reinterpret_cast<const guchar*>(png_buf), png_len));
  }
  g_free(png_buf);
  g_object_unref(pixbuf);
  return result;
}

bool write_image(GtkClipboard* cb, FlValue* args) {
  if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_LIST ||
      fl_value_get_length(args) != 3) return false;
  FlValue* w = fl_value_get_list_value(args, 0);
  FlValue* h = fl_value_get_list_value(args, 1);
  FlValue* pixels = fl_value_get_list_value(args, 2);
  if (fl_value_get_type(w) != FL_VALUE_TYPE_INT ||
      fl_value_get_type(h) != FL_VALUE_TYPE_INT ||
      fl_value_get_type(pixels) != FL_VALUE_TYPE_UINT8_LIST) return false;
  const auto width = fl_value_get_int(w);
  const auto height = fl_value_get_int(h);
  const size_t size = fl_value_get_length(pixels);
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384 ||
      size > kMaxClipboardImageBytes || size != static_cast<size_t>(width * height * 4)) return false;
  g_autoptr(GBytes) data = g_bytes_new(fl_value_get_uint8_list(pixels), size);
  g_autoptr(GdkPixbuf) image = gdk_pixbuf_new_from_bytes(
      data, GDK_COLORSPACE_RGB, TRUE, 8, width, height, width * 4);
  if (!image) return false;
  gtk_clipboard_set_image(cb, image);
  gtk_clipboard_set_can_store(cb, nullptr, 0);
  return true;
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call, gpointer user_data) {
  (void)channel;
  (void)user_data;

  const gchar* method = fl_method_call_get_name(method_call);
  GtkClipboard* cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (cb == nullptr) {
    g_autoptr(FlValue) res = std::strcmp(method, "hasMedia") == 0 ? fl_value_new_bool(FALSE) : fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "writeImage") == 0) {
    g_autoptr(FlValue) res = fl_value_new_bool(write_image(cb, fl_method_call_get_args(method_call)));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "hasMedia") == 0) {
    g_autoptr(FlValue) res = fl_value_new_bool(has_media_clipboard(cb) ? TRUE : FALSE);
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "read") == 0) {
    FlValue* files = read_clipboard_files(cb);
    if (files != nullptr) {
      g_autoptr(FlValue) res = files;
      fl_method_call_respond_success(method_call, res, nullptr);
      return;
    }
    FlValue* img = read_clipboard_image(cb);
    g_autoptr(FlValue) res = img != nullptr ? img : fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

void burrow_clipboard_channel_register(FlEngine* engine, GObject* owner) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel =
      fl_method_channel_new(fl_engine_get_binary_messenger(engine), "burrow/clipboard", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr, nullptr);
  g_object_set_data_full(owner, "burrow-clipboard-channel", channel, g_object_unref);
}
