#include "media_player_channel.h"

#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <gst/video/video.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

double clamp_speed(double s) {
  if (s < 0.25) return 0.25;
  if (s > 4.0) return 4.0;
  return s;
}

GstElement* build_scaletempo_filter() {
  GstElementFactory* fac = gst_element_factory_find("scaletempo");
  if (fac == nullptr) {
    return nullptr;
  }
  gst_object_unref(fac);
  return gst_parse_bin_from_description(
      "audioconvert ! audioresample ! scaletempo ! audioconvert ! audioresample",
      TRUE, nullptr);
}

// Подбираем рабочий аудиовыход напрямую, минуя openalsink (в Ubuntu 24.04
// libopenal при отсутствии PipeWire завершает процесс неперехваченным
// исключением). Если звукового демона нет — отдаём синхронизированный fakesink.
GstElement* build_safe_audio_sink() {
  static constexpr const char* kCandidates[] = {
      "pipewiresink",
      "pulsesink",
      "alsasink",
  };
  for (const char* name : kCandidates) {
    GstElement* sink = gst_element_factory_make(name, nullptr);
    if (sink == nullptr) {
      continue;
    }
    const GstStateChangeReturn r = gst_element_set_state(sink, GST_STATE_READY);
    gst_element_set_state(sink, GST_STATE_NULL);
    if (r != GST_STATE_CHANGE_FAILURE) {
      return sink;
    }
    gst_object_ref_sink(sink);
    gst_object_unref(sink);
  }
  GstElement* fake = gst_element_factory_make("fakesink", nullptr);
  if (fake != nullptr) {
    g_object_set(fake, "sync", TRUE, nullptr);
  }
  return fake;
}

struct FrameStore {
  std::mutex mu;
  std::vector<uint8_t> staging;
  std::vector<uint8_t> front;
  uint32_t staging_w = 0;
  uint32_t staging_h = 0;
  uint32_t front_w = 0;
  uint32_t front_h = 0;
  bool dirty = false;
};

}  // namespace

struct _BurrowVideoTexture {
  FlPixelBufferTexture parent_instance;
  FrameStore* store;
};

G_DECLARE_FINAL_TYPE(BurrowVideoTexture,
                     burrow_video_texture,
                     BURROW,
                     VIDEO_TEXTURE,
                     FlPixelBufferTexture)

G_DEFINE_TYPE(BurrowVideoTexture,
              burrow_video_texture,
              fl_pixel_buffer_texture_get_type())

static gboolean burrow_video_texture_copy_pixels(FlPixelBufferTexture* texture,
                                                 const uint8_t** buffer,
                                                 uint32_t* width,
                                                 uint32_t* height,
                                                 GError** error) {
  (void)error;
  BurrowVideoTexture* self = BURROW_VIDEO_TEXTURE(texture);
  if (self == nullptr || self->store == nullptr) {
    return FALSE;
  }
  FrameStore* s = self->store;
  {
    std::lock_guard<std::mutex> lock(s->mu);
    if (s->dirty) {
      s->front.swap(s->staging);
      s->front_w = s->staging_w;
      s->front_h = s->staging_h;
      s->dirty = false;
    }
  }
  if (s->front.empty() || s->front_w == 0 || s->front_h == 0) {
    return FALSE;
  }
  *buffer = s->front.data();
  *width = s->front_w;
  *height = s->front_h;
  return TRUE;
}

static void burrow_video_texture_finalize(GObject* object) {
  BurrowVideoTexture* self = BURROW_VIDEO_TEXTURE(object);
  delete self->store;
  self->store = nullptr;
  G_OBJECT_CLASS(burrow_video_texture_parent_class)->finalize(object);
}

static void burrow_video_texture_class_init(BurrowVideoTextureClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = burrow_video_texture_finalize;
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      burrow_video_texture_copy_pixels;
}

static void burrow_video_texture_init(BurrowVideoTexture* self) {
  self->store = new FrameStore();
}

namespace {

struct MediaHub;

struct VideoInstance {
  int64_t id = 0;
  GstElement* pipeline = nullptr;
  GstElement* appsink = nullptr;
  BurrowVideoTexture* texture = nullptr;
  FlTextureRegistrar* registrar = nullptr;
  int64_t texture_id = 0;
  guint bus_watch_id = 0;
  gulong sample_handler_id = 0;
  gulong preroll_handler_id = 0;
  int width() const { return width_.load(std::memory_order_relaxed); }
  int height() const { return height_.load(std::memory_order_relaxed); }
  std::atomic<int> width_{0};
  std::atomic<int> height_{0};
  gint64 duration_ms = 0;
  double speed = 1.0;
  double volume = 1.0;
  bool looping = false;
  bool playing = false;
  bool completed = false;
  bool initial_applied = false;
  bool texture_registered = false;
  std::atomic<bool> alive{true};
  std::weak_ptr<MediaHub> hub;
};

struct WeakVideo {
  std::weak_ptr<VideoInstance> inst;
};

void delete_weak_video(gpointer data) {
  delete static_cast<WeakVideo*>(data);
}

struct MediaHub {
  std::atomic<bool> alive{true};
  FlMethodChannel* voice_channel = nullptr;
  FlMethodChannel* video_channel = nullptr;
  FlTextureRegistrar* registrar = nullptr;

  // Голосовой плеер (один экземпляр на приложение).
  GstElement* voice_pipeline = nullptr;
  guint voice_bus_id = 0;
  guint voice_tick_id = 0;
  double voice_speed = 1.0;
  gint64 voice_pending_pos_ms = 0;
  gint64 voice_duration_ms = 0;
  bool voice_target_playing = true;
  bool voice_initial_applied = false;
  bool voice_playing = false;
  bool voice_ended = false;

  // Видеоплееры (кружки + встроенный просмотр видео).
  int64_t next_video_id = 1;
  std::map<int64_t, std::shared_ptr<VideoInstance>> videos;
  guint video_tick_id = 0;
};

struct WeakHub {
  std::weak_ptr<MediaHub> hub;
};

void delete_weak_hub(gpointer data) {
  delete static_cast<WeakHub*>(data);
}

void emit_voice(MediaHub* h, const char* method, FlValue* arg) {
  if (h == nullptr || !h->alive || h->voice_channel == nullptr) {
    return;
  }
  fl_method_channel_invoke_method(h->voice_channel, method, arg, nullptr,
                                  nullptr, nullptr);
}

void emit_video_state(MediaHub* h,
                      VideoInstance* v,
                      const char* error_msg = nullptr) {
  if (h == nullptr || !h->alive || h->video_channel == nullptr || v == nullptr ||
      !v->alive) {
    return;
  }
  gint64 pos_ms = 0;
  if (v->pipeline != nullptr) {
    gint64 pos_ns = 0;
    if (gst_element_query_position(v->pipeline, GST_FORMAT_TIME, &pos_ns) &&
        pos_ns >= 0) {
      pos_ms = pos_ns / GST_MSECOND;
    }
    gint64 dur_ns = 0;
    if (gst_element_query_duration(v->pipeline, GST_FORMAT_TIME, &dur_ns) &&
        dur_ns > 0) {
      v->duration_ms = dur_ns / GST_MSECOND;
    }
  }
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "id", fl_value_new_int(v->id));
  fl_value_set_string_take(map, "playing",
                           fl_value_new_bool(v->playing ? TRUE : FALSE));
  fl_value_set_string_take(map, "positionMs", fl_value_new_int(pos_ms));
  fl_value_set_string_take(map, "durationMs", fl_value_new_int(v->duration_ms));
  fl_value_set_string_take(map, "width", fl_value_new_int(v->width()));
  fl_value_set_string_take(map, "height", fl_value_new_int(v->height()));
  fl_value_set_string_take(map, "completed",
                           fl_value_new_bool(v->completed ? TRUE : FALSE));
  if (error_msg != nullptr) {
    fl_value_set_string_take(map, "error", fl_value_new_string(error_msg));
  }
  fl_method_channel_invoke_method(h->video_channel, "state", map, nullptr,
                                  nullptr, nullptr);
}

bool apply_rate_seek(GstElement* pipeline, double speed, gint64 pos_ms) {
  if (pipeline == nullptr) {
    return false;
  }
  const double rate = clamp_speed(speed);
  const gint64 pos_ns = std::max<gint64>(0, pos_ms) * GST_MSECOND;
  return gst_element_seek(
             pipeline, rate, GST_FORMAT_TIME,
             static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH |
                                       GST_SEEK_FLAG_ACCURATE),
             GST_SEEK_TYPE_SET, pos_ns, GST_SEEK_TYPE_NONE,
             GST_CLOCK_TIME_NONE) == TRUE;
}

void release_voice_pipeline(MediaHub* h) {
  if (h == nullptr) {
    return;
  }
  if (h->voice_tick_id != 0) {
    g_source_remove(h->voice_tick_id);
    h->voice_tick_id = 0;
  }
  if (h->voice_bus_id != 0) {
    g_source_remove(h->voice_bus_id);
    h->voice_bus_id = 0;
  }
  if (h->voice_pipeline != nullptr) {
    gst_element_set_state(h->voice_pipeline, GST_STATE_NULL);
    gst_object_unref(h->voice_pipeline);
    h->voice_pipeline = nullptr;
  }
  h->voice_playing = false;
  h->voice_initial_applied = false;
  h->voice_ended = false;
  h->voice_duration_ms = 0;
}

void release_video_instance(const std::shared_ptr<VideoInstance>& v) {
  if (!v || !v->alive) {
    return;
  }
  v->alive = false;
  if (v->appsink != nullptr) {
    if (v->sample_handler_id != 0) {
      g_signal_handler_disconnect(v->appsink, v->sample_handler_id);
      v->sample_handler_id = 0;
    }
    if (v->preroll_handler_id != 0) {
      g_signal_handler_disconnect(v->appsink, v->preroll_handler_id);
      v->preroll_handler_id = 0;
    }
  }
  g_clear_object(&v->appsink);
  if (v->bus_watch_id != 0) {
    g_source_remove(v->bus_watch_id);
    v->bus_watch_id = 0;
  }
  if (v->pipeline != nullptr) {
    gst_element_set_state(v->pipeline, GST_STATE_NULL);
    gst_object_unref(v->pipeline);
    v->pipeline = nullptr;
  }
  if (v->registrar != nullptr && v->texture != nullptr) {
    if (v->texture_registered) {
      fl_texture_registrar_unregister_texture(v->registrar,
                                              FL_TEXTURE(v->texture));
      v->texture_registered = false;
    }
  }
  g_clear_object(&v->texture);
  v->registrar = nullptr;
}

void destroy_hub_holder(gpointer data) {
  auto* holder = static_cast<std::shared_ptr<MediaHub>*>(data);
  if (holder != nullptr && *holder) {
    MediaHub* h = holder->get();
    h->alive.store(false);
    release_voice_pipeline(h);
    if (h->video_tick_id != 0) {
      g_source_remove(h->video_tick_id);
      h->video_tick_id = 0;
    }
    for (auto it = h->videos.begin(); it != h->videos.end(); ++it) {
      release_video_instance(it->second);
    }
    h->videos.clear();
    g_clear_object(&h->voice_channel);
    g_clear_object(&h->video_channel);
    g_clear_object(&h->registrar);
  }
  delete holder;
}

gboolean voice_tick_cb(gpointer user_data) {
  auto* w = static_cast<WeakHub*>(user_data);
  std::shared_ptr<MediaHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive || h->voice_pipeline == nullptr) {
    if (h) {
      h->voice_tick_id = 0;
    }
    return G_SOURCE_REMOVE;
  }
  if (!h->voice_playing) {
    h->voice_tick_id = 0;
    return G_SOURCE_REMOVE;
  }
  gint64 pos_ns = 0;
  if (gst_element_query_position(h->voice_pipeline, GST_FORMAT_TIME, &pos_ns) &&
      pos_ns >= 0) {
    g_autoptr(FlValue) val = fl_value_new_int(pos_ns / GST_MSECOND);
    emit_voice(h.get(), "position", val);
  }
  return G_SOURCE_CONTINUE;
}

void ensure_voice_ticker(const std::shared_ptr<MediaHub>& h) {
  if (h->voice_playing && h->voice_tick_id == 0) {
    h->voice_tick_id = g_timeout_add_full(G_PRIORITY_DEFAULT, 100, voice_tick_cb,
                                          new WeakHub{h}, delete_weak_hub);
  } else if (!h->voice_playing && h->voice_tick_id != 0) {
    g_source_remove(h->voice_tick_id);
    h->voice_tick_id = 0;
  }
}

gboolean voice_bus_cb(GstBus* bus, GstMessage* msg, gpointer user_data) {
  (void)bus;
  auto* w = static_cast<WeakHub*>(user_data);
  std::shared_ptr<MediaHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive.load() || h->voice_pipeline == nullptr) {
    if (h) h->voice_bus_id = 0;
    return G_SOURCE_REMOVE;
  }

  switch (GST_MESSAGE_TYPE(msg)) {
    case GST_MESSAGE_ASYNC_DONE: {
      gint64 dur_ns = 0;
      if (gst_element_query_duration(h->voice_pipeline, GST_FORMAT_TIME,
                                     &dur_ns) &&
          dur_ns > 0) {
        h->voice_duration_ms = dur_ns / GST_MSECOND;
        g_autoptr(FlValue) val = fl_value_new_int(h->voice_duration_ms);
        emit_voice(h.get(), "duration", val);
      }
      if (!h->voice_initial_applied) {
        h->voice_initial_applied = true;
        if (h->voice_pending_pos_ms > 0 ||
            std::fabs(h->voice_speed - 1.0) > 0.001) {
          apply_rate_seek(h->voice_pipeline, h->voice_speed,
                          h->voice_pending_pos_ms);
        }
        if (h->voice_target_playing) {
          gst_element_set_state(h->voice_pipeline, GST_STATE_PLAYING);
        }
      }
      break;
    }
    case GST_MESSAGE_STATE_CHANGED: {
      if (GST_MESSAGE_SRC(msg) == GST_OBJECT(h->voice_pipeline)) {
        GstState old_st = GST_STATE_NULL;
        GstState new_st = GST_STATE_NULL;
        gst_message_parse_state_changed(msg, &old_st, &new_st, nullptr);
        const bool now_playing = (new_st == GST_STATE_PLAYING);
        if (now_playing != h->voice_playing) {
          h->voice_playing = now_playing;
          ensure_voice_ticker(h);
          g_autoptr(FlValue) st = fl_value_new_bool(now_playing ? TRUE : FALSE);
          emit_voice(h.get(), "state", st);
        }
      }
      break;
    }
    case GST_MESSAGE_EOS: {
      h->voice_playing = false;
      h->voice_ended = true;
      ensure_voice_ticker(h);
      g_autoptr(FlValue) st = fl_value_new_bool(FALSE);
      emit_voice(h.get(), "state", st);
      emit_voice(h.get(), "complete", nullptr);
      break;
    }
    case GST_MESSAGE_ERROR: {
      GError* err = nullptr;
      gst_message_parse_error(msg, &err, nullptr);
      std::string text =
          (err != nullptr && err->message != nullptr) ? err->message : "playback error";
      if (err != nullptr) {
        g_error_free(err);
      }
      release_voice_pipeline(h.get());
      g_autoptr(FlValue) ev = fl_value_new_string(text.c_str());
      emit_voice(h.get(), "error", ev);
      break;
    }
    default:
      break;
  }
  return G_SOURCE_CONTINUE;
}

void voice_method_call_cb(FlMethodChannel* channel,
                          FlMethodCall* method_call,
                          gpointer user_data) {
  (void)channel;
  auto* w = static_cast<WeakHub*>(user_data);
  std::shared_ptr<MediaHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive) {
    fl_method_call_respond_error(method_call, "disposed", "engine disposed",
                                 nullptr, nullptr);
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (std::strcmp(method, "play") == 0) {
    const char* path = "";
    gint64 pos_ms = 0;
    double speed = 1.0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* p = fl_value_lookup_string(args, "path");
      if (p != nullptr && fl_value_get_type(p) == FL_VALUE_TYPE_STRING) {
        path = fl_value_get_string(p);
      }
      FlValue* pos = fl_value_lookup_string(args, "positionMs");
      if (pos != nullptr && fl_value_get_type(pos) == FL_VALUE_TYPE_INT) {
        pos_ms = std::max<gint64>(0, fl_value_get_int(pos));
      }
      FlValue* sp = fl_value_lookup_string(args, "speed");
      if (sp != nullptr) {
        if (fl_value_get_type(sp) == FL_VALUE_TYPE_FLOAT) {
          speed = fl_value_get_float(sp);
        } else if (fl_value_get_type(sp) == FL_VALUE_TYPE_INT) {
          speed = static_cast<double>(fl_value_get_int(sp));
        }
      }
    }
    if (path[0] == '\0' || !g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
      release_voice_pipeline(h.get());
      fl_method_call_respond_error(method_call, "missing", "file not found",
                                   nullptr, nullptr);
      return;
    }

    release_voice_pipeline(h.get());
    GstElement* playbin = gst_element_factory_make("playbin", "burrow_voice");
    if (playbin == nullptr) {
      fl_method_call_respond_error(method_call, "unsupported",
                                   "playbin unavailable", nullptr, nullptr);
      return;
    }
    g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
    if (uri == nullptr) {
      gst_object_unref(playbin);
      fl_method_call_respond_error(method_call, "invalid_path", "bad path",
                                   nullptr, nullptr);
      return;
    }
    g_object_set(playbin, "uri", uri, nullptr);
    GstElement* fake_video = gst_element_factory_make("fakesink", nullptr);
    if (fake_video != nullptr) {
      g_object_set(playbin, "video-sink", fake_video, nullptr);
    }
    if (GstElement* audio_sink = build_safe_audio_sink()) {
      g_object_set(playbin, "audio-sink", audio_sink, nullptr);
    }
    GstElement* audio_filter = build_scaletempo_filter();
    if (audio_filter != nullptr) {
      g_object_set(playbin, "audio-filter", audio_filter, nullptr);
    }

    h->voice_pipeline = playbin;
    h->voice_speed = clamp_speed(speed);
    h->voice_pending_pos_ms = pos_ms;
    h->voice_target_playing = true;
    h->voice_initial_applied = false;
    h->voice_ended = false;
    h->voice_playing = false;

    GstBus* bus = gst_element_get_bus(playbin);
    h->voice_bus_id =
        gst_bus_add_watch_full(bus, G_PRIORITY_DEFAULT, voice_bus_cb,
                               new WeakHub{h}, delete_weak_hub);
    gst_object_unref(bus);

    const GstStateChangeReturn ret =
        gst_element_set_state(playbin, GST_STATE_PAUSED);
    if (ret == GST_STATE_CHANGE_FAILURE) {
      release_voice_pipeline(h.get());
      fl_method_call_respond_error(method_call, "unsupported",
                                   "failed to start pipeline", nullptr,
                                   nullptr);
      return;
    }
    g_autoptr(FlValue) res = fl_value_new_bool(TRUE);
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "pause") == 0) {
    h->voice_target_playing = false;
    if (h->voice_pipeline != nullptr) {
      gst_element_set_state(h->voice_pipeline, GST_STATE_PAUSED);
    }
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "resume") == 0) {
    h->voice_target_playing = true;
    if (h->voice_pipeline != nullptr) {
      if (h->voice_ended) {
        h->voice_ended = false;
        apply_rate_seek(h->voice_pipeline, h->voice_speed, 0);
      }
      gst_element_set_state(h->voice_pipeline, GST_STATE_PLAYING);
    }
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "seek") == 0) {
    gint64 pos_ms = 0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* pos = fl_value_lookup_string(args, "positionMs");
      if (pos != nullptr && fl_value_get_type(pos) == FL_VALUE_TYPE_INT) {
        pos_ms = std::max<gint64>(0, fl_value_get_int(pos));
      }
    }
    h->voice_ended = false;
    h->voice_pending_pos_ms = pos_ms;
    if (h->voice_pipeline != nullptr && h->voice_initial_applied) {
      apply_rate_seek(h->voice_pipeline, h->voice_speed, pos_ms);
    }
    g_autoptr(FlValue) p = fl_value_new_int(pos_ms);
    emit_voice(h.get(), "position", p);
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "setSpeed") == 0) {
    double speed = 1.0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* sp = fl_value_lookup_string(args, "speed");
      if (sp != nullptr) {
        if (fl_value_get_type(sp) == FL_VALUE_TYPE_FLOAT) {
          speed = fl_value_get_float(sp);
        } else if (fl_value_get_type(sp) == FL_VALUE_TYPE_INT) {
          speed = static_cast<double>(fl_value_get_int(sp));
        }
      }
    }
    h->voice_speed = clamp_speed(speed);
    if (h->voice_pipeline != nullptr && h->voice_initial_applied) {
      gint64 pos_ns = 0;
      gint64 pos_ms = 0;
      if (gst_element_query_position(h->voice_pipeline, GST_FORMAT_TIME,
                                     &pos_ns) &&
          pos_ns >= 0) {
        pos_ms = pos_ns / GST_MSECOND;
      }
      apply_rate_seek(h->voice_pipeline, h->voice_speed, pos_ms);
    }
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "stop") == 0) {
    release_voice_pipeline(h.get());
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

// ───────────────────────── Встроенный видеоплеер ─────────────────────────

gboolean mark_video_frame_idle(gpointer user_data) {
  auto* w = static_cast<WeakVideo*>(user_data);
  std::shared_ptr<VideoInstance> v = w != nullptr ? w->inst.lock() : nullptr;
  if (v && v->alive && v->registrar != nullptr && v->texture != nullptr) {
    fl_texture_registrar_mark_texture_frame_available(v->registrar,
                                                      FL_TEXTURE(v->texture));
  }
  return G_SOURCE_REMOVE;
}

GstFlowReturn handle_video_sample(GstSample* sample,
                                  const std::shared_ptr<VideoInstance>& v) {
  if (sample == nullptr) {
    return GST_FLOW_OK;
  }
  if (!v || !v->alive || v->texture == nullptr || v->texture->store == nullptr) {
    gst_sample_unref(sample);
    return GST_FLOW_OK;
  }
  GstCaps* caps = gst_sample_get_caps(sample);
  GstBuffer* buf = gst_sample_get_buffer(sample);
  GstVideoInfo info;
  if (caps != nullptr && buf != nullptr &&
      gst_video_info_from_caps(&info, caps)) {
    GstVideoFrame frame;
    if (gst_video_frame_map(&frame, &info, buf, GST_MAP_READ)) {
      const uint32_t w_px =
          static_cast<uint32_t>(GST_VIDEO_FRAME_WIDTH(&frame));
      const uint32_t h_px =
          static_cast<uint32_t>(GST_VIDEO_FRAME_HEIGHT(&frame));
      const int stride = GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0);
      const uint8_t* src =
          static_cast<const uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0));
      if (w_px > 0 && h_px > 0 && src != nullptr &&
          stride >= static_cast<int>(w_px * 4u)) {
        FrameStore* store = v->texture->store;
        {
          std::lock_guard<std::mutex> lock(store->mu);
          const size_t row_bytes = static_cast<size_t>(w_px) * 4u;
          store->staging.resize(row_bytes * static_cast<size_t>(h_px));
          for (uint32_t y = 0; y < h_px; ++y) {
            std::memcpy(store->staging.data() + static_cast<size_t>(y) * row_bytes,
                        src + static_cast<size_t>(y) * static_cast<size_t>(stride),
                        row_bytes);
          }
          store->staging_w = w_px;
          store->staging_h = h_px;
          store->dirty = true;
        }
        v->width_.store(static_cast<int>(w_px), std::memory_order_relaxed);
        v->height_.store(static_cast<int>(h_px), std::memory_order_relaxed);
        g_idle_add_full(G_PRIORITY_HIGH_IDLE, mark_video_frame_idle,
                        new WeakVideo{v}, delete_weak_video);
      }
      gst_video_frame_unmap(&frame);
    }
  }
  gst_sample_unref(sample);
  return GST_FLOW_OK;
}

GstFlowReturn on_new_video_sample(GstAppSink* appsink, gpointer user_data) {
  auto* w = static_cast<WeakVideo*>(user_data);
  std::shared_ptr<VideoInstance> v = w != nullptr ? w->inst.lock() : nullptr;
  return handle_video_sample(gst_app_sink_pull_sample(appsink), v);
}

GstFlowReturn on_new_video_preroll(GstAppSink* appsink, gpointer user_data) {
  auto* w = static_cast<WeakVideo*>(user_data);
  std::shared_ptr<VideoInstance> v = w != nullptr ? w->inst.lock() : nullptr;
  return handle_video_sample(gst_app_sink_pull_preroll(appsink), v);
}

gboolean video_tick_cb(gpointer user_data) {
  auto* w = static_cast<WeakHub*>(user_data);
  std::shared_ptr<MediaHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive) {
    return G_SOURCE_REMOVE;
  }
  bool any_playing = false;
  for (auto it = h->videos.begin(); it != h->videos.end(); ++it) {
    const auto& v = it->second;
    if (v && v->alive && v->playing) {
      any_playing = true;
      emit_video_state(h.get(), v.get());
    }
  }
  if (!any_playing) {
    h->video_tick_id = 0;
    return G_SOURCE_REMOVE;
  }
  return G_SOURCE_CONTINUE;
}

void ensure_video_ticker(const std::shared_ptr<MediaHub>& h) {
  bool any_playing = false;
  for (auto it = h->videos.begin(); it != h->videos.end(); ++it) {
    if (it->second && it->second->alive && it->second->playing) {
      any_playing = true;
      break;
    }
  }
  if (any_playing && h->video_tick_id == 0) {
    h->video_tick_id = g_timeout_add_full(G_PRIORITY_DEFAULT, 100, video_tick_cb,
                                          new WeakHub{h}, delete_weak_hub);
  }
}

gboolean video_bus_cb(GstBus* bus, GstMessage* msg, gpointer user_data) {
  (void)bus;
  auto* w = static_cast<WeakVideo*>(user_data);
  std::shared_ptr<VideoInstance> v = w != nullptr ? w->inst.lock() : nullptr;
  if (!v || !v->alive.load() || v->pipeline == nullptr) {
    if (v) v->bus_watch_id = 0;
    return G_SOURCE_REMOVE;
  }
  std::shared_ptr<MediaHub> h = v->hub.lock();
  if (!h || !h->alive.load()) {
    v->bus_watch_id = 0;
    return G_SOURCE_REMOVE;
  }

  switch (GST_MESSAGE_TYPE(msg)) {
    case GST_MESSAGE_ASYNC_DONE: {
      if (!v->initial_applied) {
        v->initial_applied = true;
        if (std::fabs(v->speed - 1.0) > 0.001) {
          apply_rate_seek(v->pipeline, v->speed, 0);
        }
      }
      emit_video_state(h.get(), v.get());
      break;
    }
    case GST_MESSAGE_STATE_CHANGED: {
      if (GST_MESSAGE_SRC(msg) == GST_OBJECT(v->pipeline)) {
        GstState old_st = GST_STATE_NULL;
        GstState new_st = GST_STATE_NULL;
        gst_message_parse_state_changed(msg, &old_st, &new_st, nullptr);
        const bool now_playing = (new_st == GST_STATE_PLAYING);
        if (now_playing != v->playing) {
          v->playing = now_playing;
          if (now_playing) {
            v->completed = false;
          }
          ensure_video_ticker(h);
          emit_video_state(h.get(), v.get());
        }
      }
      break;
    }
    case GST_MESSAGE_EOS: {
      if (v->looping) {
        v->completed = false;
        apply_rate_seek(v->pipeline, v->speed, 0);
        gst_element_set_state(v->pipeline, GST_STATE_PLAYING);
      } else {
        v->playing = false;
        v->completed = true;
        gst_element_set_state(v->pipeline, GST_STATE_PAUSED);
        emit_video_state(h.get(), v.get());
      }
      break;
    }
    case GST_MESSAGE_ERROR: {
      GError* err = nullptr;
      gst_message_parse_error(msg, &err, nullptr);
      std::string text =
          (err != nullptr && err->message != nullptr) ? err->message : "video error";
      if (err != nullptr) {
        g_error_free(err);
      }
      v->playing = false;
      emit_video_state(h.get(), v.get(), text.c_str());
      break;
    }
    default:
      break;
  }
  return G_SOURCE_CONTINUE;
}

int64_t read_int64_arg(FlValue* map, const char* key, int64_t def = 0) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return def;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(v);
  }
  return def;
}

double read_double_arg(FlValue* map, const char* key, double def = 1.0) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return def;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v != nullptr) {
    if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT) {
      return fl_value_get_float(v);
    }
    if (fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
      return static_cast<double>(fl_value_get_int(v));
    }
  }
  return def;
}

bool read_bool_arg(FlValue* map, const char* key, bool def = false) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return def;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL) {
    return fl_value_get_bool(v) == TRUE;
  }
  return def;
}

void video_method_call_cb(FlMethodChannel* channel,
                          FlMethodCall* method_call,
                          gpointer user_data) {
  (void)channel;
  auto* w = static_cast<WeakHub*>(user_data);
  std::shared_ptr<MediaHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive) {
    fl_method_call_respond_error(method_call, "disposed", "engine disposed",
                                 nullptr, nullptr);
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (std::strcmp(method, "create") == 0) {
    const char* path = "";
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* p = fl_value_lookup_string(args, "path");
      if (p != nullptr && fl_value_get_type(p) == FL_VALUE_TYPE_STRING) {
        path = fl_value_get_string(p);
      }
    }
    if (path[0] == '\0' || !g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
      fl_method_call_respond_error(method_call, "missing", "file not found",
                                   nullptr, nullptr);
      return;
    }
    g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
    if (uri == nullptr) {
      fl_method_call_respond_error(method_call, "invalid_path", "bad path",
                                   nullptr, nullptr);
      return;
    }

    GstElement* playbin = gst_element_factory_make("playbin", nullptr);
    GstElementFactory* flip_fac = gst_element_factory_find("videoflip");
    const bool has_flip = flip_fac != nullptr;
    if (flip_fac != nullptr) gst_object_unref(flip_fac);
    const char* plain_desc =
        "videoscale ! videoconvert ! "
        "video/x-raw,format=RGBA,pixel-aspect-ratio=1/1 ! "
        "appsink name=vsink sync=true max-buffers=2 drop=true";
    const char* flip_desc =
        "videoflip video-direction=auto ! videoscale ! videoconvert ! "
        "video/x-raw,format=RGBA,pixel-aspect-ratio=1/1 ! "
        "appsink name=vsink sync=true max-buffers=2 drop=true";
    GstElement* vsink_bin = gst_parse_bin_from_description(
        has_flip ? flip_desc : plain_desc, TRUE, nullptr);
    if (vsink_bin == nullptr && has_flip) {
      vsink_bin = gst_parse_bin_from_description(plain_desc, TRUE, nullptr);
    }
    if (playbin == nullptr || vsink_bin == nullptr) {
      if (playbin != nullptr) gst_object_unref(playbin);
      if (vsink_bin != nullptr) gst_object_unref(vsink_bin);
      fl_method_call_respond_error(method_call, "unsupported",
                                   "gstreamer pipeline unavailable", nullptr,
                                   nullptr);
      return;
    }

    GstElement* appsink = gst_bin_get_by_name(GST_BIN(vsink_bin), "vsink");
    if (appsink == nullptr) {
      gst_object_unref(playbin);
      gst_object_unref(vsink_bin);
      fl_method_call_respond_error(method_call, "unsupported",
                                   "appsink missing", nullptr, nullptr);
      return;
    }

    auto inst = std::make_shared<VideoInstance>();
    inst->id = h->next_video_id++;
    inst->hub = h;
    inst->pipeline = playbin;
    inst->appsink = appsink;
    inst->looping = read_bool_arg(args, "looping", false);
    inst->volume = read_bool_arg(args, "muted", false) ? 0.0 : 1.0;
    inst->speed = clamp_speed(read_double_arg(args, "speed", 1.0));
    inst->registrar = h->registrar;
    inst->texture = BURROW_VIDEO_TEXTURE(
        g_object_new(burrow_video_texture_get_type(), nullptr));

    if (!fl_texture_registrar_register_texture(inst->registrar,
                                               FL_TEXTURE(inst->texture))) {
      gst_object_unref(vsink_bin);
      release_video_instance(inst);
      fl_method_call_respond_error(method_call, "texture_error",
                                   "failed to register texture", nullptr,
                                   nullptr);
      return;
    }
    inst->texture_registered = true;
    inst->texture_id = fl_texture_get_id(FL_TEXTURE(inst->texture));

    g_object_set(playbin, "uri", uri, "video-sink", vsink_bin, "volume",
                 inst->volume, nullptr);
    if (GstElement* audio_sink = build_safe_audio_sink()) {
      g_object_set(playbin, "audio-sink", audio_sink, nullptr);
    }
    GstElement* audio_filter = build_scaletempo_filter();
    if (audio_filter != nullptr) {
      g_object_set(playbin, "audio-filter", audio_filter, nullptr);
    }

    g_object_set(appsink, "emit-signals", TRUE, nullptr);
    inst->sample_handler_id = g_signal_connect_data(
        appsink, "new-sample", G_CALLBACK(on_new_video_sample),
        new WeakVideo{inst},
        [](gpointer data, GClosure* closure) {
          (void)closure;
          delete_weak_video(data);
        },
        static_cast<GConnectFlags>(0));
    inst->preroll_handler_id = g_signal_connect_data(
        appsink, "new-preroll", G_CALLBACK(on_new_video_preroll),
        new WeakVideo{inst},
        [](gpointer data, GClosure* closure) {
          (void)closure;
          delete_weak_video(data);
        },
        static_cast<GConnectFlags>(0));

    GstBus* bus = gst_element_get_bus(playbin);
    inst->bus_watch_id =
        gst_bus_add_watch_full(bus, G_PRIORITY_DEFAULT, video_bus_cb,
                               new WeakVideo{inst}, delete_weak_video);
    gst_object_unref(bus);

    gst_element_set_state(playbin, GST_STATE_PAUSED);
    // Недолго ждём preroll (до 1500 мс), чтобы сразу вернуть width/height/durationMs.
    gst_element_get_state(playbin, nullptr, nullptr, 1500 * GST_MSECOND);
    gint64 dur_ns = 0;
    if (gst_element_query_duration(playbin, GST_FORMAT_TIME, &dur_ns) &&
        dur_ns > 0) {
      inst->duration_ms = dur_ns / GST_MSECOND;
    }
    GstPad* vpad = gst_element_get_static_pad(appsink, "sink");
    if (vpad != nullptr) {
      GstCaps* caps = gst_pad_get_current_caps(vpad);
      if (caps != nullptr) {
        GstVideoInfo info;
        if (gst_video_info_from_caps(&info, caps)) {
          inst->width_.store(GST_VIDEO_INFO_WIDTH(&info),
                             std::memory_order_relaxed);
          inst->height_.store(GST_VIDEO_INFO_HEIGHT(&info),
                              std::memory_order_relaxed);
        }
        gst_caps_unref(caps);
      }
      gst_object_unref(vpad);
    }

    h->videos[inst->id] = inst;
    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "id", fl_value_new_int(inst->id));
    fl_value_set_string_take(res, "textureId",
                             fl_value_new_int(inst->texture_id));
    fl_value_set_string_take(res, "width", fl_value_new_int(inst->width()));
    fl_value_set_string_take(res, "height", fl_value_new_int(inst->height()));
    fl_value_set_string_take(res, "durationMs",
                             fl_value_new_int(inst->duration_ms));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  const int64_t id = read_int64_arg(args, "id", 0);
  auto it = h->videos.find(id);
  if (it == h->videos.end() || !it->second || !it->second->alive) {
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }
  const std::shared_ptr<VideoInstance> v = it->second;

  if (std::strcmp(method, "play") == 0) {
    if (v->completed) {
      v->completed = false;
      apply_rate_seek(v->pipeline, v->speed, 0);
    }
    gst_element_set_state(v->pipeline, GST_STATE_PLAYING);
  } else if (std::strcmp(method, "pause") == 0) {
    gst_element_set_state(v->pipeline, GST_STATE_PAUSED);
  } else if (std::strcmp(method, "seek") == 0) {
    const gint64 pos_ms = std::max<gint64>(0, read_int64_arg(args, "positionMs", 0));
    v->completed = false;
    apply_rate_seek(v->pipeline, v->speed, pos_ms);
    emit_video_state(h.get(), v.get());
  } else if (std::strcmp(method, "setSpeed") == 0) {
    v->speed = clamp_speed(read_double_arg(args, "speed", 1.0));
    if (v->initial_applied) {
      gint64 pos_ns = 0;
      gint64 pos_ms = 0;
      if (gst_element_query_position(v->pipeline, GST_FORMAT_TIME, &pos_ns) &&
          pos_ns >= 0) {
        pos_ms = pos_ns / GST_MSECOND;
      }
      apply_rate_seek(v->pipeline, v->speed, pos_ms);
    }
  } else if (std::strcmp(method, "setVolume") == 0) {
    v->volume = std::max(0.0, std::min(1.0, read_double_arg(args, "volume", 1.0)));
    if (v->pipeline != nullptr) {
      g_object_set(v->pipeline, "volume", v->volume, nullptr);
    }
  } else if (std::strcmp(method, "setLooping") == 0) {
    v->looping = read_bool_arg(args, "looping", false);
  } else if (std::strcmp(method, "dispose") == 0) {
    h->videos.erase(it);
    release_video_instance(v);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }

  g_autoptr(FlValue) res = fl_value_new_null();
  fl_method_call_respond_success(method_call, res, nullptr);
}

}  // namespace

void burrow_media_player_channel_register(FlEngine* engine, GObject* owner) {
  gst_init_check(nullptr, nullptr, nullptr);
  if (GstRegistry* reg = gst_registry_get()) {
    if (GstPluginFeature* openal = gst_registry_find_feature(
            reg, "openalsink", GST_TYPE_ELEMENT_FACTORY)) {
      gst_plugin_feature_set_rank(openal, GST_RANK_NONE);
      gst_object_unref(openal);
    }
  }

  auto hub = std::make_shared<MediaHub>();
  hub->registrar =
      FL_TEXTURE_REGISTRAR(g_object_ref(fl_engine_get_texture_registrar(engine)));

  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) voice_codec = fl_standard_method_codec_new();
  hub->voice_channel = fl_method_channel_new(
      messenger, "burrow/voice", FL_METHOD_CODEC(voice_codec));
  fl_method_channel_set_method_call_handler(
      hub->voice_channel, voice_method_call_cb, new WeakHub{hub},
      delete_weak_hub);

  g_autoptr(FlStandardMethodCodec) video_codec = fl_standard_method_codec_new();
  hub->video_channel = fl_method_channel_new(
      messenger, "burrow/media_player", FL_METHOD_CODEC(video_codec));
  fl_method_channel_set_method_call_handler(
      hub->video_channel, video_method_call_cb, new WeakHub{hub},
      delete_weak_hub);

  g_object_set_data_full(owner, "burrow-media-hub",
                         new std::shared_ptr<MediaHub>(hub),
                         destroy_hub_holder);
}
