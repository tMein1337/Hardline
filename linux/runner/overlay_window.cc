// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "overlay_window.h"

#include <map>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif
#ifdef HARDLINE_LAYER_SHELL
#include <gtk-layer-shell/gtk-layer-shell.h>
#endif

namespace {

// How often an X11 overlay is raised back on top, in milliseconds. The same
// interval as on Windows, for the same reason: nothing announces that another
// window has gone over it.
constexpr guint kRaiseInterval = 2000;

bool IsX11(GdkDisplay* display) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(display);
#else
  return false;
#endif
}

bool IsWayland(GdkDisplay* display) {
#ifdef GDK_WINDOWING_WAYLAND
  return GDK_IS_WAYLAND_DISPLAY(display);
#else
  return false;
#endif
}

bool HasLayerShell() {
#ifdef HARDLINE_LAYER_SHELL
  return gtk_layer_is_supported();
#else
  return false;
#endif
}

}  // namespace

OverlayWindow::OverlayWindow() = default;

OverlayWindow::~OverlayWindow() {
  if (raise_timer_ != 0) g_source_remove(raise_timer_);
  if (screen_ != nullptr && composited_handler_ != 0) {
    g_signal_handler_disconnect(screen_, composited_handler_);
  }
  if (screen_ != nullptr && monitors_handler_ != 0) {
    g_signal_handler_disconnect(screen_, monitors_handler_);
  }
  // Takes the view, and with it the engine, along.
  if (window_ != nullptr) gtk_widget_destroy(GTK_WIDGET(window_));
}

const char* OverlayWindow::UnavailableReason() {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return nullptr;
  if (IsWayland(display) && !HasLayerShell()) return "noLayerShell";
  if (IsX11(display) && !gdk_screen_is_composited(gdk_screen_get_default())) {
    return "noCompositing";
  }
  return nullptr;
}

std::vector<OverlayWindow::Monitor> OverlayWindow::EnumerateMonitors() {
  std::vector<Monitor> monitors;
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return monitors;

  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  const int count = gdk_display_get_n_monitors(display);
  // Wayland has no primary monitor; the first one stands in, as it does for
  // every other program that asks.
  if (primary == nullptr && count > 0) {
    primary = gdk_display_get_monitor(display, 0);
  }

  auto name_of = [display](int i) {
    const char* model =
        gdk_monitor_get_model(gdk_display_get_monitor(display, i));
    return model != nullptr && *model != '\0'
               ? std::string(model)
               : "Monitor " + std::to_string(i + 1);
  };
  std::map<std::string, int> uses;
  for (int i = 0; i < count; i++) uses[name_of(i)]++;

  for (int i = 0; i < count; i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    const std::string name = name_of(i);
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    // Two identical screens report the same model on Wayland, where GTK 3
    // knows no connector name. Told apart by where they sit in the desktop
    // layout, which the compositor's configuration fixes, rather than by
    // the order GDK lists them in, which follows the order the outputs were
    // announced and can change with a replug or a compositor restart.
    std::string id = uses[name] == 1
                         ? name
                         : name + " at " + std::to_string(geometry.x) + "," +
                               std::to_string(geometry.y);

    const int scale = gdk_monitor_get_scale_factor(monitor);
    const bool is_primary = monitor == primary;
    // Physical pixels, as on Windows: what the monitor is sold as.
    std::string label = id + ", " + std::to_string(geometry.width * scale) +
                        "x" + std::to_string(geometry.height * scale);
    if (is_primary) label += " (primary)";
    monitors.push_back({id, label, is_primary, monitor});
  }
  return monitors;
}

bool OverlayWindow::Create(std::string* failure) {
  auto fail = [failure](const char* step) {
    if (failure != nullptr) *failure = step;
    return false;
  };

  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return fail("There is no display.");
  if (const char* reason = UnavailableReason()) {
    return fail(g_strcmp0(reason, "noLayerShell") == 0
                    ? "The compositor has no layer shell."
                    : "There is no compositing manager.");
  }
  const bool x11 = IsX11(display);

  // On X11 an override-redirect popup: the window manager never sees it, so
  // it cannot put it behind a fullscreen game, decorate it, give it a taskbar
  // entry or hand it the focus. On Wayland a popup needs a parent surface, so
  // there it is a toplevel that layer shell turns into something else.
  window_ = GTK_WINDOW(gtk_window_new(x11 ? GTK_WINDOW_POPUP : GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(window_, "Hardline Overlay");
  gtk_window_set_decorated(window_, FALSE);
  gtk_window_set_skip_taskbar_hint(window_, TRUE);
  gtk_window_set_skip_pager_hint(window_, TRUE);
  gtk_window_set_accept_focus(window_, FALSE);
  gtk_window_set_focus_on_map(window_, FALSE);
  gtk_window_set_keep_above(window_, TRUE);

  // Per-pixel alpha. Without an RGBA visual X11 composites the window as
  // opaque, which would be a black sheet over the monitor.
  screen_ = gtk_window_get_screen(window_);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen_);
  if (visual == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(window_));
    window_ = nullptr;
    return fail("The screen has no RGBA visual.");
  }
  gtk_widget_set_visual(GTK_WIDGET(window_), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window_), TRUE);
  g_signal_connect(window_, "draw", G_CALLBACK(OnDraw), this);
  // The overlay is never closed, only hidden, as on Windows.
  g_signal_connect(window_, "delete-event", G_CALLBACK(OnDelete), this);
  g_signal_connect(window_, "realize", G_CALLBACK(OnRealize), this);
  // A compositing manager that quits takes the transparency with it. Hidden
  // then, rather than left as an opaque sheet; see OnCompositedChanged.
  composited_handler_ = g_signal_connect(
      screen_, "composited-changed", G_CALLBACK(OnCompositedChanged), this);
  monitors_handler_ = g_signal_connect(
      screen_, "monitors-changed", G_CALLBACK(OnMonitorsChanged), this);

#ifdef HARDLINE_LAYER_SHELL
  if (!x11) {
    // Before the window is realized: a surface's role is fixed when it is
    // created.
    gtk_layer_init_for_window(window_);
    gtk_layer_set_layer(window_, GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_namespace(window_, "hardline-overlay");
    gtk_layer_set_anchor(window_, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    gtk_layer_set_anchor(window_, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
    gtk_layer_set_anchor(window_, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    gtk_layer_set_anchor(window_, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
    // Covers panels and bars rather than being placed between them, and
    // pushes nothing aside.
    gtk_layer_set_exclusive_zone(window_, -1);
    gtk_layer_set_keyboard_mode(window_, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
    layer_shell_ = true;
  }
#endif

  // No plugins are registered on this engine, for the reason given in
  // windows/runner/overlay_window.h: flutter_webrtc's plugin keeps process-wide
  // state that a second registration would take over.
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  char* arguments[] = {const_cast<char*>(kOverlayEngineFlag), nullptr};
  fl_dart_project_set_dart_entrypoint_arguments(project, arguments);
  view_ = fl_view_new(project);
  if (view_ == nullptr) {
    gtk_widget_destroy(GTK_WIDGET(window_));
    window_ = nullptr;
    return fail("The overlay's Flutter view could not be created.");
  }
  // Clear, so the view paints nothing under what Dart draws.
  const GdkRGBA clear = {0, 0, 0, 0};
  fl_view_set_background_color(view_, &clear);
  gtk_widget_show(GTK_WIDGET(view_));
  gtk_container_add(GTK_CONTAINER(window_), GTK_WIDGET(view_));

  // Pick the primary monitor now, so the engine starts at the right size.
  SetMonitor(std::string());
  // The view starts its engine when it is realized, which needs the window
  // realized first. Hidden still: it is shown at zero opacity once Dart asks.
  gtk_widget_realize(GTK_WIDGET(view_));
  return true;
}

FlBinaryMessenger* OverlayWindow::messenger() const {
  return view_ != nullptr ? fl_engine_get_binary_messenger(fl_view_get_engine(view_))
                          : nullptr;
}

FlPluginRegistrar* OverlayWindow::NewRegistrar() const {
  return view_ != nullptr
             ? fl_plugin_registry_get_registrar_for_plugin(
                   FL_PLUGIN_REGISTRY(view_), "HardlineOverlayVideo")
             : nullptr;
}

bool OverlayWindow::Show() {
  if (window_ == nullptr) return false;
  // Not while there is no compositor to make it see-through. Not wanted
  // either, then: Dart was told it failed and will not hide it, so a
  // compositor starting later must not bring it up.
  if (!wanted_ && !gdk_screen_is_composited(screen_)) return false;
  wanted_ = true;
  Update();
  return true;
}

void OverlayWindow::Hide() {
  wanted_ = false;
  Update();
}

void OverlayWindow::Update() {
  if (window_ == nullptr) return;
  const bool show =
      wanted_ && gdk_screen_is_composited(screen_);
  if (show == visible_) return;
  visible_ = show;
  if (!show) {
    if (raise_timer_ != 0) {
      g_source_remove(raise_timer_);
      raise_timer_ = 0;
    }
    gtk_widget_hide(GTK_WIDGET(window_));
    return;
  }
  gtk_widget_show(GTK_WIDGET(window_));
  ApplyInputRegion();
  if (!layer_shell_) {
    GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window_));
    if (gdk_window != nullptr) gdk_window_raise(gdk_window);
    if (raise_timer_ == 0) {
      raise_timer_ = g_timeout_add(kRaiseInterval, OnRaiseTick, this);
    }
  }
}

void OverlayWindow::SetClickThrough(bool click_through) {
  click_through_ = click_through;
  if (window_ == nullptr) return;
#ifdef HARDLINE_LAYER_SHELL
  if (layer_shell_) {
    // The keyboard only while the HUD is being arranged, and only when it is
    // clicked: exclusive would take it from the game the moment edit mode
    // starts.
    gtk_layer_set_keyboard_mode(
        window_, click_through ? GTK_LAYER_SHELL_KEYBOARD_MODE_NONE
                               : GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND);
  }
#endif
  ApplyInputRegion();
}

void OverlayWindow::ApplyInputRegion() {
  GdkWindow* gdk_window =
      window_ != nullptr ? gtk_widget_get_window(GTK_WIDGET(window_)) : nullptr;
  if (gdk_window == nullptr) return;
  if (click_through_) {
    // An empty input region: every click goes to whatever is below. XShape
    // on X11, the surface's input region on Wayland.
    cairo_region_t* empty = cairo_region_create();
    gdk_window_input_shape_combine_region(gdk_window, empty, 0, 0);
    cairo_region_destroy(empty);
  } else {
    gdk_window_input_shape_combine_region(gdk_window, nullptr, 0, 0);
  }
}

void OverlayWindow::SetMonitor(const std::string& monitor_id) {
  if (window_ == nullptr) return;
  monitor_id_ = monitor_id;
  Place();
}

void OverlayWindow::Place() {
  const std::vector<Monitor> monitors = EnumerateMonitors();
  if (monitors.empty()) return;

  const Monitor* chosen = nullptr;
  for (const Monitor& monitor : monitors) {
    if (!monitor_id_.empty() && monitor.id == monitor_id_) chosen = &monitor;
  }
  // Unplugged since the layout was saved, or never chosen: the primary one.
  if (chosen == nullptr) {
    for (const Monitor& monitor : monitors) {
      if (monitor.primary) chosen = &monitor;
    }
  }
  if (chosen == nullptr) chosen = &monitors.front();

#ifdef HARDLINE_LAYER_SHELL
  if (layer_shell_) {
    // Anchored to all four edges, the compositor sizes it to the output.
    gtk_layer_set_monitor(window_, chosen->monitor);
    return;
  }
#endif
  GdkRectangle geometry;
  gdk_monitor_get_geometry(chosen->monitor, &geometry);
  gtk_window_move(window_, geometry.x, geometry.y);
  gtk_window_resize(window_, geometry.width, geometry.height);
  gtk_widget_set_size_request(GTK_WIDGET(window_), geometry.width,
                              geometry.height);
}

gboolean OverlayWindow::OnDraw(GtkWidget* widget, cairo_t* cr, gpointer) {
  // Clear to nothing before the view draws, so what was in the buffer before
  // (or nothing at all, before Flutter's first frame) is not on screen.
  cairo_save(cr);
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_paint(cr);
  cairo_restore(cr);
  return FALSE;
}

gboolean OverlayWindow::OnDelete(GtkWidget*, GdkEvent*, gpointer) {
  // The overlay is never closed. Dart decides when it is hidden.
  return TRUE;
}

void OverlayWindow::OnRealize(GtkWidget*, gpointer self) {
  static_cast<OverlayWindow*>(self)->ApplyInputRegion();
}

void OverlayWindow::OnCompositedChanged(GdkScreen*, gpointer self) {
  // Down while nothing composites, and back when something does; see
  // `wanted_`.
  static_cast<OverlayWindow*>(self)->Update();
}

void OverlayWindow::OnMonitorsChanged(GdkScreen*, gpointer self) {
  auto* overlay = static_cast<OverlayWindow*>(self);
  // The monitor may be gone, or a different size. On Wayland the compositor
  // also ends the layer surface of an output that went away; unmapping and
  // mapping again gives the window a new one, on the monitor Place chose.
  const bool remap = overlay->layer_shell_ && overlay->visible_;
  if (remap) {
    overlay->visible_ = false;
    gtk_widget_hide(GTK_WIDGET(overlay->window_));
  }
  overlay->Place();
  overlay->Update();
}

gboolean OverlayWindow::OnRaiseTick(gpointer self) {
  auto* overlay = static_cast<OverlayWindow*>(self);
  GdkWindow* gdk_window =
      overlay->window_ != nullptr
          ? gtk_widget_get_window(GTK_WIDGET(overlay->window_))
          : nullptr;
  if (gdk_window != nullptr && overlay->visible_) gdk_window_raise(gdk_window);
  return G_SOURCE_CONTINUE;
}
