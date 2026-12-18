// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "chat_windows.h"

#include <cstdint>
#include <map>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

struct _ChatWindowHost {
  FlEngine* engine;
  // Weak: cleared when the main window goes.
  GtkWindow* main_window;
  gulong main_state_handler;
  // Set while the host goes, when the engine is told nothing more.
  bool freeing;
  // While the chat windows close before the main window: the timeout that
  // closes them without waiting for Dart any longer, or 0.
  guint close_all_timeout;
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

// Whether |window| is on screen and whether it has the focus, from GDK's
// window state, as the engine's own lifecycle monitor reads it.
void state_of(GtkWindow* window, bool* visible, bool* focused) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  const GdkWindowState state =
      gdk_window == nullptr ? GDK_WINDOW_STATE_WITHDRAWN
                            : gdk_window_get_state(gdk_window);
  *visible = !(state & (GDK_WINDOW_STATE_WITHDRAWN |
                        GDK_WINDOW_STATE_ICONIFIED));
  *focused = (state & GDK_WINDOW_STATE_FOCUSED) != 0;
}

// Only the main window's view tells the engine about its window's state
// (the engine watches no other): a minimised main window would stop frames
// for every chat window, and a chat window coming to the front would go
// unheard. So after each change, the state of all the app's windows
// together, after the main window's own report.
void send_lifecycle(ChatWindowHost* host) {
  if (host->freeing) return;
  bool any_visible = false, any_focused = false;
  auto add = [&](GtkWindow* window) {
    bool visible, focused;
    state_of(window, &visible, &focused);
    any_visible = any_visible || visible;
    any_focused = any_focused || (visible && focused);
  };
  if (host->main_window != nullptr) add(host->main_window);
  for (const auto& entry : host->windows) add(entry.second);
  const gchar* state = any_focused   ? "AppLifecycleState.resumed"
                       : any_visible ? "AppLifecycleState.inactive"
                                     : "AppLifecycleState.hidden";
  g_autoptr(FlValue) value = fl_value_new_string(state);
  g_autoptr(FlStringCodec) codec = fl_string_codec_new();
  g_autoptr(GBytes) message = fl_message_codec_encode_message(
      FL_MESSAGE_CODEC(codec), value, nullptr);
  if (message == nullptr) return;
  fl_binary_messenger_send_on_channel(
      fl_engine_get_binary_messenger(host->engine), "flutter/lifecycle",
      message, nullptr, nullptr, nullptr);
}

// Tells Dart whether a chat window is in front and whether it is on screen.
void send_state(ChatWindowHost* host, GtkWindow* window) {
  const int64_t view_id =
      GPOINTER_TO_SIZE(g_object_get_data(G_OBJECT(window), "hardline-view-id"));
  bool visible, focused;
  state_of(window, &visible, &focused);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "viewId", fl_value_new_int(view_id));
  fl_value_set_string_take(
      args, "active",
      fl_value_new_bool(visible && gtk_window_is_active(window)));
  fl_value_set_string_take(args, "visible", fl_value_new_bool(visible));
  fl_method_channel_invoke_method(host->channel, "stateChanged", args, nullptr,
                                  nullptr, nullptr);
}

void destroy_window(ChatWindowHost* host, int64_t view_id) {
  auto it = host->windows.find(view_id);
  if (it == host->windows.end()) return;
  GtkWindow* window = it->second;
  host->windows.erase(it);
  // Destroying the FlView inside removes the view from the engine.
  gtk_widget_destroy(GTK_WIDGET(window));
  // The main window alone again: its own state, which its view does not
  // send again by itself until it changes.
  if (host->windows.empty()) send_lifecycle(host);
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
  send_state(static_cast<ChatWindowHost*>(user_data), GTK_WINDOW(object));
}

// Minimised, restored, focused.
gboolean chat_window_state_cb(GtkWidget* widget, GdkEvent* event,
                              gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  send_state(host, GTK_WINDOW(widget));
  send_lifecycle(host);
  return FALSE;
}

gboolean main_window_state_cb(GtkWidget* widget, GdkEvent* event,
                              gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  bool visible, focused;
  state_of(GTK_WINDOW(widget), &visible, &focused);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "active",
                           fl_value_new_bool(visible && focused));
  fl_value_set_string_take(args, "visible", fl_value_new_bool(visible));
  fl_method_channel_invoke_method(host->channel, "mainStateChanged", args,
                                  nullptr, nullptr, nullptr);
  // Alone, the main window's own view says it right.
  if (!host->windows.empty()) send_lifecycle(host);
  return FALSE;
}

constexpr char kExtraWidth[] = "hardline-extra-width";
constexpr char kPendingWidth[] = "hardline-pending-width";

gint int_data(GtkWindow* window, const char* key) {
  return GPOINTER_TO_INT(g_object_get_data(G_OBJECT(window), key));
}

void set_int_data(GtkWindow* window, const char* key, gint value) {
  g_object_set_data(G_OBJECT(window), key, GINT_TO_POINTER(value));
}

bool is_maximized(GtkWindow* window) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  return gdk_window != nullptr &&
         (gdk_window_get_state(gdk_window) &
          (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN)) != 0;
}

// How much widen_window has added to |window|'s size as it is now, and not
// yet taken back.
gint extra_width_of(GtkWindow* window) {
  return int_data(window, kExtraWidth) - int_data(window, kPendingWidth);
}

void resize_by(GtkWindow* window, gint by) {
  gint width = 0, height = 0;
  gtk_window_get_size(window, &width, &height);
  gtk_window_resize(window, MAX(1, width + by), height);
}

// Where the window was and how big while not maximised or full screen: what
// getFrame reports while it is, as Windows' normal placement does.
struct NormalFrame {
  gint x, y, width, height;
};
constexpr char kNormalFrame[] = "hardline-normal-frame";

gboolean configure_cb(GtkWidget* widget, GdkEvent* event, gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(widget);
  if (is_maximized(window)) return FALSE;
  auto* frame = g_new(NormalFrame, 1);
  gtk_window_get_position(window, &frame->x, &frame->y);
  gtk_window_get_size(window, &frame->width, &frame->height);
  g_object_set_data_full(G_OBJECT(window), kNormalFrame, frame, g_free);
  return FALSE;
}

// Back from maximised or full screen: what the members card asked for
// meanwhile. Added to the size from before, which is what the window goes
// back to: its size right now may still be the maximised one.
gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                         gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(widget);
  const gint pending = int_data(window, kPendingWidth);
  if (pending != 0 &&
      (event->new_window_state &
       (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN)) == 0) {
    set_int_data(window, kPendingWidth, 0);
    const auto* normal = static_cast<const NormalFrame*>(
        g_object_get_data(G_OBJECT(window), kNormalFrame));
    if (normal == nullptr) {
      resize_by(window, pending);
    } else {
      gtk_window_resize(window, MAX(1, normal->width + pending),
                        normal->height);
    }
  }
  return FALSE;
}

// Wider by |by| logical pixels for the members card, or narrower if negative,
// though never by more than was added. A maximised or full-screen window
// keeps its size for now, and changes once it is back to normal, so that it
// and the card still agree.
void widen_window(GtkWindow* window, gint by) {
  const gint extra = int_data(window, kExtraWidth);
  by = MAX(by, -extra);
  if (by == 0) return;
  set_int_data(window, kExtraWidth, extra + by);
  if (is_maximized(window)) {
    if (g_object_get_data(G_OBJECT(window), "hardline-state-hooked") ==
        nullptr) {
      g_object_set_data(G_OBJECT(window), "hardline-state-hooked",
                        GINT_TO_POINTER(1));
      g_signal_connect(window, "window-state-event",
                       G_CALLBACK(window_state_cb), nullptr);
    }
    set_int_data(window, kPendingWidth, int_data(window, kPendingWidth) + by);
    return;
  }
  resize_by(window, by);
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
  // On the work area of the monitor the frame is on, or nearest to (one
  // unplugged since), else of the main window's: a window taller than the
  // screen would hide its composer below the edge.
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = nullptr;
  if (frame != nullptr) {
    width = frame->width;
    height = frame->height;
    monitor = gdk_display_get_monitor_at_point(
        display, frame->x + frame->width / 2, frame->y + frame->height / 2);
  } else if (host->main_window != nullptr &&
             gtk_widget_get_window(GTK_WIDGET(host->main_window)) != nullptr) {
    monitor = gdk_display_get_monitor_at_window(
        display, gtk_widget_get_window(GTK_WIDGET(host->main_window)));
  }
  GdkRectangle work = {0, 0, G_MAXINT / 2, G_MAXINT / 2};
  if (monitor != nullptr) gdk_monitor_get_workarea(monitor, &work);
  width = MIN(width, work.width);
  height = MIN(height, work.height);
#ifdef GDK_WINDOWING_X11
  // Only X11 lets an app put its window somewhere; Wayland places it.
  if (frame != nullptr && monitor != nullptr && GDK_IS_X11_DISPLAY(display)) {
    gtk_window_move(
        window, CLAMP(frame->x, work.x, work.x + work.width - width),
        CLAMP(frame->y, work.y, work.y + work.height - height));
  }
#endif
  gtk_window_set_default_size(window, MAX(width, kMinWidth),
                              MAX(height, kMinHeight));

  // Closing goes through Dart (it never asks the app to quit: the engine
  // connects that handler only for the main window's view).
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb), host);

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
  g_signal_connect(window, "notify::is-active", G_CALLBACK(is_active_cb),
                   host);
  g_signal_connect_after(window, "window-state-event",
                         G_CALLBACK(chat_window_state_cb), host);
  g_signal_connect(window, "configure-event", G_CALLBACK(configure_cb),
                   nullptr);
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
  } else if (g_strcmp0(method, "getMainState") == 0) {
    bool visible = false, focused = false;
    if (host->main_window != nullptr) {
      state_of(host->main_window, &visible, &focused);
    }
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "active",
                             fl_value_new_bool(visible && focused));
    fl_value_set_string_take(result, "visible", fl_value_new_bool(visible));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "showMain") == 0) {
    if (host->main_window != nullptr) gtk_window_present(host->main_window);
    g_autoptr(FlValue) result = fl_value_new_bool(host->main_window != nullptr);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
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
      const auto* normal = static_cast<const NormalFrame*>(
          g_object_get_data(G_OBJECT(it->second), kNormalFrame));
      if (is_maximized(it->second) && normal != nullptr) {
        x = normal->x;
        y = normal->y;
        frame_width = normal->width;
        frame_height = normal->height;
      } else {
        gtk_window_get_position(it->second, &x, &y);
        gtk_window_get_size(it->second, &frame_width, &frame_height);
      }
      // Without the members card, which opens closed next time.
      frame_width = MAX(1, frame_width - extra_width_of(it->second));
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "x", fl_value_new_int(x));
      fl_value_set_string_take(result, "y", fl_value_new_int(y));
      fl_value_set_string_take(result, "width", fl_value_new_int(frame_width));
      fl_value_set_string_take(result, "height",
                               fl_value_new_int(frame_height));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    } else if (g_strcmp0(method, "widen") == 0) {
      FlValue* by = fl_value_lookup_string(args, "by");
      if (by != nullptr && fl_value_get_type(by) == FL_VALUE_TYPE_INT) {
        widen_window(it->second, static_cast<gint>(fl_value_get_int(by)));
      }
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

namespace {

// Ends what chat_window_host_close_all_first started: the chat windows go,
// and the main window closes again, now on its own.
void finish_close_all(ChatWindowHost* host) {
  if (host->close_all_timeout != 0) {
    g_source_remove(host->close_all_timeout);
    host->close_all_timeout = 0;
  }
  while (!host->windows.empty()) {
    destroy_window(host, host->windows.begin()->first);
  }
  if (host->main_window != nullptr) gtk_window_close(host->main_window);
}

gboolean close_all_timeout_cb(gpointer user_data) {
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  host->close_all_timeout = 0;
  finish_close_all(host);
  return G_SOURCE_REMOVE;
}

void close_all_cb(GObject* object, GAsyncResult* result, gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  // Cancelled: the host is gone.
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  ChatWindowHost* host = static_cast<ChatWindowHost*>(user_data);
  // Timed out already: the main window has been closed again.
  if (host->close_all_timeout == 0) return;
  finish_close_all(host);
}

}  // namespace

gboolean chat_window_host_close_all_first(ChatWindowHost* host) {
  if (host->windows.empty()) return FALSE;
  // Asked already: this close waits for that one.
  if (host->close_all_timeout != 0) return TRUE;
  host->close_all_timeout =
      g_timeout_add_seconds(4, close_all_timeout_cb, host);
  fl_method_channel_invoke_method(host->channel, "closeAll", nullptr,
                                  host->cancellable, close_all_cb, host);
  return TRUE;
}

ChatWindowHost* chat_window_host_new(FlEngine* engine, GtkWindow* main_window,
                                     WindowFrame frame) {
  ChatWindowHost* host = new ChatWindowHost();
  host->engine = FL_ENGINE(g_object_ref(engine));
  host->main_window = main_window;
  if (main_window != nullptr) {
    g_object_add_weak_pointer(G_OBJECT(main_window),
                              reinterpret_cast<gpointer*>(&host->main_window));
    host->main_state_handler =
        g_signal_connect_after(main_window, "window-state-event",
                               G_CALLBACK(main_window_state_cb), host);
  }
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
  host->freeing = true;
  if (host->close_all_timeout != 0) {
    g_source_remove(host->close_all_timeout);
    host->close_all_timeout = 0;
  }
  fl_method_channel_set_method_call_handler(host->channel, nullptr, nullptr,
                                            nullptr);
  g_cancellable_cancel(host->cancellable);
  g_clear_object(&host->cancellable);
  if (host->main_window != nullptr) {
    g_signal_handler_disconnect(host->main_window, host->main_state_handler);
    g_object_remove_weak_pointer(
        G_OBJECT(host->main_window),
        reinterpret_cast<gpointer*>(&host->main_window));
    host->main_window = nullptr;
  }
  while (!host->windows.empty()) {
    destroy_window(host, host->windows.begin()->first);
  }
  g_clear_object(&host->channel);
  g_clear_object(&host->engine);
  delete host;
}
