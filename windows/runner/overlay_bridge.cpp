// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "overlay_bridge.h"

#include <flutter/standard_method_codec.h>
#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>
#include <psapi.h>

#include <cwctype>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr char kControlChannel[] = "hardline/overlay";
constexpr char kEventChannel[] = "hardline/overlay_events";
constexpr char kOverlayChannel[] = "hardline/overlay_state";

constexpr wchar_t kMessageWindowClass[] = L"HARDLINE_OVERLAY_BRIDGE";

// While the push-to-talk key is held, how often Windows is asked whether it
// still is. See `CheckPushToTalkStillHeld`.
constexpr UINT_PTR kPushToTalkCheckTimer = 1;
constexpr UINT kPushToTalkCheckMs = 250;

// HID usage page and usages for raw input: generic desktop, mouse, keyboard.
constexpr USHORT kUsagePageGeneric = 0x01;
constexpr USHORT kUsageMouse = 0x02;
constexpr USHORT kUsageKeyboard = 0x06;

bool IsMouseKey(int key) {
  return key == VK_MBUTTON || key == VK_XBUTTON1 || key == VK_XBUTTON2;
}

// The buttons a raw mouse report says went down, as virtual-key codes.
std::vector<int> ButtonsPressed(USHORT flags) {
  std::vector<int> pressed;
  if (flags & RI_MOUSE_MIDDLE_BUTTON_DOWN) pressed.push_back(VK_MBUTTON);
  if (flags & RI_MOUSE_BUTTON_4_DOWN) pressed.push_back(VK_XBUTTON1);
  if (flags & RI_MOUSE_BUTTON_5_DOWN) pressed.push_back(VK_XBUTTON2);
  return pressed;
}

// The modifiers held right now, as the MOD_* bits `RegisterHotKey` takes.
int HeldModifiers() {
  int modifiers = 0;
  if (::GetAsyncKeyState(VK_MENU) & 0x8000) modifiers |= MOD_ALT;
  if (::GetAsyncKeyState(VK_CONTROL) & 0x8000) modifiers |= MOD_CONTROL;
  if (::GetAsyncKeyState(VK_SHIFT) & 0x8000) modifiers |= MOD_SHIFT;
  return modifiers;
}

// Raw input reports the generic Shift, Ctrl and Alt. Push to talk stores the
// left and right ones apart, which is what Dart's capture records.
int SidedVirtualKey(const RAWKEYBOARD& keyboard) {
  const bool e0 = (keyboard.Flags & RI_KEY_E0) != 0;
  switch (keyboard.VKey) {
    case VK_SHIFT:
      // 0x36 is the right Shift's scan code; the left one is 0x2A.
      return keyboard.MakeCode == 0x36 ? VK_RSHIFT : VK_LSHIFT;
    case VK_CONTROL:
      return e0 ? VK_RCONTROL : VK_LCONTROL;
    case VK_MENU:
      return e0 ? VK_RMENU : VK_LMENU;
    default:
      return keyboard.VKey;
  }
}

// Registers or removes one raw-input device class for `target`.
bool RegisterRawDevice(USHORT usage, HWND target, bool on) {
  RAWINPUTDEVICE device = {};
  device.usUsagePage = kUsagePageGeneric;
  device.usUsage = usage;
  // INPUTSINK: delivered while another application is in front, which is the
  // whole point -- the key is pressed inside a game. Not NOLEGACY: the
  // ordinary key messages every window relies on stay exactly as they were.
  device.dwFlags = on ? RIDEV_INPUTSINK : RIDEV_REMOVE;
  device.hwndTarget = on ? target : nullptr;
  return ::RegisterRawInputDevices(&device, 1, sizeof(device)) != FALSE;
}

// The one bridge. A WinEvent hook and a window procedure are both C callbacks
// with no user pointer worth the name, and there is exactly one bridge per
// process, so a file-scope pointer is honest about the situation rather than
// pretending to a generality that does not exist.
OverlayBridge* g_bridge = nullptr;

const EncodableValue* Lookup(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(std::string(key)));
  return it == map.end() ? nullptr : &it->second;
}

std::string StringArg(const EncodableMap& map, const char* key) {
  const EncodableValue* value = Lookup(map, key);
  if (!value || !std::holds_alternative<std::string>(*value)) return {};
  return std::get<std::string>(*value);
}

bool BoolArg(const EncodableMap& map, const char* key, bool fallback) {
  const EncodableValue* value = Lookup(map, key);
  if (!value || !std::holds_alternative<bool>(*value)) return fallback;
  return std::get<bool>(*value);
}

int IntArg(const EncodableMap& map, const char* key, int fallback) {
  const EncodableValue* value = Lookup(map, key);
  if (!value) return fallback;
  if (std::holds_alternative<int32_t>(*value)) {
    return std::get<int32_t>(*value);
  }
  if (std::holds_alternative<int64_t>(*value)) {
    return static_cast<int>(std::get<int64_t>(*value));
  }
  return fallback;
}

const EncodableMap* AsMap(const EncodableValue* value) {
  if (!value || !std::holds_alternative<EncodableMap>(*value)) return nullptr;
  return &std::get<EncodableMap>(*value);
}

std::string Narrow(const wchar_t* wide, size_t length) {
  if (!wide || length == 0) return std::string();
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(length),
                                   nullptr, 0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, static_cast<int>(length), out.data(),
                        size, nullptr, nullptr);
  return out;
}

// The foreground window's executable, lowercased, without its directory.
//
// `QueryFullProcessImageNameW` with PROCESS_QUERY_LIMITED_INFORMATION rather
// than reading the module list: limited information is the least this can ask
// for and the only variant that succeeds against an elevated process, which
// several launchers are.
std::string ExecutableOf(HWND window) {
  DWORD pid = 0;
  ::GetWindowThreadProcessId(window, &pid);
  if (pid == 0) return {};

  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};

  wchar_t path[MAX_PATH] = {};
  DWORD length = MAX_PATH;
  const BOOL ok = ::QueryFullProcessImageNameW(process, 0, path, &length);
  ::CloseHandle(process);
  if (!ok || length == 0) return {};

  const wchar_t* name = path;
  for (DWORD i = 0; i < length; i++) {
    if (path[i] == L'\\' || path[i] == L'/') name = path + i + 1;
  }

  std::wstring lowered(name);
  for (wchar_t& c : lowered) c = static_cast<wchar_t>(::towlower(c));
  return Narrow(lowered.c_str(), lowered.size());
}

std::string TitleOf(HWND window) {
  const int length = ::GetWindowTextLengthW(window);
  if (length <= 0) return {};
  std::wstring buffer(static_cast<size_t>(length) + 1, L'\0');
  const int copied =
      ::GetWindowTextW(window, buffer.data(), static_cast<int>(buffer.size()));
  if (copied <= 0) return {};
  return Narrow(buffer.c_str(), static_cast<size_t>(copied));
}

}  // namespace

OverlayBridge::OverlayBridge(flutter::BinaryMessenger* app_messenger,
                             const flutter::DartProject& project)
    : app_messenger_(app_messenger), project_(project) {
  g_bridge = this;

  control_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      app_messenger_, kControlChannel,
      &flutter::StandardMethodCodec::GetInstance());
  control_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleCall(call, std::move(result));
      });

  events_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      app_messenger_, kEventChannel,
      &flutter::StandardMethodCodec::GetInstance());

  CreateMessageWindow();

  // WINEVENT_OUTOFCONTEXT: the callback is delivered while this thread pumps
  // messages, so it lands on the platform thread with the engines, and nothing
  // is injected into the watched process.
  foreground_hook_ = ::SetWinEventHook(
      EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr,
      &OverlayBridge::ForegroundHook, 0, 0,
      WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
}

OverlayBridge::~OverlayBridge() {
  if (foreground_hook_) ::UnhookWinEvent(foreground_hook_);
  // Before the window goes: raw input registered to a destroyed window is not
  // removed with it. Directly rather than through `SetPushToTalkKey`, which
  // would tell an engine that is shutting down that the key came up.
  if (raw_keyboard_) RegisterRawDevice(kUsageKeyboard, nullptr, false);
  if (raw_mouse_) RegisterRawDevice(kUsageMouse, nullptr, false);
  if (message_window_) {
    // Any hotkey still registered dies with the window it was registered on.
    ::DestroyWindow(message_window_);
  }
  // Before the overlay engine goes: any video texture still on it is released
  // while its registrar exists. Usually there is none left -- the app engine
  // is destroyed first and releases them itself.
  if (overlay_) FlutterWebRTCPluginSetOverlayRegistrar(nullptr);
  overlay_ = nullptr;
  g_bridge = nullptr;
}

bool OverlayBridge::CreateMessageWindow() {
  static bool registered = false;
  if (!registered) {
    WNDCLASSW window_class = {};
    window_class.lpszClassName = kMessageWindowClass;
    window_class.lpfnWndProc = &OverlayBridge::MessageWindowProc;
    window_class.hInstance = ::GetModuleHandle(nullptr);
    if (!::RegisterClassW(&window_class)) return false;
    registered = true;
  }

  message_window_ = ::CreateWindowExW(
      0, kMessageWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
      ::GetModuleHandle(nullptr), nullptr);
  return message_window_ != nullptr;
}

bool OverlayBridge::EnsureOverlay(std::string* failure) {
  if (overlay_ && overlay_->ok()) return true;

  // A broken engine is replaced below. Its video textures go first, while
  // the registrar they were made on still exists.
  if (overlay_) {
    FlutterWebRTCPluginSetOverlayRegistrar(nullptr);
    overlay_ = nullptr;
  }

  auto overlay = std::make_unique<OverlayWindow>(project_);
  if (!overlay->Create(failure)) return false;
  overlay_ = std::move(overlay);

  // The key Dart asked for before there was a window to ask about.
  //
  // `setChromaKey` arrives before the first `show` -- deliberately, so the
  // window's very first frame is keyed correctly -- but at that point there is
  // no window and the request had nowhere to go. It used to be dropped, so the
  // first overlay of a session was created keying the compiled-in default
  // while Dart painted the palette's colour. On any theme where those differ
  // that is nothing keyed at all: an opaque sheet, on the first call after
  // launch and no other.
  overlay_->SetChromaKey(pending_chroma_key_);

  // Video. The app engine's flutter_webrtc creates the overlay's video
  // textures directly on this engine, so a call's frames go from the decoder
  // to the overlay's raster thread without crossing into Dart.
  FlutterWebRTCPluginSetOverlayRegistrar(overlay_->registrar());

  to_overlay_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      overlay_->messenger(), kOverlayChannel,
      &flutter::StandardMethodCodec::GetInstance());

  // The overlay talks back on the same channel: drag results out of edit mode,
  // and anything clicked on the HUD. Forwarded verbatim, because the two halves
  // of that conversation are both Dart and the shape of it is none of this
  // file's business.
  to_overlay_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "event" && call.arguments() &&
            std::holds_alternative<std::string>(*call.arguments())) {
          Emit("overlayEvent", *call.arguments());
        }
        result->Success();
      });

  return true;
}

void OverlayBridge::PushState(const std::string& payload) {
  if (!to_overlay_) return;
  to_overlay_->InvokeMethod("state",
                            std::make_unique<EncodableValue>(payload));
}

void OverlayBridge::Emit(const std::string& method,
                         EncodableValue arguments) {
  if (!events_) return;
  events_->InvokeMethod(method,
                        std::make_unique<EncodableValue>(std::move(arguments)));
}

void OverlayBridge::HandleCall(const MethodCall& call,
                               std::unique_ptr<MethodResult> result) {
  const std::string& method = call.method_name();
  const EncodableMap* args = AsMap(call.arguments());
  const EncodableMap empty;
  const EncodableMap& map = args ? *args : empty;

  if (method == "isSupported") {
    result->Success(EncodableValue(true));
    return;
  }

  if (method == "listMonitors") {
    EncodableList monitors;
    for (const OverlayWindow::Monitor& monitor :
         OverlayWindow::EnumerateMonitors()) {
      monitors.push_back(EncodableValue(EncodableMap{
          {EncodableValue("id"), EncodableValue(monitor.id)},
          {EncodableValue("label"), EncodableValue(monitor.label)},
          {EncodableValue("primary"), EncodableValue(monitor.primary)},
          {EncodableValue("width"),
           EncodableValue(static_cast<int32_t>(monitor.bounds.right -
                                               monitor.bounds.left))},
          {EncodableValue("height"),
           EncodableValue(static_cast<int32_t>(monitor.bounds.bottom -
                                               monitor.bounds.top))},
      }));
    }
    result->Success(EncodableValue(monitors));
    return;
  }

  if (method == "show") {
    std::string failure;
    if (!EnsureOverlay(&failure)) {
      result->Error("overlay_unavailable", failure);
      return;
    }
    // Unconditionally, the empty id included. Empty means "the primary
    // monitor", and skipping the call for it left an overlay that had been
    // moved to a second monitor sitting there after the setting was changed
    // back while it was hidden. `SetMonitor` resolves an id it cannot find to
    // the primary one, which is the same answer.
    overlay_->SetMonitor(StringArg(map, "monitor"));
    overlay_->SetExcludedFromCapture(BoolArg(map, "excludeFromCapture", true));
    overlay_->SetClickThrough(BoolArg(map, "clickThrough", true));
    // Before the window is visible, so there is no frame at the old value.
    // The app passes zero and raises it once the overlay engine confirms it
    // has drawn the state sent below; what the window holds until then is
    // either nothing or the last frame of the previous call.
    overlay_->SetOpacity(IntArg(map, "opacity", 255));
    overlay_->Show();
    // Whatever the app knew before the window existed never reached it.
    PushState(StringArg(map, "state"));
    result->Success();
    return;
  }

  if (method == "hide") {
    if (overlay_) overlay_->Hide();
    result->Success();
    return;
  }

  if (method == "setClickThrough") {
    if (overlay_) overlay_->SetClickThrough(BoolArg(map, "value", true));
    result->Success();
    return;
  }

  if (method == "setChromaKey") {
    // ARGB from Dart; the alpha is ignored and COLORREF is 0x00BBGGRR.
    const int argb = IntArg(map, "value", 0);
    // Remembered whether or not there is a window yet. `EnsureOverlay` applies
    // it on creation, which is the only way the first frame of the first
    // overlay of a session can be keyed on the right colour.
    pending_chroma_key_ =
        RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
    if (overlay_) overlay_->SetChromaKey(pending_chroma_key_);
    result->Success();
    return;
  }

  if (method == "setOpacity") {
    if (overlay_) overlay_->SetOpacity(IntArg(map, "value", 255));
    result->Success();
    return;
  }

  if (method == "setMonitor") {
    if (overlay_) overlay_->SetMonitor(StringArg(map, "id"));
    result->Success();
    return;
  }

  if (method == "setCaptureExclusion") {
    if (overlay_) overlay_->SetExcludedFromCapture(BoolArg(map, "value", true));
    result->Success();
    return;
  }

  if (method == "pushState") {
    PushState(StringArg(map, "state"));
    result->Success();
    return;
  }

  if (method == "registerHotkey") {
    if (!message_window_) {
      result->Error("no_message_window", "The hotkey sink does not exist.");
      return;
    }
    const int id = IntArg(map, "id", 0);
    // Re-registering the same id is how a rebind works, and Windows refuses a
    // duplicate rather than replacing it.
    ::UnregisterHotKey(message_window_, id);
    const int mods = IntArg(map, "modifiers", 0);
    const int key = IntArg(map, "key", 0);
    if (key == 0) {
      result->Success(EncodableValue(false));
      return;
    }
    // MOD_NOREPEAT: a held-down chord must fire once, not sixty times a second.
    const BOOL ok = ::RegisterHotKey(
        message_window_, id, static_cast<UINT>(mods) | MOD_NOREPEAT,
        static_cast<UINT>(key));
    result->Success(EncodableValue(ok != FALSE));
    return;
  }

  if (method == "unregisterHotkey") {
    if (message_window_) ::UnregisterHotKey(message_window_, IntArg(map, "id", 0));
    result->Success();
    return;
  }

  if (method == "watchMouseButtons") {
    std::set<int> buttons;
    const EncodableValue* value = Lookup(map, "buttons");
    if (value && std::holds_alternative<EncodableList>(*value)) {
      for (const EncodableValue& entry : std::get<EncodableList>(*value)) {
        if (!std::holds_alternative<int32_t>(entry)) continue;
        const int button = std::get<int32_t>(entry);
        if (IsMouseKey(button)) buttons.insert(button);
      }
    }
    result->Success(EncodableValue(WatchMouseButtons(std::move(buttons))));
    return;
  }

  if (method == "setPushToTalkKey") {
    result->Success(EncodableValue(SetPushToTalkKey(IntArg(map, "key", 0))));
    return;
  }

  if (method == "foregroundApp") {
    HWND foreground = ::GetForegroundWindow();
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("executable"), EncodableValue(ExecutableOf(foreground))},
        {EncodableValue("title"), EncodableValue(TitleOf(foreground))},
    }));
    return;
  }

  result->NotImplemented();
}

void OverlayBridge::ReportForeground(HWND foreground) {
  const std::string executable = ExecutableOf(foreground);
  if (executable.empty()) return;

  // Alt-tabbing between two windows of the same application is not a change of
  // layout, and re-pushing one would restart every fade on the HUD.
  if (executable == last_executable_) return;
  last_executable_ = executable;

  Emit("foregroundApp", EncodableValue(EncodableMap{
                            {EncodableValue("executable"),
                             EncodableValue(executable)},
                            {EncodableValue("title"),
                             EncodableValue(TitleOf(foreground))},
                        }));
}

bool OverlayBridge::SetPushToTalkKey(int key) {
  if (key < 0 || key > 0xFF) key = 0;
  if (key != 0 && !message_window_) return false;

  // A different key, or none: whatever was held no longer is.
  if (push_to_talk_held_) SetPushToTalkHeld(false);

  // Only the device class the key belongs to. A mouse registered for raw
  // input reports every movement, a thousand times a second on a gaming
  // mouse, and none of that is wanted for a key on the keyboard.
  const bool want_keyboard = key != 0 && !IsMouseKey(key);

  push_to_talk_key_ = key;
  bool ok = UpdateRawMouse();
  if (want_keyboard != raw_keyboard_) {
    if (RegisterRawDevice(kUsageKeyboard, message_window_, want_keyboard)) {
      raw_keyboard_ = want_keyboard;
    } else {
      ok = ok && !want_keyboard;
    }
  }

  if (!ok) push_to_talk_key_ = 0;
  return ok;
}

bool OverlayBridge::WatchMouseButtons(std::set<int> buttons) {
  if (!buttons.empty() && !message_window_) return false;
  watched_buttons_ = std::move(buttons);
  const bool ok = UpdateRawMouse();
  if (!ok) watched_buttons_.clear();
  return ok;
}

bool OverlayBridge::UpdateRawMouse() {
  const bool want = IsMouseKey(push_to_talk_key_) || !watched_buttons_.empty();
  if (want == raw_mouse_) return true;
  if (!RegisterRawDevice(kUsageMouse, message_window_, want)) return !want;
  raw_mouse_ = want;
  return true;
}

void OverlayBridge::OnRawInput(HRAWINPUT handle) {
  if (push_to_talk_key_ == 0 && watched_buttons_.empty()) return;

  // Keyboard and mouse reports both fit in a RAWINPUT; nothing else is
  // registered. Anything larger fails the call and is ignored.
  RAWINPUT input = {};
  UINT size = sizeof(input);
  if (::GetRawInputData(handle, RID_INPUT, &input, &size,
                        sizeof(RAWINPUTHEADER)) == static_cast<UINT>(-1)) {
    return;
  }

  // Every key on the keyboard arrives here while push to talk is armed. All
  // but the one chosen are dropped on the spot: nothing about them is kept,
  // and nothing about them crosses to Dart.
  if (input.header.dwType == RIM_TYPEKEYBOARD) {
    const RAWKEYBOARD& keyboard = input.data.keyboard;
    // 0xFF is a fake key, part of an escape sequence.
    if (keyboard.VKey == 0xFF) return;
    // Windows injects a fake Shift with E0 around some navigation keys while
    // Num Lock is on. It is not somebody pressing Shift.
    if (keyboard.VKey == VK_SHIFT && (keyboard.Flags & RI_KEY_E0) != 0) return;
    if (SidedVirtualKey(keyboard) != push_to_talk_key_) return;
    SetPushToTalkHeld((keyboard.Flags & RI_KEY_BREAK) == 0);
    return;
  }

  if (input.header.dwType == RIM_TYPEMOUSE) {
    const USHORT flags = input.data.mouse.usButtonFlags;
    // Nearly every report is a movement, and none of those are of interest.
    if (flags == 0) return;
    for (const int button : ButtonsPressed(flags)) {
      if (watched_buttons_.count(button) == 0) continue;
      Emit("mouseButton",
           EncodableValue(EncodableMap{
               {EncodableValue("key"), EncodableValue(button)},
               {EncodableValue("modifiers"), EncodableValue(HeldModifiers())},
           }));
    }
    USHORT down = 0;
    USHORT up = 0;
    switch (push_to_talk_key_) {
      case VK_MBUTTON:
        down = RI_MOUSE_MIDDLE_BUTTON_DOWN;
        up = RI_MOUSE_MIDDLE_BUTTON_UP;
        break;
      case VK_XBUTTON1:
        down = RI_MOUSE_BUTTON_4_DOWN;
        up = RI_MOUSE_BUTTON_4_UP;
        break;
      case VK_XBUTTON2:
        down = RI_MOUSE_BUTTON_5_DOWN;
        up = RI_MOUSE_BUTTON_5_UP;
        break;
      default:
        return;
    }
    if (flags & down) SetPushToTalkHeld(true);
    if (flags & up) SetPushToTalkHeld(false);
  }
}

void OverlayBridge::SetPushToTalkHeld(bool held) {
  // Key repeat sends the press again and again; only changes are news.
  if (held == push_to_talk_held_) return;
  push_to_talk_held_ = held;
  if (message_window_) {
    if (held) {
      ::SetTimer(message_window_, kPushToTalkCheckTimer, kPushToTalkCheckMs,
                 nullptr);
    } else {
      ::KillTimer(message_window_, kPushToTalkCheckTimer);
    }
  }
  Emit("pushToTalk", EncodableValue(held));
}

// The release can be missed: the key let go on the secure desktop (Ctrl+Alt+
// Del, a UAC prompt), or while an elevated window was in front, whose input
// Windows does not show a normal process. Missing it would leave somebody's
// microphone open with nobody knowing, so while the key is held Windows is
// asked a few times a second whether it still is -- and a "no" counts as the
// release that never came.
void OverlayBridge::CheckPushToTalkStillHeld() {
  if (!push_to_talk_held_ || push_to_talk_key_ == 0) return;
  if ((::GetAsyncKeyState(push_to_talk_key_) & 0x8000) == 0) {
    SetPushToTalkHeld(false);
  }
}

void CALLBACK OverlayBridge::ForegroundHook(HWINEVENTHOOK, DWORD event,
                                            HWND window, LONG object_id, LONG,
                                            DWORD, DWORD) {
  // OBJID_WINDOW only: the same event fires for controls inside a window, and
  // those are not applications changing.
  if (!g_bridge || event != EVENT_SYSTEM_FOREGROUND ||
      object_id != OBJID_WINDOW || !window) {
    return;
  }
  g_bridge->ReportForeground(window);
}

LRESULT CALLBACK OverlayBridge::MessageWindowProc(HWND window, UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam) noexcept {
  if (message == WM_HOTKEY && g_bridge) {
    g_bridge->Emit("hotkey",
                   EncodableValue(static_cast<int32_t>(wparam)));
    return 0;
  }
  if (message == WM_INPUT && g_bridge) {
    g_bridge->OnRawInput(reinterpret_cast<HRAWINPUT>(lparam));
    // Not returned early: DefWindowProc is what frees the input's buffer.
    return ::DefWindowProc(window, message, wparam, lparam);
  }
  if (message == WM_TIMER && wparam == kPushToTalkCheckTimer && g_bridge) {
    g_bridge->CheckPushToTalkStillHeld();
    return 0;
  }
  return ::DefWindowProc(window, message, wparam, lparam);
}
