#include "camera_channel.h"

#include <fcntl.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <gst/video/video.h>
#include <linux/videodev2.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

struct CamFrameStore {
  std::mutex mu;
  std::vector<uint8_t> staging;
  std::vector<uint8_t> front;
  uint32_t staging_w = 0;
  uint32_t staging_h = 0;
  uint32_t front_w = 0;
  uint32_t front_h = 0;
  bool dirty = false;
  bool has_frame = false;
};

struct CamDevice {
  std::string path;
  std::string label;
};

std::vector<CamDevice> scan_v4l2_cameras() {
  std::vector<CamDevice> out;
  for (int idx = 0; idx < 16; ++idx) {
    std::string dev = "/dev/video" + std::to_string(idx);
    int fd = ::open(dev.c_str(), O_RDONLY | O_NONBLOCK);
    if (fd < 0) {
      continue;
    }
    struct v4l2_capability cap;
    std::memset(&cap, 0, sizeof(cap));
    if (::ioctl(fd, VIDIOC_QUERYCAP, &cap) == 0) {
      const uint32_t caps = (cap.capabilities & V4L2_CAP_DEVICE_CAPS) != 0
                                ? cap.device_caps
                                : cap.capabilities;
      const bool capture = (caps & V4L2_CAP_VIDEO_CAPTURE) != 0;
      const bool meta = (caps & V4L2_CAP_META_CAPTURE) != 0;
      if (capture && !meta) {
        CamDevice d;
        d.path = dev;
        const char* raw_name = reinterpret_cast<const char*>(cap.card);
        d.label = (raw_name[0] != '\0') ? std::string(raw_name) : dev;
        out.push_back(d);
      }
    }
    ::close(fd);
  }
  return out;
}

std::string pick_video_encoder() {
  const char* candidates[] = {"x264enc tune=zerolatency speed-preset=veryfast bitrate=900",
                              "openh264enc bitrate=900000",
                              "avenc_h264 bitrate=900000",
                              "avenc_mpeg4 bitrate=900000"};
  const char* factories[] = {"x264enc", "openh264enc", "avenc_h264", "avenc_mpeg4"};
  for (size_t i = 0; i < 4; ++i) {
    GstElementFactory* f = gst_element_factory_find(factories[i]);
    if (f != nullptr) {
      gst_object_unref(f);
      return candidates[i];
    }
  }
  return "";
}

std::vector<std::string> available_audio_sources() {
  std::vector<std::string> out;
  const char* sources[] = {"pipewiresrc", "pulsesrc", "alsasrc", "autoaudiosrc"};
  for (size_t i = 0; i < 4; ++i) {
    GstElementFactory* f = gst_element_factory_find(sources[i]);
    if (f != nullptr) {
      gst_object_unref(f);
      out.emplace_back(sources[i]);
    }
  }
  return out;
}

}  // namespace

struct _BurrowCameraTexture {
  FlPixelBufferTexture parent_instance;
  std::shared_ptr<CamFrameStore>* store_holder;
};

G_DECLARE_FINAL_TYPE(BurrowCameraTexture,
                     burrow_camera_texture,
                     BURROW,
                     CAMERA_TEXTURE,
                     FlPixelBufferTexture)

G_DEFINE_TYPE(BurrowCameraTexture,
              burrow_camera_texture,
              fl_pixel_buffer_texture_get_type())

static gboolean burrow_camera_texture_copy_pixels(FlPixelBufferTexture* texture,
                                                  const uint8_t** buffer,
                                                  uint32_t* width,
                                                  uint32_t* height,
                                                  GError** error) {
  (void)error;
  BurrowCameraTexture* self = BURROW_CAMERA_TEXTURE(texture);
  if (self == nullptr || self->store_holder == nullptr || !(*self->store_holder)) {
    return FALSE;
  }
  CamFrameStore* s = self->store_holder->get();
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

static void burrow_camera_texture_finalize(GObject* object) {
  BurrowCameraTexture* self = BURROW_CAMERA_TEXTURE(object);
  delete self->store_holder;
  self->store_holder = nullptr;
  G_OBJECT_CLASS(burrow_camera_texture_parent_class)->finalize(object);
}

static void burrow_camera_texture_class_init(BurrowCameraTextureClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = burrow_camera_texture_finalize;
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      burrow_camera_texture_copy_pixels;
}

static void burrow_camera_texture_init(BurrowCameraTexture* self) {
  self->store_holder =
      new std::shared_ptr<CamFrameStore>(std::make_shared<CamFrameStore>());
}

namespace {

struct CameraHub {
  std::atomic<bool> alive{true};
  FlMethodChannel* channel = nullptr;
  FlTextureRegistrar* registrar = nullptr;

  GstElement* pipeline = nullptr;
  GstElement* appsink = nullptr;
  gulong sample_sig = 0;
  BurrowCameraTexture* texture = nullptr;
  std::mutex store_mu;
  std::shared_ptr<CamFrameStore> store;
  int64_t texture_id = 0;

  bool recording = false;
  bool mirrored_in_pipeline = false;
  std::string current_device;
  std::string video_path;
  std::chrono::steady_clock::time_point started_at;
  int notified_w = 0;
  int notified_h = 0;
};

struct CamWeak {
  std::weak_ptr<CameraHub> hub;
};

void delete_cam_weak(gpointer data) {
  delete static_cast<CamWeak*>(data);
}

gboolean notify_frame_idle(gpointer user_data) {
  auto* w = static_cast<CamWeak*>(user_data);
  std::shared_ptr<CameraHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (h && h->alive.load() && h->registrar != nullptr && h->texture != nullptr) {
    fl_texture_registrar_mark_texture_frame_available(h->registrar,
                                                      FL_TEXTURE(h->texture));
    if (h->channel != nullptr && h->store) {
      int wpx = 0;
      int hpx = 0;
      {
        std::lock_guard<std::mutex> lock(h->store->mu);
        wpx = static_cast<int>(h->store->staging_w > 0 ? h->store->staging_w
                                                      : h->store->front_w);
        hpx = static_cast<int>(h->store->staging_h > 0 ? h->store->staging_h
                                                      : h->store->front_h);
      }
      if (wpx > 0 && hpx > 0 && (wpx != h->notified_w || hpx != h->notified_h)) {
        h->notified_w = wpx;
        h->notified_h = hpx;
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "textureId",
                                 fl_value_new_int(h->texture_id));
        fl_value_set_string_take(args, "width", fl_value_new_int(wpx));
        fl_value_set_string_take(args, "height", fl_value_new_int(hpx));
        fl_value_set_string_take(args, "rotation", fl_value_new_int(0));
        fl_value_set_string_take(
            args, "mirrored",
            fl_value_new_bool(h->recording && !h->mirrored_in_pipeline));
        fl_method_channel_invoke_method(h->channel, "onPreviewLayout", args,
                                        nullptr, nullptr, nullptr);
      }
    }
  }
  return G_SOURCE_REMOVE;
}

GstFlowReturn on_cam_sample(GstAppSink* sink, gpointer user_data) {
  auto* w = static_cast<CamWeak*>(user_data);
  std::shared_ptr<CameraHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive.load()) {
    return GST_FLOW_OK;
  }
  std::shared_ptr<CamFrameStore> s;
  {
    std::lock_guard<std::mutex> lock(h->store_mu);
    s = h->store;
  }
  if (!s) {
    return GST_FLOW_OK;
  }
  GstSample* sample = gst_app_sink_pull_sample(sink);
  if (sample == nullptr) {
    return GST_FLOW_OK;
  }
  GstCaps* caps = gst_sample_get_caps(sample);
  GstBuffer* buffer = gst_sample_get_buffer(sample);
  if (caps != nullptr && buffer != nullptr) {
    GstVideoInfo info;
    GstVideoFrame frame;
    if (gst_video_info_from_caps(&info, caps) && info.width > 0 &&
        info.height > 0 &&
        gst_video_frame_map(&frame, &info, buffer, GST_MAP_READ)) {
      const uint32_t wpx = static_cast<uint32_t>(GST_VIDEO_FRAME_WIDTH(&frame));
      const uint32_t hpx = static_cast<uint32_t>(GST_VIDEO_FRAME_HEIGHT(&frame));
      const gint raw_stride = GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0);
      const size_t row_bytes = static_cast<size_t>(wpx) * 4u;
      const uint8_t* src_data =
          static_cast<const uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0));
      if (src_data != nullptr && raw_stride > 0 &&
          static_cast<size_t>(raw_stride) >= row_bytes) {
        const size_t src_stride = static_cast<size_t>(raw_stride);
        std::vector<uint8_t> local(row_bytes * static_cast<size_t>(hpx));
        if (src_stride == row_bytes) {
          std::memcpy(local.data(), src_data, local.size());
        } else {
          for (uint32_t y = 0; y < hpx; ++y) {
            std::memcpy(local.data() + static_cast<size_t>(y) * row_bytes,
                        src_data + static_cast<size_t>(y) * src_stride,
                        row_bytes);
          }
        }
        {
          std::lock_guard<std::mutex> lock(s->mu);
          s->staging.swap(local);
          s->staging_w = wpx;
          s->staging_h = hpx;
          s->dirty = true;
          s->has_frame = true;
        }
        g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, notify_frame_idle,
                        new CamWeak{h}, delete_cam_weak);
      }
      gst_video_frame_unmap(&frame);
    }
  }
  gst_sample_unref(sample);
  return GST_FLOW_OK;
}

void stop_session(CameraHub* h, bool send_eos, bool delete_video) {
  if (h == nullptr) return;
  if (h->pipeline != nullptr && send_eos) {
    gst_element_send_event(h->pipeline, gst_event_new_eos());
    GstBus* bus = gst_element_get_bus(h->pipeline);
    if (bus != nullptr) {
      GstMessage* msg = gst_bus_timed_pop_filtered(
          bus, 800 * GST_MSECOND,
          static_cast<GstMessageType>(GST_MESSAGE_EOS | GST_MESSAGE_ERROR));
      if (msg != nullptr) {
        gst_message_unref(msg);
      }
      gst_object_unref(bus);
    }
  }
  if (h->appsink != nullptr && h->sample_sig != 0) {
    g_signal_handler_disconnect(h->appsink, h->sample_sig);
    h->sample_sig = 0;
  }
  g_clear_object(&h->appsink);
  if (h->pipeline != nullptr) {
    gst_element_set_state(h->pipeline, GST_STATE_NULL);
    gst_object_unref(h->pipeline);
    h->pipeline = nullptr;
  }
  {
    std::lock_guard<std::mutex> lock(h->store_mu);
    h->store.reset();
  }
  if (h->registrar != nullptr && h->texture != nullptr) {
    fl_texture_registrar_unregister_texture(h->registrar,
                                            FL_TEXTURE(h->texture));
  }
  g_clear_object(&h->texture);
  h->texture_id = 0;
  if (delete_video && !h->video_path.empty()) {
    ::unlink(h->video_path.c_str());
    h->video_path.clear();
  }
  h->recording = false;
  h->mirrored_in_pipeline = false;
}

bool save_latest_frame_jpeg(CameraHub* h,
                            const std::string& out_path,
                            int* out_w,
                            int* out_h) {
  std::shared_ptr<CamFrameStore> s;
  if (h != nullptr) {
    std::lock_guard<std::mutex> lock(h->store_mu);
    s = h->store;
  }
  if (!s) {
    return false;
  }
  std::vector<uint8_t> rgba;
  uint32_t w = 0;
  uint32_t hpx = 0;
  {
    std::lock_guard<std::mutex> lock(s->mu);
    if (!s->staging.empty() && s->staging_w > 0 && s->staging_h > 0) {
      rgba = s->staging;
      w = s->staging_w;
      hpx = s->staging_h;
    } else if (!s->front.empty() && s->front_w > 0 && s->front_h > 0) {
      rgba = s->front;
      w = s->front_w;
      hpx = s->front_h;
    }
  }
  if (rgba.empty() || w == 0 || hpx == 0) {
    return false;
  }
  GdkPixbuf* pb = gdk_pixbuf_new_from_data(
      rgba.data(), GDK_COLORSPACE_RGB, TRUE, 8, static_cast<int>(w),
      static_cast<int>(hpx), static_cast<int>(w * 4u), nullptr, nullptr);
  if (pb == nullptr) {
    return false;
  }
  GError* err = nullptr;
  gboolean saved = gdk_pixbuf_save(pb, out_path.c_str(), "jpeg", &err,
                                   "quality", "88", nullptr);
  if (err != nullptr) {
    g_error_free(err);
  }
  g_object_unref(pb);
  if (saved == TRUE) {
    if (out_w != nullptr) *out_w = static_cast<int>(w);
    if (out_h != nullptr) *out_h = static_cast<int>(hpx);
    return true;
  }
  return false;
}

std::string resolve_camera(const std::string& requested,
                           const std::vector<CamDevice>& devs) {
  if (devs.empty()) return "";
  if (!requested.empty()) {
    for (size_t i = 0; i < devs.size(); ++i) {
      if (devs[i].path == requested) return requested;
    }
  }
  return devs.front().path;
}

bool launch_pipeline(const std::shared_ptr<CameraHub>& h,
                     const std::string& device,
                     bool record,
                     const std::string& video_out,
                     std::string* err_out) {
  stop_session(h.get(), false, true);

  std::vector<std::string> audio_candidates;
  std::string enc;
  std::string crop_seg;
  std::string flip_seg;
  std::string aac_parse_seg;

  if (record) {
    enc = pick_video_encoder();
    if (enc.empty()) {
      *err_out =
          "Видеокодек H.264/MPEG4 не найден (установите gstreamer1.0-libav)";
      return false;
    }
    GstElementFactory* crop_fac = gst_element_factory_find("aspectratiocrop");
    if (crop_fac != nullptr) {
      crop_seg = "aspectratiocrop aspect-ratio=1/1 ! ";
      gst_object_unref(crop_fac);
    }
    GstElementFactory* flip_fac = gst_element_factory_find("videoflip");
    if (flip_fac != nullptr) {
      flip_seg = "videoflip method=horizontal-flip ! ";
      gst_object_unref(flip_fac);
    }
    GstElementFactory* aac_fac = gst_element_factory_find("avenc_aac");
    if (aac_fac != nullptr) {
      gst_object_unref(aac_fac);
      GstElementFactory* aac_parse_fac = gst_element_factory_find("aacparse");
      if (aac_parse_fac != nullptr) {
        aac_parse_seg = "aacparse ! ";
        gst_object_unref(aac_parse_fac);
      }
      audio_candidates = available_audio_sources();
    }
  }
  audio_candidates.emplace_back("");

  std::string last_err = "Не удалось запустить камеру";
  for (size_t attempt = 0; attempt < audio_candidates.size(); ++attempt) {
    const std::string& asrc = audio_candidates[attempt];
    std::string pipe_desc;
    if (!record) {
      pipe_desc = "v4l2src device=" + device +
                  " ! videoconvert ! videoscale ! "
                  "video/x-raw,format=RGBA,pixel-aspect-ratio=1/1 ! "
                  "appsink name=sink emit-signals=true max-buffers=2 drop=true";
    } else {
      pipe_desc =
          "v4l2src device=" + device + " ! videoconvert ! " + crop_seg +
          "videoscale ! "
          "video/x-raw,width=480,height=480,pixel-aspect-ratio=1/1 ! " +
          flip_seg +
          "tee name=t "
          "t. ! queue leaky=downstream ! videoconvert ! "
          "video/x-raw,format=RGBA ! "
          "appsink name=sink emit-signals=true max-buffers=2 drop=true "
          "t. ! queue max-size-buffers=0 max-size-bytes=0 "
          "max-size-time=2000000000 ! "
          "videoconvert ! video/x-raw,format=I420 ! " +
          enc + " ! mp4mux name=mux ! filesink location=\"" + video_out + "\"";
      if (!asrc.empty()) {
        pipe_desc += " " + asrc +
                     " ! queue max-size-buffers=0 max-size-bytes=0 "
                     "max-size-time=2000000000 ! "
                     "audioconvert ! audioresample ! "
                     "audio/x-raw,rate=48000,channels=1 ! "
                     "avenc_aac bitrate=128000 ! " +
                     aac_parse_seg + "queue ! mux.";
      }
    }

    GError* gerr = nullptr;
    GstElement* pipe = gst_parse_launch(pipe_desc.c_str(), &gerr);
    if (pipe == nullptr || gerr != nullptr) {
      if (gerr != nullptr && gerr->message != nullptr) {
        last_err = gerr->message;
      }
      if (gerr != nullptr) g_error_free(gerr);
      if (pipe != nullptr) gst_object_unref(pipe);
      continue;
    }

    GstElement* sink = gst_bin_get_by_name(GST_BIN(pipe), "sink");
    if (sink == nullptr) {
      gst_object_unref(pipe);
      last_err = "appsink missing";
      continue;
    }

    BurrowCameraTexture* tex = BURROW_CAMERA_TEXTURE(
        g_object_new(burrow_camera_texture_get_type(), nullptr));
    if (!fl_texture_registrar_register_texture(h->registrar,
                                               FL_TEXTURE(tex))) {
      g_object_unref(tex);
      gst_object_unref(sink);
      gst_object_unref(pipe);
      last_err = "texture registration failed";
      continue;
    }

    h->pipeline = pipe;
    h->appsink = sink;
    h->texture = tex;
    {
      std::lock_guard<std::mutex> lock(h->store_mu);
      h->store = *tex->store_holder;
    }
    h->texture_id = fl_texture_get_id(FL_TEXTURE(tex));
    h->current_device = device;
    h->recording = record;
    h->mirrored_in_pipeline = record && !flip_seg.empty();
    h->video_path = record ? video_out : "";
    h->started_at = std::chrono::steady_clock::now();
    h->notified_w = 0;
    h->notified_h = 0;

    h->sample_sig = g_signal_connect_data(
        sink, "new-sample", G_CALLBACK(on_cam_sample), new CamWeak{h},
        [](gpointer data, GClosure* closure) {
          (void)closure;
          delete_cam_weak(data);
        },
        static_cast<GConnectFlags>(0));

    if (gst_element_set_state(pipe, GST_STATE_PLAYING) ==
        GST_STATE_CHANGE_FAILURE) {
      stop_session(h.get(), false, true);
      last_err = "Камера занята или не отвечает";
      continue;
    }
    return true;
  }

  *err_out = last_err;
  return false;
}

void destroy_cam_hub(gpointer data) {
  auto* holder = static_cast<std::shared_ptr<CameraHub>*>(data);
  if (holder != nullptr && *holder) {
    CameraHub* h = holder->get();
    h->alive.store(false);
    stop_session(h, false, true);
    g_clear_object(&h->channel);
    g_clear_object(&h->registrar);
  }
  delete holder;
}

void camera_method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  (void)channel;
  auto* w = static_cast<CamWeak*>(user_data);
  std::shared_ptr<CameraHub> h = w != nullptr ? w->hub.lock() : nullptr;
  if (!h || !h->alive) {
    fl_method_call_respond_error(method_call, "disposed", "engine disposed",
                                 nullptr, nullptr);
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  std::string requested_cam;
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* cv = fl_value_lookup_string(args, "camera");
    if (cv != nullptr && fl_value_get_type(cv) == FL_VALUE_TYPE_STRING) {
      requested_cam = fl_value_get_string(cv);
    }
  }

  if (std::strcmp(method, "listCameras") == 0) {
    std::vector<CamDevice> devs = scan_v4l2_cameras();
    g_autoptr(FlValue) list = fl_value_new_list();
    for (size_t i = 0; i < devs.size(); ++i) {
      g_autoptr(FlValue) item = fl_value_new_map();
      fl_value_set_string_take(item, "id",
                               fl_value_new_string(devs[i].path.c_str()));
      fl_value_set_string_take(item, "label",
                               fl_value_new_string(devs[i].label.c_str()));
      fl_value_set_string_take(item, "facing", fl_value_new_string("front"));
      fl_value_append(list, item);
    }
    fl_method_call_respond_success(method_call, list, nullptr);
    return;
  }

  if (std::strcmp(method, "startPreview") == 0) {
    std::vector<CamDevice> devs = scan_v4l2_cameras();
    const std::string dev = resolve_camera(requested_cam, devs);
    if (dev.empty()) {
      fl_method_call_respond_error(method_call, "no_camera", "Камера не найдена",
                                   nullptr, nullptr);
      return;
    }
    std::string err;
    if (!launch_pipeline(h, dev, false, "", &err)) {
      fl_method_call_respond_error(method_call, "camera_error", err.c_str(),
                                   nullptr, nullptr);
      return;
    }
    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "textureId", fl_value_new_int(h->texture_id));
    fl_value_set_string_take(res, "width", fl_value_new_int(480));
    fl_value_set_string_take(res, "height", fl_value_new_int(480));
    fl_value_set_string_take(res, "camera", fl_value_new_string(dev.c_str()));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "stopPreview") == 0) {
    stop_session(h.get(), false, true);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (std::strcmp(method, "capturePhoto") == 0) {
    const gint64 ts = g_get_real_time();
    std::string fname = "burrow-photo-" + std::to_string(ts) + ".jpg";
    gchar* path_raw = g_build_filename(g_get_tmp_dir(), fname.c_str(), nullptr);
    std::string out_path(path_raw);
    g_free(path_raw);

    int wpx = 480;
    int hpx = 480;
    if (!save_latest_frame_jpeg(h.get(), out_path, &wpx, &hpx)) {
      fl_method_call_respond_error(method_call, "no_frame",
                                   "Кадр с камеры ещё не готов", nullptr,
                                   nullptr);
      return;
    }
    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "path", fl_value_new_string(out_path.c_str()));
    fl_value_set_string_take(res, "width", fl_value_new_int(wpx));
    fl_value_set_string_take(res, "height", fl_value_new_int(hpx));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "startVideoNote") == 0) {
    std::vector<CamDevice> devs = scan_v4l2_cameras();
    const std::string dev = resolve_camera(requested_cam, devs);
    if (dev.empty()) {
      fl_method_call_respond_error(method_call, "no_camera", "Камера не найдена",
                                   nullptr, nullptr);
      return;
    }
    const gint64 ts = g_get_real_time();
    std::string fname = "burrow-vn-" + std::to_string(ts) + ".mp4";
    gchar* vpath_raw = g_build_filename(g_get_tmp_dir(), fname.c_str(), nullptr);
    std::string vpath(vpath_raw);
    g_free(vpath_raw);

    std::string err;
    if (!launch_pipeline(h, dev, true, vpath, &err)) {
      fl_method_call_respond_error(method_call, "camera_error", err.c_str(),
                                   nullptr, nullptr);
      return;
    }
    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "textureId", fl_value_new_int(h->texture_id));
    fl_value_set_string_take(res, "width", fl_value_new_int(480));
    fl_value_set_string_take(res, "height", fl_value_new_int(480));
    fl_value_set_string_take(res, "camera", fl_value_new_string(dev.c_str()));
    fl_value_set_string_take(res, "mirrored",
                             fl_value_new_bool(!h->mirrored_in_pipeline));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "flipCamera") == 0) {
    std::vector<CamDevice> devs = scan_v4l2_cameras();
    if (devs.size() <= 1 || h->pipeline == nullptr) {
      g_autoptr(FlValue) res = fl_value_new_map();
      fl_value_set_string_take(res, "camera",
                               fl_value_new_string(h->current_device.c_str()));
      if (h->texture_id > 0) {
        fl_value_set_string_take(res, "textureId",
                                 fl_value_new_int(h->texture_id));
        fl_value_set_string_take(res, "width", fl_value_new_int(480));
        fl_value_set_string_take(res, "height", fl_value_new_int(480));
      }
      fl_value_set_string_take(
          res, "mirrored",
          fl_value_new_bool(h->recording && !h->mirrored_in_pipeline));
      fl_method_call_respond_success(method_call, res, nullptr);
      return;
    }
    size_t cur = 0;
    for (size_t i = 0; i < devs.size(); ++i) {
      if (devs[i].path == h->current_device) {
        cur = i;
        break;
      }
    }
    const std::string next = devs[(cur + 1) % devs.size()].path;
    const bool was_rec = h->recording;
    if (!was_rec) {
      std::string err;
      launch_pipeline(h, next, false, "", &err);
    }
    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "camera",
                               fl_value_new_string(h->current_device.c_str()));
    if (h->texture_id > 0) {
      fl_value_set_string_take(res, "textureId",
                               fl_value_new_int(h->texture_id));
      fl_value_set_string_take(res, "width", fl_value_new_int(480));
      fl_value_set_string_take(res, "height", fl_value_new_int(480));
    }
    fl_value_set_string_take(
        res, "mirrored",
        fl_value_new_bool(h->recording && !h->mirrored_in_pipeline));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "stopVideoNote") == 0) {
    if (!h->recording || h->video_path.empty()) {
      fl_method_call_respond_error(method_call, "not_recording",
                                   "Запись не активна", nullptr, nullptr);
      return;
    }
    const auto now = std::chrono::steady_clock::now();
    const int64_t dur_ms = std::max<int64_t>(
        500, std::chrono::duration_cast<std::chrono::milliseconds>(now - h->started_at)
                 .count());
    const std::string vpath = h->video_path;

    const gint64 ts = g_get_real_time();
    std::string tname = "burrow-vn-thumb-" + std::to_string(ts) + ".jpg";
    gchar* tpath_raw = g_build_filename(g_get_tmp_dir(), tname.c_str(), nullptr);
    std::string tpath(tpath_raw);
    g_free(tpath_raw);

    int wpx = 480;
    int hpx = 480;
    const bool has_thumb = save_latest_frame_jpeg(h.get(), tpath, &wpx, &hpx);
    stop_session(h.get(), true, false);
    h->video_path.clear();

    g_autoptr(FlValue) res = fl_value_new_map();
    fl_value_set_string_take(res, "videoPath", fl_value_new_string(vpath.c_str()));
    fl_value_set_string_take(res, "thumbPath",
                             fl_value_new_string(has_thumb ? tpath.c_str() : ""));
    fl_value_set_string_take(res, "durationMs", fl_value_new_int(dur_ms));
    fl_value_set_string_take(res, "width", fl_value_new_int(wpx));
    fl_value_set_string_take(res, "height", fl_value_new_int(hpx));
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "cancelVideoNote") == 0) {
    stop_session(h.get(), false, true);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

void burrow_camera_channel_register(FlEngine* engine, GObject* owner) {
  if (engine == nullptr || owner == nullptr) return;
  if (!gst_is_initialized()) {
    gst_init(nullptr, nullptr);
  }
  auto h = std::make_shared<CameraHub>();
  h->registrar = FL_TEXTURE_REGISTRAR(
      g_object_ref(fl_engine_get_texture_registrar(engine)));

  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  h->channel = fl_method_channel_new(messenger, "burrow/camera",
                                     FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      h->channel, camera_method_call_cb, new CamWeak{h}, delete_cam_weak);

  g_object_set_data_full(owner, "burrow_camera_hub",
                         new std::shared_ptr<CameraHub>(h), destroy_cam_hub);
}
