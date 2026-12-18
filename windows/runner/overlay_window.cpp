// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "overlay_window.h"

#include <dwmapi.h>

namespace {

constexpr wchar_t kOverlayWindowClass[] = L"HARDLINE_OVERLAY_WINDOW";

// How often HWND_TOPMOST is re-asserted, in milliseconds.
//
// Slow enough to be free, fast enough that a window which has jumped over the
// overlay is back underneath before anybody reaches for the mouse.
constexpr UINT kTopmostInterval = 2000;

// Windows 10 2004 and later. Declared here because the SDK this builds against
// may predate it, and the call is made through GetProcAddress anyway.
#ifndef WDA_EXCLUDEFROMCAPTURE
constexpr DWORD WDA_EXCLUDEFROMCAPTURE = 0x00000011;
#endif

// ---------------------------------------------------------------------------
// kDefaultChromaKey lives in the header, because the member that defaults to
// it does.

using SetWindowDisplayAffinityFn = BOOL(WINAPI*)(HWND, DWORD);

SetWindowDisplayAffinityFn ResolveDisplayAffinity() {
  static SetWindowDisplayAffinityFn resolved = [] {
    HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
    if (!user32) return static_cast<SetWindowDisplayAffinityFn>(nullptr);
    return reinterpret_cast<SetWindowDisplayAffinityFn>(
        ::GetProcAddress(user32, "SetWindowDisplayAffinity"));
  }();
  return resolved;
}

std::string Narrow(const wchar_t* wide) {
  if (!wide || !*wide) return std::string();
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr,
                                   nullptr);
  if (size <= 1) return std::string();
  std::string out(static_cast<size_t>(size - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), size, nullptr,
                        nullptr);
  return out;
}

BOOL CALLBACK CollectMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM param) {
  auto* out = reinterpret_cast<std::vector<OverlayWindow::Monitor>*>(param);

  MONITORINFOEXW info = {};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(monitor, &info)) return TRUE;

  const bool primary = (info.dwFlags & MONITORINFOF_PRIMARY) != 0;
  const LONG width = info.rcMonitor.right - info.rcMonitor.left;
  const LONG height = info.rcMonitor.bottom - info.rcMonitor.top;

  std::string label = std::to_string(width) + "x" + std::to_string(height);
  if (primary) label += " (primary)";

  out->push_back({Narrow(info.szDevice), label, info.rcMonitor, primary});
  return TRUE;
}

}  // namespace

OverlayWindow::OverlayWindow(const flutter::DartProject& project)
    : project_(project) {
  // The engine looks the entry point up by name in the library that holds
  // `main`, so `overlayMain` lives in lib/main.dart and carries
  // `@pragma('vm:entry-point')` -- without it AOT drops the function as
  // unreachable and the overlay engine starts into nothing.
  project_.set_dart_entrypoint("overlayMain");
}

OverlayWindow::~OverlayWindow() {
  if (topmost_timer_ != 0 && window_) {
    ::KillTimer(window_, topmost_timer_);
  }
  controller_ = nullptr;
  if (window_) {
    ::DestroyWindow(window_);
    window_ = nullptr;
  }
}

bool OverlayWindow::Create(std::string* failure) {
  // Every way out of here says which step it was. "The overlay could not be
  // created" sent somebody through four wrong guesses about a bug that was
  // somewhere else entirely; the least this can do is rule itself out by name.
  auto fail = [failure](const char* step) {
    if (failure) {
      *failure = std::string(step) + " (GetLastError " +
                 std::to_string(::GetLastError()) + ")";
    }
    return false;
  };

  static bool registered = false;
  if (!registered) {
    WNDCLASSW window_class = {};
    window_class.lpszClassName = kOverlayWindowClass;
    window_class.lpfnWndProc = OverlayWindow::WndProc;
    window_class.hInstance = ::GetModuleHandle(nullptr);
    window_class.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
    // No background brush, so nothing paints over the transparency before
    // Flutter's first frame arrives.
    window_class.hbrBackground = nullptr;
    if (!::RegisterClassW(&window_class)) {
      return fail("The overlay window class could not be registered.");
    }
    registered = true;
  }

  const std::vector<Monitor> monitors = EnumerateMonitors();
  RECT bounds = {0, 0, 1280, 720};
  for (const Monitor& monitor : monitors) {
    if (monitor.primary) {
      bounds = monitor.bounds;
      monitor_id_ = monitor.id;
      break;
    }
  }

  // WS_POPUP: no frame, no caption, no system menu -- the overlay is a sheet of
  // glass, not a window anybody manages.
  //
  // WS_EX_TOOLWINDOW keeps it out of the taskbar and out of alt-tab, which
  // matters more than it sounds: an overlay that can be tabbed to is an overlay
  // that can steal focus from the game by accident.
  window_ = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE |
          WS_EX_TRANSPARENT,
      kOverlayWindowClass, L"Hardline Overlay", WS_POPUP, bounds.left,
      bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
      nullptr, nullptr, ::GetModuleHandle(nullptr), this);
  if (!window_) return fail("The overlay window could not be created.");

  ApplyTransparency();
  SetExcludedFromCapture(excluded_from_capture_);

  RECT client = {};
  ::GetClientRect(window_, &client);
  controller_ = std::make_unique<flutter::FlutterViewController>(
      client.right - client.left, client.bottom - client.top, project_);
  if (!controller_->engine() || !controller_->view()) {
    controller_ = nullptr;
    ::DestroyWindow(window_);
    window_ = nullptr;
    return fail("The overlay's Flutter engine or view could not be created.");
  }

  // That check passes for an engine that will never run a line of Dart. If
  // `overlayMain` cannot be found -- AOT dropped it, or the program was built
  // from a file that does not declare it -- the engine object and its view
  // exist, the isolate does not, and nothing here can tell. What is on screen
  // is then this window with nothing ever painted into it, which is an opaque
  // black sheet over the whole monitor.
  //
  // So the window is never trusted to be worth looking at on the strength of
  // having been created. The app shows it at zero opacity and raises it only
  // when the overlay's own Dart reports a frame drawn -- see `OverlayDrawn` in
  // overlay_wire.dart.

  // Deliberately no RegisterPlugins here -- see the header for why registering
  // flutter_webrtc a second time would break the app's own calls.

  // Parented and sized the way `Win32Window::SetChildContent` does it, with
  // one deliberate omission: no `SetFocus`. Taking the keyboard here would pull
  // the foreground away from whatever is running the moment the overlay
  // appears, which on a fullscreen game means minimising it.
  HWND content = controller_->view()->GetNativeWindow();
  ::SetParent(content, window_);
  ::MoveWindow(content, 0, 0, client.right - client.left,
               client.bottom - client.top, true);

  topmost_timer_ = ::SetTimer(window_, 1, kTopmostInterval, nullptr);
  return true;
}

flutter::BinaryMessenger* OverlayWindow::messenger() const {
  return controller_ ? controller_->engine()->messenger() : nullptr;
}

FlutterDesktopPluginRegistrarRef OverlayWindow::registrar() const {
  return controller_
             ? controller_->engine()->GetRegistrarForPlugin("HardlineOverlayVideo")
             : nullptr;
}

void OverlayWindow::Show() {
  if (!window_ || visible_) return;
  visible_ = true;
  // SW_SHOWNOACTIVATE, always: showing the overlay must never pull the
  // foreground away from the game, which on a fullscreen one would minimise it.
  ::ShowWindow(window_, SW_SHOWNOACTIVATE);
  ReassertTopmost();
}

void OverlayWindow::Hide() {
  if (!window_ || !visible_) return;
  visible_ = false;
  ::ShowWindow(window_, SW_HIDE);
}

void OverlayWindow::SetClickThrough(bool click_through) {
  if (!window_) return;
  click_through_ = click_through;

  LONG_PTR ex_style = ::GetWindowLongPtr(window_, GWL_EXSTYLE);
  if (click_through) {
    ex_style |= WS_EX_TRANSPARENT | WS_EX_NOACTIVATE;
  } else {
    // Both bits have to go. WS_EX_TRANSPARENT alone would keep the mouse out;
    // WS_EX_NOACTIVATE alone would let the mouse in but never give the window
    // the keyboard, so an editor could be clicked but not typed into.
    ex_style &= ~(WS_EX_TRANSPARENT | WS_EX_NOACTIVATE);
  }
  ::SetWindowLongPtr(window_, GWL_EXSTYLE, ex_style);

  // Rewriting GWL_EXSTYLE can drop the accent policy, and the window is
  // WS_EX_LAYERED either way -- so re-establish the alpha rather than leave
  // edit mode looking different from watch mode.
  ApplyTransparency();

  if (!click_through && visible_) {
    // Taking the foreground costs the game its fullscreen exclusivity. That is
    // the right trade while somebody is dragging avatars around, and it is why
    // this is a mode rather than the default.
    ::SetForegroundWindow(window_);
  }
  ReassertTopmost();
}

void OverlayWindow::SetMonitor(const std::string& monitor_id) {
  if (!window_) return;

  const std::vector<Monitor> monitors = EnumerateMonitors();
  if (monitors.empty()) return;

  const Monitor* chosen = nullptr;
  for (const Monitor& monitor : monitors) {
    if (monitor.id == monitor_id) {
      chosen = &monitor;
      break;
    }
  }
  // A monitor named in a saved layout may have been unplugged since. Falling
  // back to the primary one is better than leaving the overlay somewhere the
  // user cannot see, wondering why it stopped working.
  if (!chosen) {
    for (const Monitor& monitor : monitors) {
      if (monitor.primary) chosen = &monitor;
    }
  }
  if (!chosen) chosen = &monitors.front();

  monitor_id_ = chosen->id;
  const RECT& bounds = chosen->bounds;
  ::SetWindowPos(window_, HWND_TOPMOST, bounds.left, bounds.top,
                 bounds.right - bounds.left, bounds.bottom - bounds.top,
                 SWP_NOACTIVATE);

  // Monitors can differ in what the compositor will do for a layered window,
  // and this is cheap.
  ApplyTransparency();
}

void OverlayWindow::SetExcludedFromCapture(bool excluded) {
  excluded_from_capture_ = excluded;
  if (!window_) return;

  auto set_affinity = ResolveDisplayAffinity();
  if (!set_affinity) return;
  set_affinity(window_, excluded ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
}

std::vector<OverlayWindow::Monitor> OverlayWindow::EnumerateMonitors() {
  std::vector<Monitor> monitors;
  ::EnumDisplayMonitors(nullptr, nullptr, CollectMonitor,
                        reinterpret_cast<LPARAM>(&monitors));
  return monitors;
}

void OverlayWindow::SetChromaKey(COLORREF key) {
  chroma_key_ = key;
  ApplyTransparency();
}

void OverlayWindow::SetOpacity(int alpha) {
  opacity_ = alpha < 0 ? 0 : (alpha > 255 ? 255 : alpha);
  ApplyTransparency();
}

void OverlayWindow::ApplyTransparency() {
  if (!window_) return;

  // Colour-key transparency, and deliberately nothing cleverer.
  //
  // The two previous attempts here both worked on the *window*:
  // SetWindowCompositionAttribute with ACCENT_ENABLE_TRANSPARENTGRADIENT, and
  // DwmEnableBlurBehindWindow over an empty region. Neither could ever have
  // worked, and the reason is not that the accent policy is undocumented:
  //
  //   The Flutter view is a **child HWND**, parented into this window in
  //   Create(). The engine renders it opaque -- flutter_windows.h exposes no
  //   clear colour, no background colour, and no alpha mode; the only handle
  //   it gives out is FlutterDesktopViewGetHWND. So whatever this window is
  //   told about its own composition, the child paints over the whole of it
  //   with solid pixels, and those are what reach the screen. The reported
  //   symptom was the monitor filled with the engine's default clear colour.
  //
  // LWA_COLORKEY works at the other end: the compositor takes the finished
  // surface -- child windows included -- and drops every pixel that exactly
  // matches the key. So the overlay engine paints kChromaKey everywhere it
  // wants the game to show through (see overlay_app.dart) and anything else
  // it paints stays.
  //
  // The cost, and it is a real one: this is a hard 1-bit cut, not alpha. An
  // antialiased edge drawn straight onto the key fringes towards it. The HUD
  // avoids that by drawing its content on an opaque plate, so only the plate's
  // own rounded corners meet the key.
  // LWA_ALPHA alongside the key is what gives the HUD its fade back.
  //
  // Colour keying alone is 1-bit — a pixel is the key or it is not — so the
  // per-person `AnimatedOpacity` the HUD was built on cannot survive it: a
  // half-transparent avatar blends towards magenta rather than towards the
  // game. A window-wide alpha is the one kind of partial transparency a
  // layered window will do without per-pixel alpha, so the fade moves from the
  // person to the window: everybody is drawn solid, and the whole HUD dims
  // together once nobody has spoken for a while.
  ::SetLayeredWindowAttributes(
      window_, chroma_key_, static_cast<BYTE>(opacity_),
      LWA_COLORKEY | LWA_ALPHA);
}

void OverlayWindow::ReassertTopmost() {
  if (!window_ || !visible_) return;
  ::SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

LRESULT CALLBACK OverlayWindow::WndProc(HWND window, UINT message,
                                        WPARAM wparam,
                                        LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    ::SetWindowLongPtr(window, GWLP_USERDATA,
                       reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }

  auto* self = reinterpret_cast<OverlayWindow*>(
      ::GetWindowLongPtr(window, GWLP_USERDATA));
  if (self) return self->MessageHandler(window, message, wparam, lparam);

  return ::DefWindowProc(window, message, wparam, lparam);
}

LRESULT OverlayWindow::MessageHandler(HWND window, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  if (controller_) {
    std::optional<LRESULT> result =
        controller_->HandleTopLevelWindowProc(window, message, wparam, lparam);
    if (result) return *result;
  }

  switch (message) {
    case WM_TIMER:
      ReassertTopmost();
      return 0;

    case WM_SIZE: {
      if (controller_) {
        RECT client = {};
        ::GetClientRect(window, &client);
        ::MoveWindow(controller_->view()->GetNativeWindow(), 0, 0,
                     client.right - client.left, client.bottom - client.top,
                     true);
      }
      return 0;
    }

    // The overlay is never closed, only hidden. A stray close would leave the
    // app running with a dead engine and no way to get the HUD back.
    case WM_CLOSE:
      Hide();
      return 0;

    // DWM restarting, or composition being switched, resets everything
    // established about this window's transparency. Without this the overlay
    // survives the restart as an opaque rectangle over the game.
    case WM_DWMCOMPOSITIONCHANGED:
      ApplyTransparency();
      return 0;

    // Nothing here should ever take the foreground away from the game.
    case WM_MOUSEACTIVATE:
      return click_through_ ? MA_NOACTIVATE : MA_ACTIVATE;
  }

  return ::DefWindowProc(window, message, wparam, lparam);
}
