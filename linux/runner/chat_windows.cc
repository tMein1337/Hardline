// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "chat_windows.h"

#include <cstdint>
#include <map>

struct _ChatWindowHost {
  FlEngine* engine;
  WindowFrame frame;
  FlMethodChannel* channel;
  // Cancels the closeRequested calls still out when the host goes.
  GCancellable* cancellable;
  // View id -> its window. The windows are not the GtkApplication's: closing
  // the main window still quits, as it did before there were others.
  std::map<int64_t, GtkWindow*> windows;
};

namespace {

struct CloseRequest {
  ChatWindowHost* host;
  int64_t view_id;
};

void destroy_window(ChatWindowHost* host, int64_t view_id) {
  auto it = host->windows.find(view_id);
  if (it == host->windows.end()) return;
  GtkWindow* window = it->second;
  host->windows.erase(it);
  // Destroying the FlView inside removes the view from the engine.
  gtk_widget_destroy(GTK_WIDGET(window));
}

// Dart answered closeRequested. On anything but success nobody on that side
// is listening, and the window goes anyway.
void close_requested_cb(GObject* object, GAsyncResult* result,
                        gpointer user_data) {
  CloseRequest* request = static_cast<CloseRequest*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  // Cancelled: the host, and every window, is gone already.
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
    g_free(request);
    return;
  }
  if (response == nullptr || !FL_IS_METHOD_SUCCESS_RESPONSE(response)) {
    destroy_window(request->host, request->view_id);
  }
  g_free(request);
}

// The person closed the window. It stays until Dart has taken its view out of
// the widget tree and calls `close`, since drawing into a view that is gone
// is an error.
gboolean delete_event_cb(GtkWidget* widget, GdkEvent* event,
                         gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  const int64_t view_id = GPOINTER_TO_SIZE(
      g_object_get_data(G_OBJECT(widget), "hardline-view-id"));
  CloseRequest* request = g_new0(CloseRequest, 1);
  request->host = host;
  request->view_id = view_id;
  g_autoptr(FlValue) args = fl_value_new_int(view_id);
  fl_method_channel_invoke_method(host->channel, "closeRequested", args,
                                  host->cancellable, close_requested_cb,
                                  request);
  return TRUE;
}

// The window came to the front or left it.
void is_active_cb(GObject* object, GParamSpec* pspec, gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  const int64_t view_id =
      GPOINTER_TO_SIZE(g_object_get_data(object, "hardline-view-id"));
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "viewId", fl_value_new_int(view_id));
  fl_value_set_string_take(
      args, "active", fl_value_new_bool(gtk_window_is_active(GTK_WINDOW(object))));
  fl_method_channel_invoke_method(host->channel, "activeChanged", args,
                                  nullptr, nullptr, nullptr);
}

void set_title(GtkWindow* window, const gchar* title) {
  GtkWidget* titlebar = gtk_window_get_titlebar(window);
  if (titlebar != nullptr && GTK_IS_HEADER_BAR(titlebar)) {
    gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  }
  gtk_window_set_title(window, title);
}

// The smallest a chat window gets: header, a few messages, the composer.
constexpr gint kMinWidth = 360;
constexpr gint kMinHeight = 420;

// A frame from Dart: {x, y, width, height}, as get_frame gives it.
struct Frame {
  gint x, y, width, height;
};

bool frame_of(FlValue* args, Frame* frame) {
  FlValue* value = fl_value_lookup_string(args, "frame");
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  gint64 numbers[4];
  const gchar* keys[] = {"x", "y", "width", "height"};
  for (int i = 0; i < 4; i++) {
    FlValue* number = fl_value_lookup_string(value, keys[i]);
    if (number == nullptr || fl_value_get_type(number) != FL_VALUE_TYPE_INT) {
      return false;
    }
    numbers[i] = fl_value_get_int(number);
  }
  if (numbers[2] <= 0 || numbers[3] <= 0) return false;
  *frame = {static_cast<gint>(numbers[0]), static_cast<gint>(numbers[1]),
            static_cast<gint>(numbers[2]), static_cast<gint>(numbers[3])};
  return true;
}

// Returns the new view's id, or -1. At |frame| when there is one: its size
// everywhere, its position only where the desktop lets a window choose
// (X11; Wayland places windows itself).
int64_t open_window(ChatWindowHost* host, const gchar* title, gint width,
                    gint height, const Frame* frame) {
  GtkWindow* window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  switch (host->frame) {
    case WindowFrame::kNone:
      gtk_window_set_decorated(window, FALSE);
      break;
    case WindowFrame::kHeaderBar: {
      GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
      gtk_widget_show(GTK_WIDGET(header_bar));
      gtk_header_bar_set_show_close_button(header_bar, TRUE);
      gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
      break;
    }
    case WindowFrame::kSystem:
      break;
  }
  set_title(window, title != nullptr && *title != '\0' ? title : "Hardline");
  GdkGeometry hints{};
  hints.min_width = kMinWidth;
  hints.min_height = kMinHeight;
  gtk_window_set_geometry_hints(window, nullptr, &hints, GDK_HINT_MIN_SIZE);
  if (frame != nullptr) {
    gtk_window_set_default_size(window, MAX(frame->width, kMinWidth),
                                MAX(frame->height, kMinHeight));
    gtk_window_move(window, frame->x, frame->y);
  } else {
    gtk_window_set_default_size(window, width, height);
  }

  FlView* view = fl_view_new_for_engine(host->engine);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  // Realized but not shown, like the main window: Dart draws the first frame
  // and then calls `show`, so the window never opens empty.
  gtk_widget_realize(GTK_WIDGET(view));

  const int64_t view_id = fl_view_get_id(view);
  g_object_set_data(G_OBJECT(window), "hardline-view-id",
                    GSIZE_TO_POINTER(static_cast<gsize>(view_id)));
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb), host);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(is_active_cb),
                   host);
  host->windows[view_id] = window;
  return view_id;
}

int64_t view_id_of(FlValue* args) {
  FlValue* value = fl_value_lookup_string(args, "viewId");
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_INT) {
    return -1;
  }
  return fl_value_get_int(value);
}

const gchar* string_of(FlValue* args, const gchar* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    response = FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "Expected a map.", nullptr));
  } else if (g_strcmp0(method, "open") == 0) {
    FlValue* width = fl_value_lookup_string(args, "width");
    FlValue* height = fl_value_lookup_string(args, "height");
    if (width == nullptr || height == nullptr ||
        fl_value_get_type(width) != FL_VALUE_TYPE_INT ||
        fl_value_get_type(height) != FL_VALUE_TYPE_INT ||
        fl_value_get_int(width) <= 0 || fl_value_get_int(height) <= 0) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-args", "open needs width and height.", nullptr));
    } else {
      Frame frame;
      const bool has_frame = frame_of(args, &frame);
      const int64_t view_id = open_window(
          host, string_of(args, "title"),
          static_cast<gint>(fl_value_get_int(width)),
          static_cast<gint>(fl_value_get_int(height)),
          has_frame ? &frame : nullptr);
      g_autoptr(FlValue) result =
          view_id < 0 ? fl_value_new_null() : fl_value_new_int(view_id);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  } else {
    const int64_t view_id = view_id_of(args);
    auto it = host->windows.find(view_id);
    gboolean found = it != host->windows.end();
    if (!found) {
      // Already gone: closing twice, or showing a window the person closed
      // in the meantime, is not an error worth reporting.
    } else if (g_strcmp0(method, "show") == 0) {
      gtk_window_present(it->second);
    } else if (g_strcmp0(method, "setAlwaysOnTop") == 0) {
      FlValue* on_top = fl_value_lookup_string(args, "onTop");
      gtk_window_set_keep_above(
          it->second, on_top != nullptr &&
                          fl_value_get_type(on_top) == FL_VALUE_TYPE_BOOL &&
                          fl_value_get_bool(on_top));
    } else if (g_strcmp0(method, "getFrame") == 0) {
      gint x = 0, y = 0, frame_width = 0, frame_height = 0;
      gtk_window_get_position(it->second, &x, &y);
      gtk_window_get_size(it->second, &frame_width, &frame_height);
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "x", fl_value_new_int(x));
      fl_value_set_string_take(result, "y", fl_value_new_int(y));
      fl_value_set_string_take(result, "width", fl_value_new_int(frame_width));
      fl_value_set_string_take(result, "height",
                               fl_value_new_int(frame_height));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    } else if (g_strcmp0(method, "setTitle") == 0) {
      const gchar* title = string_of(args, "title");
      if (title != nullptr && *title != '\0') set_title(it->second, title);
    } else if (g_strcmp0(method, "close") == 0) {
      destroy_window(host, view_id);
    } else {
      response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    }
    if (response == nullptr) {
      g_autoptr(FlValue) result = fl_value_new_bool(found);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  }
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

ChatWindowHost* chat_window_host_new(FlEngine* engine, WindowFrame frame) {
  ChatWindowHost* host = new ChatWindowHost();
  host->engine = FL_ENGINE(g_object_ref(engine));
  host->frame = frame;
  host->cancellable = g_cancellable_new();
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  host->channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                                        "hardline/chat_windows",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(host->channel, method_call_cb,
                                            host, nullptr);
  return host;
}

void chat_window_host_free(ChatWindowHost* host) {
  if (host == nullptr) return;
  fl_method_channel_set_method_call_handler(host->channel, nullptr, nullptr,
                                            nullptr);
  g_cancellable_cancel(host->cancellable);
  g_clear_object(&host->cancellable);
  while (!host->windows.empty()) {
    destroy_window(host, host->windows.begin()->first);
  }
  g_clear_object(&host->channel);
  g_clear_object(&host->engine);
  delete host;
}
