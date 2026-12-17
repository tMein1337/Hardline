// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef RUNNER_OVERLAY_WINDOW_H_
#define RUNNER_OVERLAY_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <string>
#include <vector>

// What `main` is passed to make an engine the overlay's. Must match
// `kOverlayEngineFlag` in lib/features/overlay/overlay_app.dart.
//
// An argument rather than an entry point because GTK's embedder has no way to
// start an engine anywhere but `main`: FlDartProject takes arguments for it,
// and nothing else.
constexpr char kOverlayEngineFlag[] = "--hardline-overlay";

// A borderless, see-through, click-through window over a whole monitor,
// hosting a second Flutter engine that draws the call HUD. The Linux
// counterpart of windows/runner/overlay_window.h, which carries the reasoning
// behind the shape of the thing; this file only says where GTK differs.
//
// **Wayland** gives a normal window no say in where it goes or what it stays
// above, so there the window is a layer-shell surface on the overlay layer,
// anchored to all four edges of one output. Compositors without layer shell
// (GNOME) cannot host the overlay at all; `UnavailableReason` says so before
// anybody switches it on.
//
// **X11** places windows where they are asked to be, and an override-redirect
// popup is stacked by the X server alone, so no window manager can push it
// behind a game. It is raised again every few seconds, as on Windows, for the
// windows that go on top of it later.
//
// Unlike Windows, both have real per-pixel alpha: the window gets an RGBA
// visual, the view a clear background, and whatever the HUD does not paint
// is the game. No colour key.
class OverlayWindow {
 public:
  // One monitor, as reported to Dart so the settings pane can offer a choice.
  struct Monitor {
    // The output's name where GDK knows it (`DP-1` on X11, the model on
    // Wayland), with a number added when two are the same.
    std::string id;
    std::string label;
    bool primary;
    GdkMonitor* monitor;  // Owned by the display.
  };

  OverlayWindow();
  ~OverlayWindow();

  OverlayWindow(OverlayWindow const&) = delete;
  OverlayWindow& operator=(OverlayWindow const&) = delete;

  // Why this desktop cannot show the overlay, as Dart's `OverlayUnavailable`
  // names it, or null when it can.
  static const char* UnavailableReason();

  // Creates the window and its engine, hidden. False if either failed, and
  // `failure` is told which step it was.
  bool Create(std::string* failure);

  bool ok() const { return view_ != nullptr; }

  FlBinaryMessenger* messenger() const;

  // False when there is no compositor to make the window see-through; it is
  // then not shown, rather than shown as an opaque sheet.
  bool Show();
  void Hide();
  bool visible() const { return visible_; }

  // Whether the window may be mapped. The bridge holds it back on the first
  // show of a session, until the overlay has drawn the call it was shown
  // for, so nothing drawn before the first fade arrived is on screen. Later
  // shows map it at once; see OverlayBridge::FinishHide for why that is
  // safe and why it has to be.
  void SetRevealed(bool revealed);

  // Whether the window has been on screen at least once.
  bool mapped_before() const { return mapped_before_; }

  // Whether the mouse falls through to whatever is underneath. Off while the
  // HUD is being dragged into place.
  void SetClickThrough(bool click_through);

  // Moves the overlay onto one monitor. An id that is not connected (any
  // more) means the primary one.
  void SetMonitor(const std::string& monitor_id);

  static std::vector<Monitor> EnumerateMonitors();

 private:
  // Maps or unmaps the window to match `wanted_`, `revealed_` and whether
  // anything composites.
  void Update();
  // The input region: none while click-through, the whole window otherwise.
  void ApplyInputRegion();
  // Puts the window on `monitor_id_`'s monitor, covering it.
  void Place();

  static gboolean OnDraw(GtkWidget* widget, cairo_t* cr, gpointer self);
  static gboolean OnDelete(GtkWidget* widget, GdkEvent* event, gpointer self);
  static void OnCompositedChanged(GdkScreen* screen, gpointer self);
  static void OnMonitorsChanged(GdkScreen* screen, gpointer self);
  static void OnRealize(GtkWidget* widget, gpointer self);
  static gboolean OnRaiseTick(gpointer self);

  GtkWindow* window_ = nullptr;
  FlView* view_ = nullptr;
  GdkScreen* screen_ = nullptr;
  gulong composited_handler_ = 0;
  gulong monitors_handler_ = 0;
  bool layer_shell_ = false;
  bool visible_ = false;
  // Whether Dart wants it shown. Apart from `visible_` because a compositor
  // that quits takes the window down, and one that comes back puts it up
  // again, without Dart knowing either happened.
  bool wanted_ = false;
  bool revealed_ = false;
  bool mapped_before_ = false;
  bool click_through_ = true;
  std::string monitor_id_;
  guint raise_timer_ = 0;
};

#endif  // RUNNER_OVERLAY_WINDOW_H_
