// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "overlay_bridge.h"

#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>

#include <unistd.h>

#include <cstdio>
#include <utility>

#ifdef GDK_WINDOWING_X11
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/extensions/XInput.h>
#include <X11/extensions/XInput2.h>
#include <X11/keysym.h>
#include <gdk/gdkx.h>
#include <glib-unix.h>
#ifdef HARDLINE_XRES
#include <X11/extensions/XRes.h>
#endif
#endif

namespace {

constexpr char kControlChannel[] = "hardline/overlay";
constexpr char kEventChannel[] = "hardline/overlay_events";
constexpr char kOverlayChannel[] = "hardline/overlay_state";

// `OverlayFaded.encode()` in lib/features/overlay/overlay_wire.dart, which
// names the fade it answers (`OverlayOpacity.fade`).
constexpr char kFadedPattern[] = "{\"kind\":\"faded\",\"fade\":%u}";
constexpr char kFadedPrefix[] = "{\"kind\":\"faded\"";

// How long a hide waits for the overlay to report it has faded before the
// window is unmapped anyway.
constexpr guint kHideTimeoutMs = 500;

// The Win32 modifier bits Dart sends (`HotkeyModifier`), whatever the system.
constexpr int kModAlt = 1;
constexpr int kModControl = 2;
constexpr int kModShift = 4;
constexpr int kModWin = 8;

FlValue* Lookup(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(map, key);
}

const gchar* StringArg(FlValue* map, const char* key) {
  FlValue* value = Lookup(map, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return "";
  }
  return fl_value_get_string(value);
}

bool BoolArg(FlValue* map, const char* key, bool fallback) {
  FlValue* value = Lookup(map, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_BOOL) {
    return fallback;
  }
  return fl_value_get_bool(value);
}

int IntArg(FlValue* map, const char* key, int fallback) {
  FlValue* value = Lookup(map, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_INT) {
    return fallback;
  }
  return static_cast<int>(fl_value_get_int(value));
}

FlMethodResponse* Respond(FlValue* value = nullptr) {
  return FL_METHOD_RESPONSE(fl_method_success_response_new(value));
}

#ifdef GDK_WINDOWING_X11
// The keysym for one of the Win32 virtual-key codes Dart's capture produces:
// letters, digits and F1-F12 (`virtualKeyFor` in hotkey_keys.dart).
KeySym KeySymForVirtualKey(int key) {
  if (key >= 'A' && key <= 'Z') return XK_a + (key - 'A');
  if (key >= '0' && key <= '9') return XK_0 + (key - '0');
  if (key >= 0x70 && key <= 0x7B) return XK_F1 + (key - 0x70);
  return NoSymbol;
}

unsigned int X11Modifiers(int modifiers) {
  unsigned int mask = 0;
  if (modifiers & kModAlt) mask |= Mod1Mask;
  if (modifiers & kModControl) mask |= ControlMask;
  if (modifiers & kModShift) mask |= ShiftMask;
  if (modifiers & kModWin) mask |= Mod4Mask;
  return mask;
}

// A grab names the exact modifier state, so Caps Lock or Num Lock being on
// would make the chord miss. Each chord is grabbed once per combination of
// the two; Num Lock is Mod2 on every common layout.
constexpr unsigned int kIgnoredModifiers[] = {0, LockMask, Mod2Mask,
                                              LockMask | Mod2Mask};

// The Win32 virtual-key code Dart uses for an X11 button, or zero. 4 to 7 are
// the wheel.
int VirtualKeyForButton(int button) {
  switch (button) {
    case 2:
      return 0x04;  // VK_MBUTTON
    case 8:
      return 0x05;  // VK_XBUTTON1
    case 9:
      return 0x06;  // VK_XBUTTON2
    default:
      return 0;
  }
}

// The button a raw press means once the user's own mappings are applied, as
// every ordinary event has it. A raw one names the button on the device.
// There are two, one after the other: the device's (`xinput set-button-map`)
// and the pointer's (`xmodmap`).
int MappedButton(Display* display, const XIRawEvent& press) {
  int button = press.detail;
  // The wheel. Not worth asking the server about at every notch.
  if (button >= 4 && button <= 7) return button;
  unsigned char map[256] = {};
  XDevice* device = XOpenDevice(display, press.sourceid);
  if (device != nullptr) {
    const int count =
        XGetDeviceButtonMapping(display, device, map, sizeof(map));
    if (button >= 1 && button <= count) button = map[button - 1];
    XCloseDevice(display, device);
  }
  const int count = XGetPointerMapping(display, map, sizeof(map));
  if (button >= 1 && button <= count) button = map[button - 1];
  return button;
}

// The modifiers a chord is matched on, with the lock keys left out.
constexpr unsigned int kChordModifiers =
    ShiftMask | ControlMask | Mod1Mask | Mod4Mask;

Display* XDisplay() {
  return GDK_DISPLAY_XDISPLAY(gdk_display_get_default());
}

Window XRoot() { return DefaultRootWindow(XDisplay()); }

// One property of `window`, or false when it is not set. `data` is XFree'd by
// the caller.
bool GetProperty(Window window, const char* name, Atom type,
                 unsigned char** data, unsigned long* count) {
  Display* display = XDisplay();
  Atom actual_type = None;
  int format = 0;
  unsigned long after = 0;
  *data = nullptr;
  gdk_x11_display_error_trap_push(gdk_display_get_default());
  const int status = XGetWindowProperty(
      display, window, XInternAtom(display, name, False), 0, 1024, False, type,
      &actual_type, &format, count, &after, data);
  gdk_x11_display_error_trap_pop_ignored(gdk_display_get_default());
  if (status != Success || *data == nullptr || *count == 0) {
    if (*data != nullptr) XFree(*data);
    *data = nullptr;
    return false;
  }
  return true;
}

Window ActiveWindow() {
  unsigned char* data = nullptr;
  unsigned long count = 0;
  if (!GetProperty(XRoot(), "_NET_ACTIVE_WINDOW", XA_WINDOW, &data, &count)) {
    return None;
  }
  const Window window = *reinterpret_cast<Window*>(data);
  XFree(data);
  return window;
}

// The process behind `window`, as the host sees it.
//
// Asked of the X server first (XRes), which knows which connection made the
// window. `_NET_WM_PID` is only what the program wrote about itself, and a
// program in a PID namespace — anything run from Flatpak, Steam's and its
// Proton games among them — writes its own namespace's number, which in the
// host's /proc is some other process or none.
long PidOf(Window window) {
#ifdef HARDLINE_XRES
  XResClientIdSpec spec = {window, XRES_CLIENT_ID_PID_MASK};
  long ids = 0;
  XResClientIdValue* values = nullptr;
  GdkDisplay* gdk_display = gdk_display_get_default();
  gdk_x11_display_error_trap_push(gdk_display);
  const Status status =
      XResQueryClientIds(XDisplay(), 1, &spec, &ids, &values);
  gdk_x11_display_error_trap_pop_ignored(gdk_display);
  if (status == Success && values != nullptr) {
    pid_t found = -1;
    for (long i = 0; i < ids && found <= 0; i++) {
      found = XResGetClientPid(&values[i]);
    }
    XResClientIdsDestroy(ids, values);
    if (found > 0) return found;
  }
#endif
  unsigned char* data = nullptr;
  unsigned long count = 0;
  if (!GetProperty(window, "_NET_WM_PID", XA_CARDINAL, &data, &count)) {
    return 0;
  }
  const long pid = *reinterpret_cast<long*>(data);
  XFree(data);
  return pid;
}

std::string TitleOf(Window window) {
  Display* display = XDisplay();
  unsigned char* data = nullptr;
  unsigned long count = 0;
  if (GetProperty(window, "_NET_WM_NAME",
                  XInternAtom(display, "UTF8_STRING", False), &data, &count)) {
    // Said to be UTF-8, which is not the same as being it. Dart's codec
    // refuses invalid UTF-8 outright, and with it the whole event.
    g_autofree gchar* valid =
        g_utf8_make_valid(reinterpret_cast<const gchar*>(data), count);
    XFree(data);
    return valid;
  }
  if (GetProperty(window, "WM_NAME", XA_STRING, &data, &count)) {
    // The old property is Latin-1.
    g_autofree gchar* converted =
        g_convert(reinterpret_cast<const gchar*>(data), count, "UTF-8",
                  "ISO-8859-1", nullptr, nullptr, nullptr);
    XFree(data);
    return converted != nullptr ? converted : "";
  }
  return std::string();
}
#endif

}  // namespace

OverlayBridge::OverlayBridge(FlBinaryMessenger* app_messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  control_ = fl_method_channel_new(app_messenger, kControlChannel,
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(control_, OnControlCall, this,
                                            nullptr);
  events_ = fl_method_channel_new(app_messenger, kEventChannel,
                                  FL_METHOD_CODEC(codec));

#ifdef GDK_WINDOWING_X11
  GdkDisplay* display = gdk_display_get_default();
  x11_ = display != nullptr && GDK_IS_X11_DISPLAY(display);
  if (x11_) {
    // Focus changes arrive as a property change on the root window; the
    // grabbed chords arrive as key events there.
    GdkWindow* root = gdk_get_default_root_window();
    gdk_window_set_events(root, static_cast<GdkEventMask>(
                                    gdk_window_get_events(root) |
                                    GDK_PROPERTY_CHANGE_MASK));
    gdk_window_add_filter(root, FilterRootEvent, this);
  }
#endif
}

OverlayBridge::~OverlayBridge() {
#ifdef GDK_WINDOWING_X11
  if (x11_) {
    while (!grabs_.empty()) UnregisterHotkey(grabs_.begin()->first);
    WatchMouseButtons({});
    gdk_window_remove_filter(gdk_get_default_root_window(), FilterRootEvent,
                             this);
  }
#endif
  CancelHide();
  DropOverlay();
  g_clear_object(&to_overlay_);
  g_clear_object(&events_);
  g_clear_object(&control_);
}

void OverlayBridge::OnControlCall(FlMethodChannel* channel,
                                  FlMethodCall* call, gpointer self) {
  g_autoptr(FlMethodResponse) response =
      static_cast<OverlayBridge*>(self)->HandleCall(
          fl_method_call_get_name(call), fl_method_call_get_args(call));
  fl_method_call_respond(call, response, nullptr);
}

// The overlay talks back on the same channel: dragged layouts, Done, ready
// and drawn. Forwarded verbatim, as on Windows.
void OverlayBridge::OnOverlayCall(FlMethodChannel* channel, FlMethodCall* call,
                                  gpointer self) {
  auto* bridge = static_cast<OverlayBridge*>(self);
  FlValue* args = fl_method_call_get_args(call);
  if (g_strcmp0(fl_method_call_get_name(call), "event") == 0 &&
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING) {
    // `OverlayFaded`, the overlay's answer to a hide, is this file's own
    // business; see FinishHide. Only the answer to the hide's own fade ends
    // it: an answer to an earlier idle fade to zero can arrive late, while
    // the overlay was since drawn at full again.
    const gchar* event = fl_value_get_string(args);
    if (g_str_has_prefix(event, kFadedPrefix)) {
      unsigned fade = 0;
      if (bridge->hiding_ && std::sscanf(event, kFadedPattern, &fade) == 1 &&
          fade == bridge->hide_fade_) {
        bridge->FinishHide();
      }
    } else {
      bridge->Emit("overlayEvent", args);
    }
  }
  g_autoptr(FlMethodResponse) response = Respond();
  fl_method_call_respond(call, response, nullptr);
}

bool OverlayBridge::EnsureOverlay(std::string* failure) {
  if (overlay_ && overlay_->ok()) return true;
  DropOverlay();
  auto overlay = std::make_unique<OverlayWindow>();
  if (!overlay->Create(failure)) return false;
  overlay_ = std::move(overlay);
  // Call video is drawn on this engine's textures. See DropOverlay.
  if (FlPluginRegistrar* registrar = overlay_->NewRegistrar()) {
    flutter_webrtc_plugin_set_overlay_registrar(registrar);
    g_object_unref(registrar);
  }

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  to_overlay_ = fl_method_channel_new(overlay_->messenger(), kOverlayChannel,
                                      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(to_overlay_, OnOverlayCall, this,
                                            nullptr);
  return true;
}

// Every way the overlay's engine ends goes through here, so that the video
// renderers on its textures are disposed while it still runs. flutter_webrtc
// lives as long as the app engine, longer than this one.
void OverlayBridge::DropOverlay() {
  if (overlay_) flutter_webrtc_plugin_set_overlay_registrar(nullptr);
  overlay_ = nullptr;
}

void OverlayBridge::PushState(const gchar* payload) {
  if (to_overlay_ == nullptr || payload == nullptr || *payload == '\0') return;
  g_autoptr(FlValue) value = fl_value_new_string(payload);
  fl_method_channel_invoke_method(to_overlay_, "state", value, nullptr,
                                  nullptr, nullptr);
}

// `OverlayOpacity` in lib/features/overlay/overlay_wire.dart.
void OverlayBridge::PushOpacity(int alpha, unsigned fade) {
  alpha = alpha < 0 ? 0 : (alpha > 255 ? 255 : alpha);
  char payload[72];
  std::snprintf(payload, sizeof(payload),
                "{\"kind\":\"opacity\",\"alpha\":%d,\"fade\":%u}", alpha,
                fade);
  PushState(payload);
}

void OverlayBridge::Emit(const gchar* method, FlValue* arguments) {
  if (events_ == nullptr) return;
  fl_method_channel_invoke_method(events_, method, arguments, nullptr, nullptr,
                                  nullptr);
}

FlMethodResponse* OverlayBridge::HandleCall(const gchar* method,
                                            FlValue* args) {
  if (g_strcmp0(method, "isSupported") == 0) {
    g_autoptr(FlValue) value = fl_value_new_bool(TRUE);
    return Respond(value);
  }

  if (g_strcmp0(method, "unavailableReason") == 0) {
    const char* reason = OverlayWindow::UnavailableReason();
    g_autoptr(FlValue) value =
        reason != nullptr ? fl_value_new_string(reason) : fl_value_new_null();
    return Respond(value);
  }

  if (g_strcmp0(method, "listMonitors") == 0) {
    g_autoptr(FlValue) list = fl_value_new_list();
    for (const OverlayWindow::Monitor& monitor :
         OverlayWindow::EnumerateMonitors()) {
      FlValue* entry = fl_value_new_map();
      fl_value_set_string_take(entry, "id",
                               fl_value_new_string(monitor.id.c_str()));
      fl_value_set_string_take(entry, "label",
                               fl_value_new_string(monitor.label.c_str()));
      fl_value_set_string_take(entry, "primary",
                               fl_value_new_bool(monitor.primary));
      fl_value_append_take(list, entry);
    }
    return Respond(list);
  }

  if (g_strcmp0(method, "show") == 0) {
    std::string failure;
    if (!EnsureOverlay(&failure)) {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "overlay_unavailable", failure.c_str(), nullptr));
    }
    CancelHide();
    if (stale_) {
      // The last hide timed out, so the window may still hold the last
      // call's roster, and mapping it would put that on screen. An engine
      // that did not answer in time is not worth keeping either: start a
      // fresh one, which announces itself and is sent everything again.
      stale_ = false;
      g_clear_object(&to_overlay_);
      DropOverlay();
      if (!EnsureOverlay(&failure)) {
        return FL_METHOD_RESPONSE(fl_method_error_response_new(
            "overlay_unavailable", failure.c_str(), nullptr));
      }
    }
    overlay_->SetMonitor(StringArg(args, "monitor"));
    overlay_->SetClickThrough(BoolArg(args, "clickThrough", true));
    // Before the state, so the frame that draws it is already at this
    // opacity. The overlay engine may not be listening yet on the first
    // show; it then announces itself and the app sends everything again.
    const int opacity = IntArg(args, "opacity", 255);
    // Mapped at once, whatever the opacity: GTK stops the engine's frames
    // while the window is unmapped, so a window held back until the call had
    // been drawn would never be drawn. Nothing stale shows meanwhile. A new
    // overlay paints nothing until it is told an opacity (see `OverlayModel`
    // in overlay_app.dart), and a hidden one was left holding an empty frame
    // (see FinishHide).
    PushOpacity(opacity);
    if (!overlay_->Show()) {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "overlay_unavailable", "There is no compositing manager.", nullptr));
    }
    PushState(StringArg(args, "state"));
    return Respond();
  }

  if (g_strcmp0(method, "hide") == 0) {
    if (overlay_ && overlay_->visible()) {
      // Not unmapped yet: first the overlay draws itself empty, so that the
      // frame the window holds when it is mapped for the next call is not
      // this call's roster. See FinishHide.
      hiding_ = true;
      hide_fade_ = ++fade_serial_;
      overlay_->SetClickThrough(true);
      PushOpacity(0, hide_fade_);
      if (hide_timer_ != 0) g_source_remove(hide_timer_);
      hide_timer_ = g_timeout_add(kHideTimeoutMs, OnHideTimeout, this);
    } else if (overlay_) {
      // Not on screen now, but maybe taken down mid-call (an X11 compositor
      // that quit) while holding the roster, with no chance to draw itself
      // empty since: GTK draws nothing while unmapped. See `stale_`.
      overlay_->Hide();
      stale_ = true;
    }
    return Respond();
  }

  if (g_strcmp0(method, "setClickThrough") == 0) {
    if (overlay_) overlay_->SetClickThrough(BoolArg(args, "value", true));
    return Respond();
  }

  if (g_strcmp0(method, "setOpacity") == 0) {
    PushOpacity(IntArg(args, "value", 255));
    return Respond();
  }

  if (g_strcmp0(method, "setMonitor") == 0) {
    if (overlay_) overlay_->SetMonitor(StringArg(args, "id"));
    return Respond();
  }

  // Real alpha needs no key, and Linux cannot keep a window out of captures.
  // Answered rather than left unimplemented: Dart sends both unconditionally.
  if (g_strcmp0(method, "setChromaKey") == 0 ||
      g_strcmp0(method, "setCaptureExclusion") == 0) {
    return Respond();
  }

  if (g_strcmp0(method, "pushState") == 0) {
    PushState(StringArg(args, "state"));
    return Respond();
  }

  if (g_strcmp0(method, "registerHotkey") == 0) {
    g_autoptr(FlValue) value = fl_value_new_bool(
        RegisterHotkey(IntArg(args, "id", 0), IntArg(args, "modifiers", 0),
                       IntArg(args, "key", 0)));
    return Respond(value);
  }

  if (g_strcmp0(method, "unregisterHotkey") == 0) {
    UnregisterHotkey(IntArg(args, "id", 0));
    return Respond();
  }

  if (g_strcmp0(method, "watchMouseButtons") == 0) {
    std::set<int> buttons;
    FlValue* list = Lookup(args, "buttons");
    if (list != nullptr && fl_value_get_type(list) == FL_VALUE_TYPE_LIST) {
      for (size_t i = 0; i < fl_value_get_length(list); i++) {
        FlValue* entry = fl_value_get_list_value(list, i);
        if (fl_value_get_type(entry) != FL_VALUE_TYPE_INT) continue;
        buttons.insert(static_cast<int>(fl_value_get_int(entry)));
      }
    }
    g_autoptr(FlValue) value =
        fl_value_new_bool(WatchMouseButtons(std::move(buttons)));
    return Respond(value);
  }

  if (g_strcmp0(method, "setPushToTalkKey") == 0) {
    g_autoptr(FlValue) value = fl_value_new_bool(FALSE);
    return Respond(value);
  }

  if (g_strcmp0(method, "foregroundApp") == 0) {
    g_autoptr(FlValue) value = ForegroundApp();
    return Respond(value);
  }

  return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
}

void OverlayBridge::FinishHide() {
  CancelHide();
  if (overlay_) overlay_->Hide();
}

void OverlayBridge::CancelHide() {
  hiding_ = false;
  if (hide_timer_ != 0) {
    g_source_remove(hide_timer_);
    hide_timer_ = 0;
  }
}

gboolean OverlayBridge::OnHideTimeout(gpointer self) {
  auto* bridge = static_cast<OverlayBridge*>(self);
  // Removed by returning; FinishHide must not remove it again.
  bridge->hide_timer_ = 0;
  // Unmapped without the empty frame: see `stale_`.
  bridge->stale_ = true;
  bridge->FinishHide();
  return G_SOURCE_REMOVE;
}

bool OverlayBridge::RegisterHotkey(int id, int modifiers, int key) {
  UnregisterHotkey(id);
#ifdef GDK_WINDOWING_X11
  if (!x11_) return false;
  const KeySym keysym = KeySymForVirtualKey(key);
  if (keysym == NoSymbol) return false;
  Display* display = XDisplay();
  const int keycode = XKeysymToKeycode(display, keysym);
  if (keycode == 0) return false;
  const unsigned int mask = X11Modifiers(modifiers);

  // Another client holding the chord makes the grab fail with BadAccess, and
  // asynchronously: the error is only known once the server has answered.
  GdkDisplay* gdk_display = gdk_display_get_default();
  gdk_x11_display_error_trap_push(gdk_display);
  for (unsigned int ignored : kIgnoredModifiers) {
    XGrabKey(display, keycode, mask | ignored, XRoot(), False, GrabModeAsync,
             GrabModeAsync);
  }
  XSync(display, False);
  if (gdk_x11_display_error_trap_pop(gdk_display) != 0) {
    // Whatever part of it did succeed is given back.
    gdk_x11_display_error_trap_push(gdk_display);
    for (unsigned int ignored : kIgnoredModifiers) {
      XUngrabKey(display, keycode, mask | ignored, XRoot());
    }
    gdk_x11_display_error_trap_pop_ignored(gdk_display);
    return false;
  }
  grabs_[id] = {keycode, mask, false};
  return true;
#else
  (void)id;
  (void)modifiers;
  (void)key;
  return false;
#endif
}

void OverlayBridge::UnregisterHotkey(int id) {
  auto it = grabs_.find(id);
  if (it == grabs_.end()) return;
#ifdef GDK_WINDOWING_X11
  Display* display = XDisplay();
  GdkDisplay* gdk_display = gdk_display_get_default();
  gdk_x11_display_error_trap_push(gdk_display);
  for (unsigned int ignored : kIgnoredModifiers) {
    XUngrabKey(display, it->second.keycode, it->second.modifiers | ignored,
               XRoot());
  }
  gdk_x11_display_error_trap_pop_ignored(gdk_display);
#endif
  grabs_.erase(it);
}

bool OverlayBridge::WatchMouseButtons(std::set<int> buttons) {
  watched_buttons_ = std::move(buttons);
#ifdef GDK_WINDOWING_X11
  if (watched_buttons_.empty()) {
    if (mouse_source_ != 0) g_source_remove(mouse_source_);
    mouse_source_ = 0;
    if (mouse_display_ != nullptr) XCloseDisplay(mouse_display_);
    mouse_display_ = nullptr;
    return true;
  }
  if (!x11_) return false;
  if (mouse_display_ != nullptr) return true;

  // A connection of its own: which raw events arrive is chosen per connection
  // and window, and GDK has already chosen for its own on the root window.
  Display* display = XOpenDisplay(DisplayString(XDisplay()));
  if (display == nullptr) return false;
  int event = 0;
  int error = 0;
  int major = 2;
  // From 2.1 on, raw events also arrive while another program has a grab, as
  // games and open menus do; from 2.2 on, they name the device.
  int minor = 2;
  if (!XQueryExtension(display, "XInputExtension", &xinput_opcode_, &event,
                       &error) ||
      XIQueryVersion(display, &major, &minor) != Success) {
    XCloseDisplay(display);
    return false;
  }
  unsigned char bits[XIMaskLen(XI_LASTEVENT)] = {};
  XISetMask(bits, XI_RawButtonPress);
  XIEventMask mask = {XIAllMasterDevices, sizeof(bits), bits};
  XISelectEvents(display, DefaultRootWindow(display), &mask, 1);
  XFlush(display);
  mouse_display_ = display;
  mouse_source_ = g_unix_fd_add(
      ConnectionNumber(display),
      static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR), OnMouseEvents,
      this);
  return true;
#else
  return watched_buttons_.empty();
#endif
}

#ifdef GDK_WINDOWING_X11
gboolean OverlayBridge::OnMouseEvents(gint, GIOCondition, gpointer self) {
  auto* bridge = static_cast<OverlayBridge*>(self);
  Display* display = bridge->mouse_display_;
  while (XPending(display) > 0) {
    XEvent event;
    XNextEvent(display, &event);
    if (event.type != GenericEvent ||
        event.xcookie.extension != bridge->xinput_opcode_ ||
        !XGetEventData(display, &event.xcookie)) {
      continue;
    }
    int key = 0;
    if (event.xcookie.evtype == XI_RawButtonPress) {
      key = VirtualKeyForButton(MappedButton(
          display, *static_cast<XIRawEvent*>(event.xcookie.data)));
    }
    XFreeEventData(display, &event.xcookie);
    if (key != 0 && bridge->watched_buttons_.count(key) != 0) {
      bridge->ReportMouseButton(key);
    }
  }
  return G_SOURCE_CONTINUE;
}

void OverlayBridge::ReportMouseButton(int key) {
  // A raw event does not say which modifiers are held.
  Window root = None;
  Window child = None;
  int x = 0;
  int y = 0;
  unsigned int state = 0;
  XQueryPointer(mouse_display_, DefaultRootWindow(mouse_display_), &root,
                &child, &x, &y, &x, &y, &state);
  int modifiers = 0;
  if (state & Mod1Mask) modifiers |= kModAlt;
  if (state & ControlMask) modifiers |= kModControl;
  if (state & ShiftMask) modifiers |= kModShift;
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "key", fl_value_new_int(key));
  fl_value_set_string_take(value, "modifiers", fl_value_new_int(modifiers));
  Emit("mouseButton", value);
}
#endif

FlValue* OverlayBridge::ForegroundApp() {
  FlValue* result = fl_value_new_map();
#ifdef GDK_WINDOWING_X11
  if (!x11_) return result;
  const Window window = ActiveWindow();
  if (window == None) return result;
  const long pid = PidOf(window);
  fl_value_set_string_take(result, "pid", fl_value_new_int(pid));
  fl_value_set_string_take(result, "title",
                           fl_value_new_string(TitleOf(window).c_str()));
#endif
  return result;
}

void OverlayBridge::ReportForeground() {
#ifdef GDK_WINDOWING_X11
  const Window window = ActiveWindow();
  if (window == None || window == last_active_window_) return;
  last_active_window_ = window;
  // Hardline's own windows, the overlay among them, are not a game.
  const long pid = PidOf(window);
  if (pid <= 0 || pid == static_cast<long>(getpid())) return;
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "pid", fl_value_new_int(pid));
  fl_value_set_string_take(value, "title",
                           fl_value_new_string(TitleOf(window).c_str()));
  Emit("foregroundApp", value);
#endif
}

#ifdef GDK_WINDOWING_X11
GdkFilterReturn OverlayBridge::FilterRootEvent(GdkXEvent* xevent, GdkEvent*,
                                               gpointer self) {
  auto* bridge = static_cast<OverlayBridge*>(self);
  auto* event = static_cast<XEvent*>(xevent);

  if (event->type == PropertyNotify) {
    static Atom active = None;
    if (active == None) {
      active = XInternAtom(XDisplay(), "_NET_ACTIVE_WINDOW", False);
    }
    if (event->xproperty.atom == active) bridge->ReportForeground();
    return GDK_FILTER_CONTINUE;
  }

  if (event->type != KeyPress && event->type != KeyRelease) {
    return GDK_FILTER_CONTINUE;
  }
  const unsigned int state = event->xkey.state & kChordModifiers;
  for (auto& [id, grab] : bridge->grabs_) {
    if (static_cast<int>(event->xkey.keycode) != grab.keycode) continue;
    if (event->type == KeyRelease) {
      grab.held = false;
      continue;
    }
    if (state != grab.modifiers) continue;
    // Held down, a key repeats as more presses (GDK turns on detectable
    // auto-repeat, so without releases in between). One chord, one action,
    // as MOD_NOREPEAT does on Windows.
    if (grab.held) return GDK_FILTER_REMOVE;
    grab.held = true;
    g_autoptr(FlValue) value = fl_value_new_int(id);
    bridge->Emit("hotkey", value);
    return GDK_FILTER_REMOVE;
  }
  return GDK_FILTER_CONTINUE;
}
#endif
