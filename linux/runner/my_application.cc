#include "my_application.h"

#include <cstring>

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "chat_windows.h"
#include "flutter/generated_plugin_registrant.h"
#include "overlay_bridge.h"
#include "screencast/screencast_plugin.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // `hardline/windows`, and what its `setTitle` changes: the window, and the
  // header bar where there is one (it shows its own title, not the window's).
  FlMethodChannel* windows_channel;
  GtkWindow* window;
  GtkHeaderBar* header_bar;
  // Where the window is, for lib/features/settings/system/window_geometry.dart:
  // its last frame when neither maximised, tiled nor fullscreen, and a
  // pending report to Dart once it has stopped moving.
  GdkWindowState window_state;
  gint normal_width;
  gint normal_height;
  gint normal_x;
  gint normal_y;
  gboolean has_normal_position;
  guint geometry_timer;
  // `hardline/chat_windows`: chats in windows of their own.
  ChatWindowHost* chat_windows;
  // The call overlay's control channel and its window, once shown
  // (overlay_bridge.h). Lives as long as the app's engine.
  OverlayBridge* overlay_bridge;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(view));
  // `--minimized` is what the autostart entry passes. Compositors without
  // minimising (many tiling ones) simply show the window.
  if (self->dart_entrypoint_arguments != nullptr &&
      g_strv_contains(self->dart_entrypoint_arguments, "--minimized")) {
    gtk_window_iconify(GTK_WINDOW(window));
  }
  gtk_widget_show(window);
}

// The window states in which its size is not one the person chose.
static constexpr GdkWindowState kNotNormal = static_cast<GdkWindowState>(
    GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN |
    GDK_WINDOW_STATE_ICONIFIED | GDK_WINDOW_STATE_TILED |
    GDK_WINDOW_STATE_TOP_TILED | GDK_WINDOW_STATE_RIGHT_TILED |
    GDK_WINDOW_STATE_BOTTOM_TILED | GDK_WINDOW_STATE_LEFT_TILED);

// Only X11 lets an app ask where its window is, or put it somewhere.
static gboolean window_can_be_placed(GtkWindow* window) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)));
#else
  return FALSE;
#endif
}

// Whether enough of a window at (x, y) would be on some monitor's work area to
// grab it: not the case after that monitor was unplugged.
static gboolean frame_is_reachable(GtkWindow* window, gint x, gint y,
                                   gint width, gint height) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  const int monitors = gdk_display_get_n_monitors(display);
  for (int i = 0; i < monitors; i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle work;
    gdk_monitor_get_workarea(monitor, &work);
    const GdkRectangle frame = {x, y, width, height};
    GdkRectangle visible;
    if (gdk_rectangle_intersect(&frame, &work, &visible) &&
        visible.width >= 120 && visible.height >= 60) {
      return TRUE;
    }
  }
  return FALSE;
}

// The window's frame as Dart stores it, or null while it is not on screen.
static FlValue* current_geometry(MyApplication* self) {
  GtkWindow* window = self->window;
  if (window == nullptr || !gtk_widget_get_mapped(GTK_WIDGET(window)) ||
      (self->window_state & GDK_WINDOW_STATE_ICONIFIED) != 0) {
    return fl_value_new_null();
  }
  if ((self->window_state & kNotNormal) == 0) {
    gtk_window_get_size(window, &self->normal_width, &self->normal_height);
    if (window_can_be_placed(window)) {
      gtk_window_get_position(window, &self->normal_x, &self->normal_y);
      self->has_normal_position = TRUE;
    }
  }
  FlValue* geometry = fl_value_new_map();
  fl_value_set_string_take(geometry, "width",
                           fl_value_new_int(self->normal_width));
  fl_value_set_string_take(geometry, "height",
                           fl_value_new_int(self->normal_height));
  if (self->has_normal_position) {
    fl_value_set_string_take(geometry, "x", fl_value_new_int(self->normal_x));
    fl_value_set_string_take(geometry, "y", fl_value_new_int(self->normal_y));
  }
  fl_value_set_string_take(
      geometry, "maximized",
      fl_value_new_bool((self->window_state & GDK_WINDOW_STATE_MAXIMIZED) !=
                        0));
  return geometry;
}

static gboolean report_geometry_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->geometry_timer = 0;
  g_autoptr(FlValue) geometry = current_geometry(self);
  if (self->windows_channel != nullptr &&
      fl_value_get_type(geometry) == FL_VALUE_TYPE_MAP) {
    fl_method_channel_invoke_method(self->windows_channel, "geometryChanged",
                                    geometry, nullptr, nullptr, nullptr);
  }
  return G_SOURCE_REMOVE;
}

// Moving or resizing sends a stream of events; Dart hears about the frame
// once it has stayed put for half a second.
static void schedule_geometry_report(MyApplication* self) {
  if (self->geometry_timer != 0) g_source_remove(self->geometry_timer);
  self->geometry_timer = g_timeout_add(500, report_geometry_cb, self);
}

static gboolean window_configure_cb(GtkWidget* widget, GdkEventConfigure* event,
                                    gpointer user_data) {
  schedule_geometry_report(MY_APPLICATION(user_data));
  return FALSE;
}

static gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->window_state = event->new_window_state;
  schedule_geometry_report(self);
  return FALSE;
}

// Closing the main window while chat windows are open: they close first,
// through Dart, then this window closes again. Connected before the view is
// realized, so it runs before the engine's own handler, which asks the app
// whether it may quit.
static gboolean window_delete_cb(GtkWidget* widget, GdkEvent* event,
                                 gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  return self->chat_windows != nullptr &&
         chat_window_host_close_all_first(self->chat_windows);
}

static void window_destroy_cb(GtkWidget* widget, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->geometry_timer != 0) {
    g_source_remove(self->geometry_timer);
    self->geometry_timer = 0;
  }
  self->window = nullptr;
  self->header_bar = nullptr;
}

// Puts the window back as Dart stored it, before it is first shown. Without a
// position (Wayland, or a monitor that is gone) the system places it.
static gboolean restore_geometry(MyApplication* self, FlValue* args) {
  GtkWindow* window = self->window;
  if (window == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return FALSE;
  }
  FlValue* width = fl_value_lookup_string(args, "width");
  FlValue* height = fl_value_lookup_string(args, "height");
  if (width == nullptr || height == nullptr ||
      fl_value_get_type(width) != FL_VALUE_TYPE_INT ||
      fl_value_get_type(height) != FL_VALUE_TYPE_INT ||
      fl_value_get_int(width) <= 0 || fl_value_get_int(height) <= 0) {
    return FALSE;
  }
  self->normal_width = static_cast<gint>(fl_value_get_int(width));
  self->normal_height = static_cast<gint>(fl_value_get_int(height));
  gtk_window_resize(window, self->normal_width, self->normal_height);

  FlValue* x = fl_value_lookup_string(args, "x");
  FlValue* y = fl_value_lookup_string(args, "y");
  if (x != nullptr && y != nullptr && fl_value_get_type(x) == FL_VALUE_TYPE_INT &&
      fl_value_get_type(y) == FL_VALUE_TYPE_INT &&
      window_can_be_placed(window)) {
    const gint left = static_cast<gint>(fl_value_get_int(x));
    const gint top = static_cast<gint>(fl_value_get_int(y));
    if (frame_is_reachable(window, left, top, self->normal_width,
                           self->normal_height)) {
      gtk_window_move(window, left, top);
      self->normal_x = left;
      self->normal_y = top;
      self->has_normal_position = TRUE;
    }
  }

  FlValue* maximized = fl_value_lookup_string(args, "maximized");
  if (maximized != nullptr && fl_value_get_type(maximized) == FL_VALUE_TYPE_BOOL &&
      fl_value_get_bool(maximized)) {
    gtk_window_maximize(window);
  }
  return TRUE;
}

// The window's title, which names the account once there is more than one
// (lib/features/accounts/account_windows.dart), and where the window was.
static void windows_method_call_cb(FlMethodChannel* channel,
                                   FlMethodCall* method_call,
                                   gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(method_call), "setTitle") == 0 &&
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING) {
    const gchar* title = fl_value_get_string(args);
    if (self->window != nullptr) gtk_window_set_title(self->window, title);
    if (self->header_bar != nullptr) {
      gtk_header_bar_set_title(self->header_bar, title);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(fl_method_call_get_name(method_call),
                       "restoreGeometry") == 0 &&
             args != nullptr) {
    g_autoptr(FlValue) restored =
        fl_value_new_bool(restore_geometry(self, args));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(restored));
  } else if (g_strcmp0(fl_method_call_get_name(method_call), "getGeometry") ==
             0) {
    g_autoptr(FlValue) geometry = current_geometry(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(geometry));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  // Tiling Wayland compositors (niri, sway, Hyprland, river, ...) arrange and
  // close windows themselves. GTK 3 has no server-side decorations on Wayland,
  // so it would draw its own title bar with close buttons that serve no
  // purpose there. Leave the window undecorated on those desktops.
  // HARDLINE_DECORATIONS=none|system forces one or the other.
  const gchar* decorations = g_getenv("HARDLINE_DECORATIONS");
  gboolean undecorated = FALSE;
  if (g_strcmp0(decorations, "none") == 0) {
    undecorated = TRUE;
  } else if (g_strcmp0(decorations, "system") != 0) {
    const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
    if (desktop != nullptr) {
      g_autofree gchar* lower = g_ascii_strdown(desktop, -1);
      static const char* const tiling[] = {"niri", "sway",  "hyprland",
                                           "river", "i3",   "qtile", "dwl"};
      for (const char* name : tiling) {
        if (strstr(lower, name) != nullptr) {
          undecorated = TRUE;
          break;
        }
      }
    }
  }

  if (undecorated) {
    gtk_window_set_title(window, "Hardline");
    gtk_window_set_decorated(window, FALSE);
  } else if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Hardline");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    self->header_bar = header_bar;
  } else {
    gtk_window_set_title(window, "Hardline");
  }

  self->window = window;
  // Until Dart puts the window back where it was last time
  // (window_geometry.dart), before it is shown.
  self->normal_width = 1280;
  self->normal_height = 720;
  gtk_window_set_default_size(window, self->normal_width, self->normal_height);
  g_signal_connect(window, "configure-event", G_CALLBACK(window_configure_cb),
                   self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_cb),
                   self);
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroy_cb), self);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  hardline_screencast_register(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->windows_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "hardline/windows", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->windows_channel, windows_method_call_cb, self, nullptr);

  self->chat_windows = chat_window_host_new(
      fl_view_get_engine(view), window,
      undecorated      ? WindowFrame::kNone
      : use_header_bar ? WindowFrame::kHeaderBar
                       : WindowFrame::kSystem);
  self->overlay_bridge = new OverlayBridge(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  if (self->geometry_timer != 0) {
    g_source_remove(self->geometry_timer);
    self->geometry_timer = 0;
  }
  g_clear_object(&self->windows_channel);
  g_clear_pointer(&self->chat_windows, chat_window_host_free);
  delete self->overlay_bridge;
  self->overlay_bridge = nullptr;
  self->window = nullptr;
  self->header_bar = nullptr;
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
