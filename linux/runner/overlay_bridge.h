// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef RUNNER_OVERLAY_BRIDGE_H_
#define RUNNER_OVERLAY_BRIDGE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <map>
#include <memory>
#include <set>
#include <string>

#include "overlay_window.h"

// Xlib's `Display`, without Xlib's macros in every file that includes this.
struct _XDisplay;

// The app engine's side of the overlay on Linux: the `hardline/overlay`
// control channel, the relay to the overlay engine, and on X11 the watches.
// The counterpart of windows/runner/overlay_bridge.h, and the same channels
// and methods, so lib/features/overlay/ is one implementation for both.
//
// What Linux does differently:
//
//  * **Foreground application.** X11 only, from `_NET_ACTIVE_WINDOW`, and
//    reported as a process id: Dart reads the program's name from /proc, the
//    same way it does for the windows niri reports on Wayland
//    (lib/features/overlay/foreground_linux.dart).
//  * **Global hotkeys.** X11 only, as passive key grabs on the root window.
//    Wayland does not let one program take keys from the others. The ones on
//    mouse buttons are watched through XInput 2 rather than grabbed: a grab
//    would take the button from every other program.
//  * **Opacity.** GTK cannot fade a whole window on Wayland, so `setOpacity`
//    is passed to the overlay engine, which fades what it paints.
//  * **Not done:** capture exclusion (no such thing on Linux), the colour key
//    (real alpha instead) and push to talk outside the app.
class OverlayBridge {
 public:
  explicit OverlayBridge(FlBinaryMessenger* app_messenger);
  ~OverlayBridge();

  OverlayBridge(OverlayBridge const&) = delete;
  OverlayBridge& operator=(OverlayBridge const&) = delete;

 private:
  static void OnControlCall(FlMethodChannel* channel, FlMethodCall* call,
                            gpointer self);
  static void OnOverlayCall(FlMethodChannel* channel, FlMethodCall* call,
                            gpointer self);

  FlMethodResponse* HandleCall(const gchar* method, FlValue* args);

  // Destroys the overlay and its engine. See the definition.
  void DropOverlay();
  bool EnsureOverlay(std::string* failure);
  void PushState(const gchar* payload);
  // `fade` numbers a fade to zero that the overlay must confirm; see
  // `OverlayOpacity.fade` in lib/features/overlay/overlay_wire.dart.
  void PushOpacity(int alpha, unsigned fade = 0);
  void Emit(const gchar* method, FlValue* arguments);

  // A hide in two steps: the overlay fades itself out, then the window is
  // unmapped (on its `OverlayFaded`, or after a timeout).
  void FinishHide();
  void CancelHide();
  static gboolean OnHideTimeout(gpointer self);

  // X11 only; false (and nothing done) anywhere else.
  bool RegisterHotkey(int id, int modifiers, int key);
  void UnregisterHotkey(int id);
  // Win32 virtual-key codes; empty stops watching.
  bool WatchMouseButtons(std::set<int> buttons);
  FlValue* ForegroundApp();
  void ReportForeground();
#ifdef GDK_WINDOWING_X11
  static GdkFilterReturn FilterRootEvent(GdkXEvent* xevent, GdkEvent* event,
                                         gpointer self);
#ifdef HARDLINE_XINPUT
  static gboolean OnMouseEvents(gint fd, GIOCondition condition,
                                gpointer self);
  void ReportMouseButton(int key);
#endif
#endif

  FlMethodChannel* control_ = nullptr;
  FlMethodChannel* events_ = nullptr;
  FlMethodChannel* to_overlay_ = nullptr;
  std::unique_ptr<OverlayWindow> overlay_;
  bool hiding_ = false;
  guint hide_timer_ = 0;
  // The fade the current hide waits for, out of a running count.
  unsigned hide_fade_ = 0;
  unsigned fade_serial_ = 0;
  // A hide gave up waiting, so the window may still hold the last call's
  // roster. The next show replaces the overlay rather than map that.
  bool stale_ = false;

  // X11: the root window's events are watched (focus changes, hotkeys).
  bool x11_ = false;
  unsigned long last_active_window_ = 0;

  struct Grab {
    int keycode;
    unsigned int modifiers;
    bool held;
  };
  std::map<int, Grab> grabs_;

  // The mouse buttons hotkeys are bound to, and the connection they are
  // watched on while there are any.
  std::set<int> watched_buttons_;
#if defined(GDK_WINDOWING_X11) && defined(HARDLINE_XINPUT)
  _XDisplay* mouse_display_ = nullptr;
  guint mouse_source_ = 0;
  int xinput_opcode_ = 0;
#endif
};

#endif  // RUNNER_OVERLAY_BRIDGE_H_
