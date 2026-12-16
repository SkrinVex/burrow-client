#include "tray_channel.h"
#include "../../desktop/tray_badge.h"

#include <gio/gio.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <unistd.h>

#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {

const char kSniIntrospectionXml[] =
    "<node>"
    "  <interface name='org.kde.StatusNotifierItem'>"
    "    <method name='Activate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='SecondaryActivate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='ContextMenu'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <signal name='NewIcon'/>"
    "    <signal name='NewToolTip'/>"
    "    <signal name='NewStatus'>"
    "      <arg type='s' name='status'/>"
    "    </signal>"
    "    <property name='Category' type='s' access='read'/>"
    "    <property name='Id' type='s' access='read'/>"
    "    <property name='Title' type='s' access='read'/>"
    "    <property name='Status' type='s' access='read'/>"
    "    <property name='WindowId' type='u' access='read'/>"
    "    <property name='IconName' type='s' access='read'/>"
    "    <property name='IconPixmap' type='a(iiay)' access='read'/>"
    "    <property name='OverlayIconName' type='s' access='read'/>"
    "    <property name='AttentionIconName' type='s' access='read'/>"
    "    <property name='AttentionMovieName' type='s' access='read'/>"
    "    <property name='ItemIsMenu' type='b' access='read'/>"
    "    <property name='Menu' type='o' access='read'/>"
    "    <property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "  </interface>"
    "</node>";

const char kMenuIntrospectionXml[] =
    "<node>"
    "  <interface name='com.canonical.dbusmenu'>"
    "    <method name='GetLayout'>"
    "      <arg type='i' name='parentId' direction='in'/>"
    "      <arg type='i' name='recursionDepth' direction='in'/>"
    "      <arg type='as' name='propertyNames' direction='in'/>"
    "      <arg type='u' name='revision' direction='out'/>"
    "      <arg type='(ia{sv}av)' name='layout' direction='out'/>"
    "    </method>"
    "    <method name='GetGroupProperties'>"
    "      <arg type='ai' name='ids' direction='in'/>"
    "      <arg type='as' name='propertyNames' direction='in'/>"
    "      <arg type='a(ia{sv})' name='properties' direction='out'/>"
    "    </method>"
    "    <method name='GetProperty'>"
    "      <arg type='i' name='id' direction='in'/>"
    "      <arg type='s' name='name' direction='in'/>"
    "      <arg type='v' name='value' direction='out'/>"
    "    </method>"
    "    <method name='Event'>"
    "      <arg type='i' name='id' direction='in'/>"
    "      <arg type='s' name='eventId' direction='in'/>"
    "      <arg type='v' name='data' direction='in'/>"
    "      <arg type='u' name='timestamp' direction='in'/>"
    "    </method>"
    "    <method name='AboutToShow'>"
    "      <arg type='i' name='id' direction='in'/>"
    "      <arg type='b' name='needUpdate' direction='out'/>"
    "    </method>"
    "    <signal name='LayoutUpdated'>"
    "      <arg type='u' name='revision'/>"
    "      <arg type='i' name='parent'/>"
    "    </signal>"
    "    <property name='Version' type='u' access='read'/>"
    "    <property name='TextDirection' type='s' access='read'/>"
    "    <property name='Status' type='s' access='read'/>"
    "    <property name='IconThemePath' type='as' access='read'/>"
    "  </interface>"
    "</node>";

struct TrayState {
  GtkWindow* window = nullptr;
  FlMethodChannel* tray_channel = nullptr;
  FlMethodChannel* share_channel = nullptr;
  GDBusConnection* bus = nullptr;
  GCancellable* cancellable = nullptr;
  GDBusNodeInfo* sni_node = nullptr;
  GDBusNodeInfo* menu_node = nullptr;
  guint sni_reg_id = 0;
  guint menu_reg_id = 0;
  guint owner_id = 0;
  guint watcher_id = 0;
  guint host_reg_sig = 0;
  guint host_unreg_sig = 0;
  gulong delete_handler = 0;
  std::string sni_bus_name;
  bool minimize_to_tray = true;
  bool host_registered = false;
  bool quitting = false;
  bool hidden = false;
  bool alive = true;
  int unread_count = 0;
  GBytes* icon_argb = nullptr;
  int icon_w = 0;
  int icon_h = 0;
  std::vector<std::string> pending_share;
};

struct WeakState {
  std::weak_ptr<TrayState> weak;
};

void delete_weak_state(gpointer data) {
  delete static_cast<WeakState*>(data);
}

void delete_shared_holder(gpointer data) {
  auto* holder = static_cast<std::shared_ptr<TrayState>*>(data);
  if (holder != nullptr && *holder) {
    TrayState* s = holder->get();
    s->alive = false;
    if (s->cancellable != nullptr) {
      g_cancellable_cancel(s->cancellable);
      g_clear_object(&s->cancellable);
    }
    if (s->delete_handler != 0 && s->window != nullptr) {
      g_signal_handler_disconnect(s->window, s->delete_handler);
      s->delete_handler = 0;
    }
    if (s->bus != nullptr) {
      if (s->host_reg_sig != 0) {
        g_dbus_connection_signal_unsubscribe(s->bus, s->host_reg_sig);
        s->host_reg_sig = 0;
      }
      if (s->host_unreg_sig != 0) {
        g_dbus_connection_signal_unsubscribe(s->bus, s->host_unreg_sig);
        s->host_unreg_sig = 0;
      }
      if (s->sni_reg_id != 0) {
        g_dbus_connection_unregister_object(s->bus, s->sni_reg_id);
        s->sni_reg_id = 0;
      }
      if (s->menu_reg_id != 0) {
        g_dbus_connection_unregister_object(s->bus, s->menu_reg_id);
        s->menu_reg_id = 0;
      }
    }
    if (s->watcher_id != 0) {
      g_bus_unwatch_name(s->watcher_id);
      s->watcher_id = 0;
    }
    if (s->owner_id != 0) {
      g_bus_unown_name(s->owner_id);
      s->owner_id = 0;
    }
    g_clear_object(&s->bus);
    g_clear_pointer(&s->sni_node, g_dbus_node_info_unref);
    g_clear_pointer(&s->menu_node, g_dbus_node_info_unref);
    g_clear_pointer(&s->icon_argb, g_bytes_unref);
    g_clear_object(&s->tray_channel);
    g_clear_object(&s->share_channel);
    s->window = nullptr;
  }
  delete holder;
}

std::vector<std::string> normalize_share_args(const gchar* const* args) {
  std::vector<std::string> out;
  if (args == nullptr) {
    return out;
  }
  for (int i = 0; args[i] != nullptr; ++i) {
    const char* raw = args[i];
    if (raw[0] == '\0' || raw[0] == '-' || std::strncmp(raw, "burrow://", 9) == 0) {
      continue;
    }
    if (std::strncmp(raw, "file://", 7) == 0) {
      gchar* path = g_filename_from_uri(raw, nullptr, nullptr);
      if (path != nullptr) {
        if (path[0] != '\0') {
          out.push_back(std::string(path));
        }
        g_free(path);
        continue;
      }
    }
    out.push_back(std::string(raw));
  }
  return out;
}

FlValue* strings_to_fl_list(const std::vector<std::string>& items) {
  FlValue* list = fl_value_new_list();
  for (size_t i = 0; i < items.size(); ++i) {
    fl_value_append_take(list, fl_value_new_string(items[i].c_str()));
  }
  return list;
}

void emit_tray_method(TrayState* state, const char* method) {
  if (state == nullptr || !state->alive || state->tray_channel == nullptr) {
    return;
  }
  fl_method_channel_invoke_method(state->tray_channel, method, nullptr, nullptr,
                                  nullptr, nullptr);
}

void restore_window(TrayState* state) {
  if (state == nullptr || !state->alive || state->window == nullptr) {
    return;
  }
  gtk_widget_show(GTK_WIDGET(state->window));
  gtk_window_deiconify(state->window);
  gtk_window_present_with_time(state->window, GDK_CURRENT_TIME);
  if (state->hidden) {
    state->hidden = false;
    emit_tray_method(state, "onRestoredFromTray");
  }
}

void quit_application(TrayState* state) {
  if (state == nullptr || !state->alive || state->window == nullptr) {
    return;
  }
  state->quitting = true;
  gtk_widget_destroy(GTK_WIDGET(state->window));
}

void load_tray_icon(TrayState* state) {
  std::vector<std::string> candidates;
  gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    gchar* exe_dir = g_path_get_dirname(exe_path);
    if (exe_dir != nullptr) {
      gchar* bundled = g_build_filename(
          exe_dir, "data", "flutter_assets", "assets", "brand", "icon-256.png",
          nullptr);
      candidates.push_back(std::string(bundled));
      g_free(bundled);
      g_free(exe_dir);
    }
    g_free(exe_path);
  }
  candidates.push_back("/usr/share/icons/hicolor/256x256/apps/com.skrinvex.burrow.png");

  GdkPixbuf* raw = nullptr;
  for (size_t i = 0; i < candidates.size(); ++i) {
    if (g_file_test(candidates[i].c_str(), G_FILE_TEST_IS_REGULAR)) {
      raw = gdk_pixbuf_new_from_file_at_scale(candidates[i].c_str(), 48, 48,
                                              TRUE, nullptr);
      if (raw != nullptr) {
        break;
      }
    }
  }
  if (raw == nullptr) {
    return;
  }

  GdkPixbuf* rgba = raw;
  if (!gdk_pixbuf_get_has_alpha(raw) || gdk_pixbuf_get_n_channels(raw) != 4) {
    rgba = gdk_pixbuf_add_alpha(raw, FALSE, 0, 0, 0);
    g_object_unref(raw);
  }
  if (rgba == nullptr) {
    return;
  }

  const int w = gdk_pixbuf_get_width(rgba);
  const int h = gdk_pixbuf_get_height(rgba);
  const int stride = gdk_pixbuf_get_rowstride(rgba);
  const guchar* pixels = gdk_pixbuf_get_pixels(rgba);
  std::vector<guint8> argb(static_cast<size_t>(w) * static_cast<size_t>(h) * 4u);
  for (int y = 0; y < h; ++y) {
    const guchar* row = pixels + static_cast<size_t>(y) * static_cast<size_t>(stride);
    for (int x = 0; x < w; ++x) {
      const size_t dst = (static_cast<size_t>(y) * static_cast<size_t>(w) +
                          static_cast<size_t>(x)) *
                         4u;
      const guchar r = row[x * 4 + 0];
      const guchar g = row[x * 4 + 1];
      const guchar b = row[x * 4 + 2];
      const guchar a = row[x * 4 + 3];
      argb[dst + 0] = a;
      argb[dst + 1] = r;
      argb[dst + 2] = g;
      argb[dst + 3] = b;
    }
  }
  g_object_unref(rgba);
  state->icon_w = w;
  state->icon_h = h;
  state->icon_argb = g_bytes_new(argb.data(), argb.size());
}

GVariant* build_icon_pixmap_variant(TrayState* state) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a(iiay)"));
  if (state != nullptr && state->icon_argb != nullptr && state->icon_w > 0 &&
      state->icon_h > 0) {
    gsize len = 0;
    const guint8* data =
        static_cast<const guint8*>(g_bytes_get_data(state->icon_argb, &len));
    std::vector<guint8> badged;
    if (state->unread_count > 0) {
      badged.assign(data, data + len);
      burrow::DrawUnreadDot(badged.data(), state->icon_w, state->icon_h,
                            burrow::PixelOrder::Argb);
      data = badged.data();
    }
    GVariant* bytes_var =
        g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, data, len, 1);
    g_variant_builder_add(&builder, "(ii@ay)", static_cast<gint32>(state->icon_w),
                          static_cast<gint32>(state->icon_h), bytes_var);
  }
  return g_variant_builder_end(&builder);
}

std::string build_tooltip_text(const TrayState* state) {
  if (state != nullptr && state->unread_count > 0) {
    return "Burrow (" + std::to_string(state->unread_count) + ")";
  }
  return "Burrow";
}

GVariant* build_tooltip_variant(TrayState* state) {
  const std::string tip = build_tooltip_text(state);
  return g_variant_new("(s@a(iiay)ss)", "com.skrinvex.burrow",
                       build_icon_pixmap_variant(state), tip.c_str(), "");
}

void sni_method_call(GDBusConnection* connection,
                     const gchar* sender,
                     const gchar* object_path,
                     const gchar* interface_name,
                     const gchar* method_name,
                     GVariant* parameters,
                     GDBusMethodInvocation* invocation,
                     gpointer user_data) {
  (void)connection;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)parameters;

  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;
  if (!state || !state->alive) {
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }

  if (std::strcmp(method_name, "Activate") == 0 ||
      std::strcmp(method_name, "SecondaryActivate") == 0 ||
      std::strcmp(method_name, "ContextMenu") == 0) {
    restore_window(state.get());
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }
  g_dbus_method_invocation_return_dbus_error(
      invocation, "org.freedesktop.DBus.Error.UnknownMethod",
      "Unknown SNI method");
}

GVariant* sni_get_property(GDBusConnection* connection,
                           const gchar* sender,
                           const gchar* object_path,
                           const gchar* interface_name,
                           const gchar* property_name,
                           GError** error,
                           gpointer user_data) {
  (void)connection;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)error;

  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;

  if (std::strcmp(property_name, "Category") == 0) {
    return g_variant_new_string("Communications");
  }
  if (std::strcmp(property_name, "Id") == 0) {
    return g_variant_new_string("burrow");
  }
  if (std::strcmp(property_name, "Title") == 0) {
    return g_variant_new_string(build_tooltip_text(state.get()).c_str());
  }
  if (std::strcmp(property_name, "Status") == 0) {
    return g_variant_new_string("Active");
  }
  if (std::strcmp(property_name, "WindowId") == 0) {
    return g_variant_new_uint32(0);
  }
  if (std::strcmp(property_name, "IconName") == 0) {
    // A theme name takes precedence over the supplied pixmap on KDE.
    return g_variant_new_string(state->unread_count > 0 && state->icon_argb
                                    ? "" : "com.skrinvex.burrow");
  }
  if (std::strcmp(property_name, "IconPixmap") == 0) {
    return build_icon_pixmap_variant(state.get());
  }
  if (std::strcmp(property_name, "OverlayIconName") == 0 ||
      std::strcmp(property_name, "AttentionIconName") == 0 ||
      std::strcmp(property_name, "AttentionMovieName") == 0) {
    return g_variant_new_string("");
  }
  if (std::strcmp(property_name, "ItemIsMenu") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (std::strcmp(property_name, "Menu") == 0) {
    return g_variant_new_object_path("/MenuBar");
  }
  if (std::strcmp(property_name, "ToolTip") == 0) {
    return build_tooltip_variant(state.get());
  }
  return nullptr;
}

GVariant* build_menu_item_props(gint32 id) {
  GVariantBuilder props;
  g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
  if (id == 0) {
    g_variant_builder_add(&props, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
  } else if (id == 1) {
    g_variant_builder_add(&props, "{sv}", "label",
                          g_variant_new_string("Открыть Burrow"));
    g_variant_builder_add(&props, "{sv}", "enabled",
                          g_variant_new_boolean(TRUE));
    g_variant_builder_add(&props, "{sv}", "visible",
                          g_variant_new_boolean(TRUE));
  } else if (id == 2) {
    g_variant_builder_add(&props, "{sv}", "type",
                          g_variant_new_string("separator"));
    g_variant_builder_add(&props, "{sv}", "visible",
                          g_variant_new_boolean(TRUE));
  } else if (id == 3) {
    g_variant_builder_add(&props, "{sv}", "label",
                          g_variant_new_string("Выход"));
    g_variant_builder_add(&props, "{sv}", "enabled",
                          g_variant_new_boolean(TRUE));
    g_variant_builder_add(&props, "{sv}", "visible",
                          g_variant_new_boolean(TRUE));
  }
  return g_variant_builder_end(&props);
}

GVariant* build_menu_layout_node(gint32 id, gint32 depth) {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  if (id == 0 && depth != 0) {
    const gint32 next_depth = depth > 0 ? depth - 1 : -1;
    g_variant_builder_add(&children, "v", build_menu_layout_node(1, next_depth));
    g_variant_builder_add(&children, "v", build_menu_layout_node(2, next_depth));
    g_variant_builder_add(&children, "v", build_menu_layout_node(3, next_depth));
  }
  return g_variant_new("(i@a{sv}@av)", id, build_menu_item_props(id),
                       g_variant_builder_end(&children));
}

void menu_method_call(GDBusConnection* connection,
                      const gchar* sender,
                      const gchar* object_path,
                      const gchar* interface_name,
                      const gchar* method_name,
                      GVariant* parameters,
                      GDBusMethodInvocation* invocation,
                      gpointer user_data) {
  (void)connection;
  (void)sender;
  (void)object_path;
  (void)interface_name;

  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;

  if (std::strcmp(method_name, "GetLayout") == 0) {
    gint32 parent_id = 0;
    gint32 depth = -1;
    GVariantIter* prop_names = nullptr;
    g_variant_get(parameters, "(iias)", &parent_id, &depth, &prop_names);
    if (prop_names != nullptr) {
      g_variant_iter_free(prop_names);
    }
    GVariant* layout = build_menu_layout_node(parent_id, depth);
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@(ia{sv}av))", 1u, layout));
    return;
  }

  if (std::strcmp(method_name, "GetGroupProperties") == 0) {
    GVariantIter* ids = nullptr;
    GVariantIter* props = nullptr;
    g_variant_get(parameters, "(aias)", &ids, &props);
    if (props != nullptr) {
      g_variant_iter_free(props);
    }
    GVariantBuilder out;
    g_variant_builder_init(&out, G_VARIANT_TYPE("a(ia{sv})"));
    if (ids != nullptr) {
      gint32 id = 0;
      while (g_variant_iter_loop(ids, "i", &id)) {
        g_variant_builder_add(&out, "(i@a{sv})", id, build_menu_item_props(id));
      }
      g_variant_iter_free(ids);
    }
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(@a(ia{sv}))", g_variant_builder_end(&out)));
    return;
  }

  if (std::strcmp(method_name, "GetProperty") == 0) {
    gint32 id = 0;
    const gchar* prop = nullptr;
    g_variant_get(parameters, "(i&s)", &id, &prop);
    GVariant* val = nullptr;
    if (prop != nullptr && std::strcmp(prop, "label") == 0) {
      if (id == 1) {
        val = g_variant_new_string("Открыть Burrow");
      } else if (id == 3) {
        val = g_variant_new_string("Выход");
      }
    }
    if (val == nullptr) {
      val = g_variant_new_string("");
    }
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(v)", val));
    return;
  }

  if (std::strcmp(method_name, "Event") == 0) {
    gint32 id = 0;
    const gchar* event_id = nullptr;
    GVariant* data = nullptr;
    guint32 ts = 0;
    g_variant_get(parameters, "(i&svu)", &id, &event_id, &data, &ts);
    if (data != nullptr) {
      g_variant_unref(data);
    }
    if (state && state->alive && event_id != nullptr &&
        std::strcmp(event_id, "clicked") == 0) {
      if (id == 1) {
        restore_window(state.get());
      } else if (id == 3) {
        quit_application(state.get());
      }
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }

  if (std::strcmp(method_name, "AboutToShow") == 0) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", FALSE));
    return;
  }

  g_dbus_method_invocation_return_dbus_error(
      invocation, "org.freedesktop.DBus.Error.UnknownMethod",
      "Unknown dbusmenu method");
}

GVariant* menu_get_property(GDBusConnection* connection,
                            const gchar* sender,
                            const gchar* object_path,
                            const gchar* interface_name,
                            const gchar* property_name,
                            GError** error,
                            gpointer user_data) {
  (void)connection;
  (void)sender;
  (void)object_path;
  (void)interface_name;
  (void)error;
  (void)user_data;

  if (std::strcmp(property_name, "Version") == 0) {
    return g_variant_new_uint32(3u);
  }
  if (std::strcmp(property_name, "TextDirection") == 0) {
    return g_variant_new_string("ltr");
  }
  if (std::strcmp(property_name, "Status") == 0) {
    return g_variant_new_string("normal");
  }
  if (std::strcmp(property_name, "IconThemePath") == 0) {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("as"));
    return g_variant_builder_end(&b);
  }
  return nullptr;
}

const GDBusInterfaceVTable kSniVtable = {
    sni_method_call,
    sni_get_property,
    nullptr,
    {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr},
};

const GDBusInterfaceVTable kMenuVtable = {
    menu_method_call,
    menu_get_property,
    nullptr,
    {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr},
};

void refresh_host_registered(const std::shared_ptr<TrayState>& state) {
  if (!state || !state->alive || state->bus == nullptr) {
    return;
  }
  auto* w = new WeakState{state};
  g_dbus_connection_call(
      state->bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
      "org.freedesktop.DBus.Properties", "Get",
      g_variant_new("(ss)", "org.kde.StatusNotifierWatcher",
                    "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 1000, state->cancellable,
      [](GObject* source, GAsyncResult* res, gpointer user_data) {
        std::unique_ptr<WeakState> holder(static_cast<WeakState*>(user_data));
        std::shared_ptr<TrayState> s = holder->weak.lock();
        if (!s || !s->alive) {
          return;
        }
        GVariant* reply =
            g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), res, nullptr);
        if (reply == nullptr) {
          s->host_registered = false;
          return;
        }
        GVariant* inner = nullptr;
        g_variant_get(reply, "(v)", &inner);
        gboolean reg = FALSE;
        if (inner != nullptr && g_variant_is_of_type(inner, G_VARIANT_TYPE_BOOLEAN)) {
          reg = g_variant_get_boolean(inner);
        }
        if (inner != nullptr) {
          g_variant_unref(inner);
        }
        g_variant_unref(reply);
        s->host_registered = (reg == TRUE);
      },
      w);
}

void register_with_watcher(const std::shared_ptr<TrayState>& state) {
  if (!state || !state->alive || state->bus == nullptr ||
      state->sni_reg_id == 0) {
    return;
  }
  g_dbus_connection_call(
      state->bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
      "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem",
      g_variant_new("(s)", state->sni_bus_name.c_str()), nullptr,
      G_DBUS_CALL_FLAGS_NONE, 1000, state->cancellable, nullptr, nullptr);
  refresh_host_registered(state);
}

void on_bus_ready(GObject* source, GAsyncResult* res, gpointer user_data) {
  (void)source;
  std::unique_ptr<WeakState> holder(static_cast<WeakState*>(user_data));
  std::shared_ptr<TrayState> state = holder->weak.lock();
  if (!state || !state->alive) {
    return;
  }
  state->bus = g_bus_get_finish(res, nullptr);
  if (state->bus == nullptr) {
    return;
  }

  state->sni_node = g_dbus_node_info_new_for_xml(kSniIntrospectionXml, nullptr);
  state->menu_node =
      g_dbus_node_info_new_for_xml(kMenuIntrospectionXml, nullptr);
  if (state->sni_node == nullptr || state->menu_node == nullptr) {
    return;
  }

  state->sni_reg_id = g_dbus_connection_register_object(
      state->bus, "/StatusNotifierItem", state->sni_node->interfaces[0],
      &kSniVtable, new WeakState{state}, delete_weak_state, nullptr);

  state->menu_reg_id = g_dbus_connection_register_object(
      state->bus, "/MenuBar", state->menu_node->interfaces[0], &kMenuVtable,
      new WeakState{state}, delete_weak_state, nullptr);

  gchar* bus_name =
      g_strdup_printf("org.kde.StatusNotifierItem-%lu-1",
                      static_cast<unsigned long>(getpid()));
  state->sni_bus_name = bus_name;
  g_free(bus_name);

  state->owner_id = g_bus_own_name_on_connection(
      state->bus, state->sni_bus_name.c_str(), G_BUS_NAME_OWNER_FLAGS_NONE,
      nullptr, nullptr, nullptr, nullptr);

  state->host_reg_sig = g_dbus_connection_signal_subscribe(
      state->bus, "org.kde.StatusNotifierWatcher",
      "org.kde.StatusNotifierWatcher", "StatusNotifierHostRegistered",
      "/StatusNotifierWatcher", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      [](GDBusConnection* conn, const gchar* sender, const gchar* path,
         const gchar* iface, const gchar* sig, GVariant* params,
         gpointer ud) {
        (void)conn;
        (void)sender;
        (void)path;
        (void)iface;
        (void)sig;
        (void)params;
        auto* w = static_cast<WeakState*>(ud);
        std::shared_ptr<TrayState> s = w != nullptr ? w->weak.lock() : nullptr;
        refresh_host_registered(s);
      },
      new WeakState{state}, delete_weak_state);

  state->host_unreg_sig = g_dbus_connection_signal_subscribe(
      state->bus, "org.kde.StatusNotifierWatcher",
      "org.kde.StatusNotifierWatcher", "StatusNotifierHostUnregistered",
      "/StatusNotifierWatcher", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      [](GDBusConnection* conn, const gchar* sender, const gchar* path,
         const gchar* iface, const gchar* sig, GVariant* params,
         gpointer ud) {
        (void)conn;
        (void)sender;
        (void)path;
        (void)iface;
        (void)sig;
        (void)params;
        auto* w = static_cast<WeakState*>(ud);
        std::shared_ptr<TrayState> s = w != nullptr ? w->weak.lock() : nullptr;
        refresh_host_registered(s);
      },
      new WeakState{state}, delete_weak_state);

  state->watcher_id = g_bus_watch_name_on_connection(
      state->bus, "org.kde.StatusNotifierWatcher",
      G_BUS_NAME_WATCHER_FLAGS_NONE,
      [](GDBusConnection* conn, const gchar* name, const gchar* owner,
         gpointer ud) {
        (void)conn;
        (void)name;
        (void)owner;
        auto* w = static_cast<WeakState*>(ud);
        std::shared_ptr<TrayState> s = w != nullptr ? w->weak.lock() : nullptr;
        register_with_watcher(s);
      },
      [](GDBusConnection* conn, const gchar* name, gpointer ud) {
        (void)conn;
        (void)name;
        auto* w = static_cast<WeakState*>(ud);
        std::shared_ptr<TrayState> s = w != nullptr ? w->weak.lock() : nullptr;
        if (s && s->alive) {
          s->host_registered = false;
        }
      },
      new WeakState{state}, delete_weak_state);
}

gboolean on_window_delete_event(GtkWidget* widget,
                                GdkEvent* event,
                                gpointer user_data) {
  (void)widget;
  (void)event;
  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;
  if (!state || !state->alive) {
    return FALSE;
  }
  if (!state->quitting && state->minimize_to_tray && state->host_registered) {
    state->hidden = true;
    gtk_widget_hide(GTK_WIDGET(state->window));
    emit_tray_method(state.get(), "onHiddenToTray");
    return TRUE;
  }
  return FALSE;
}

void tray_method_call_cb(FlMethodChannel* channel,
                         FlMethodCall* method_call,
                         gpointer user_data) {
  (void)channel;
  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;
  if (!state || !state->alive) {
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (std::strcmp(method, "init") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v = fl_value_lookup_string(args, "minimizeToTray");
      if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL) {
        state->minimize_to_tray = fl_value_get_bool(v) == TRUE;
      }
    }
    g_autoptr(FlValue) res = fl_value_new_bool(state->host_registered ? TRUE : FALSE);
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "setMinimizeToTray") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v = fl_value_lookup_string(args, "value");
      if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL) {
        state->minimize_to_tray = fl_value_get_bool(v) == TRUE;
      }
    }
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "setUnreadCount") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v = fl_value_lookup_string(args, "count");
      if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
        const int64_t n = fl_value_get_int(v);
        const bool changed = (state->unread_count > 0) != (n > 0);
        state->unread_count = n > 0 ? static_cast<int>(n) : 0;
        if (state->bus != nullptr && state->sni_reg_id != 0) {
          if (changed) {
            g_dbus_connection_emit_signal(
                state->bus, nullptr, "/StatusNotifierItem",
                "org.kde.StatusNotifierItem", "NewIcon", nullptr, nullptr);
          }
          g_dbus_connection_emit_signal(
              state->bus, nullptr, "/StatusNotifierItem",
              "org.kde.StatusNotifierItem", "NewToolTip", nullptr, nullptr);
        }
      }
    }
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "showWindow") == 0) {
    restore_window(state.get());
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    return;
  }

  if (std::strcmp(method, "quit") == 0) {
    g_autoptr(FlValue) res = fl_value_new_null();
    fl_method_call_respond_success(method_call, res, nullptr);
    quit_application(state.get());
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

void share_method_call_cb(FlMethodChannel* channel,
                          FlMethodCall* method_call,
                          gpointer user_data) {
  (void)channel;
  auto* w = static_cast<WeakState*>(user_data);
  std::shared_ptr<TrayState> state = w != nullptr ? w->weak.lock() : nullptr;
  const gchar* method = fl_method_call_get_name(method_call);

  if (std::strcmp(method, "takeInitial") == 0) {
    g_autoptr(FlValue) map = fl_value_new_map();
    if (state && state->alive) {
      fl_value_set_string_take(map, "paths",
                               strings_to_fl_list(state->pending_share));
      state->pending_share.clear();
    } else {
      fl_value_set_string_take(map, "paths", fl_value_new_list());
    }
    fl_method_call_respond_success(method_call, map, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

void burrow_tray_channel_register(FlEngine* engine,
                                  GtkWindow* window,
                                  const gchar* const* initial_args) {
  auto state = std::make_shared<TrayState>();
  state->window = window;
  state->cancellable = g_cancellable_new();
  state->pending_share = normalize_share_args(initial_args);
  load_tray_icon(state.get());

  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) tray_codec = fl_standard_method_codec_new();
  state->tray_channel = fl_method_channel_new(
      messenger, "burrow/tray", FL_METHOD_CODEC(tray_codec));
  fl_method_channel_set_method_call_handler(
      state->tray_channel, tray_method_call_cb, new WeakState{state},
      delete_weak_state);

  g_autoptr(FlStandardMethodCodec) share_codec = fl_standard_method_codec_new();
  state->share_channel = fl_method_channel_new(
      messenger, "burrow/share", FL_METHOD_CODEC(share_codec));
  fl_method_channel_set_method_call_handler(
      state->share_channel, share_method_call_cb, new WeakState{state},
      delete_weak_state);

  state->delete_handler = g_signal_connect_data(
      window, "delete-event", G_CALLBACK(on_window_delete_event),
      new WeakState{state},
      [](gpointer data, GClosure* closure) {
        (void)closure;
        delete_weak_state(data);
      },
      static_cast<GConnectFlags>(0));

  g_object_set_data_full(G_OBJECT(window), "burrow-tray-state",
                         new std::shared_ptr<TrayState>(state),
                         delete_shared_holder);

  g_bus_get(G_BUS_TYPE_SESSION, state->cancellable, on_bus_ready,
            new WeakState{state});
}

void burrow_tray_handle_cli_args(GtkWindow* window,
                                 const gchar* const* args) {
  if (window == nullptr) {
    return;
  }
  auto* holder = static_cast<std::shared_ptr<TrayState>*>(
      g_object_get_data(G_OBJECT(window), "burrow-tray-state"));
  if (holder == nullptr || !(*holder) || !(*holder)->alive) {
    return;
  }
  TrayState* state = holder->get();
  std::vector<std::string> items = normalize_share_args(args);
  if (!items.empty()) {
    if (state->share_channel != nullptr) {
      g_autoptr(FlValue) map = fl_value_new_map();
      fl_value_set_string_take(map, "paths", strings_to_fl_list(items));
      fl_method_channel_invoke_method(state->share_channel, "onShare", map,
                                      nullptr, nullptr, nullptr);
    } else {
      state->pending_share.insert(state->pending_share.end(), items.begin(),
                                  items.end());
    }
  }
  restore_window(state);
}
