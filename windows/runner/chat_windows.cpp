// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "chat_windows.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <utility>
#include <variant>

#include "utils.h"

// Two calls the Windows embedder exports from flutter_windows.dll but declares
// only in an internal header that the build does not ship
// (engine/src/flutter/shell/platform/windows/flutter_windows_internal.h). They
// are what Flutter's own windowing API is built on, and stable since 3.22.
// The struct must stay exactly as it is there.
extern "C" {
typedef struct {
  int width;
  int height;
} FlutterDesktopViewControllerProperties;

// A further view of a running engine. Unlike FlutterDesktopViewControllerCreate
// it does not take the engine over: destroying the controller only removes the
// view.
FLUTTER_EXPORT FlutterDesktopViewControllerRef
FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef engine,
    const FlutterDesktopViewControllerProperties* properties);

// The engine behind Dart's `PlatformDispatcher.instance.engineId`.
FLUTTER_EXPORT FlutterDesktopEngineRef
FlutterDesktopEngineForId(int64_t engine_id);
}

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

// Where a new window opens, measured from the main window's corner, so it
// does not land exactly on top of it.
constexpr int kCascadeOffset = 48;

const EncodableValue* Lookup(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(std::string(key)));
  return it == map.end() ? nullptr : &it->second;
}

// An int from Dart, which arrives as 32 or 64 bits depending on its size.
std::optional<int64_t> IntFrom(const EncodableValue* value) {
  if (value == nullptr) return std::nullopt;
  if (const auto* v = std::get_if<int32_t>(value)) return *v;
  if (const auto* v = std::get_if<int64_t>(value)) return *v;
  return std::nullopt;
}

// A frame from Dart: {x, y, width, height}.
std::optional<RECT> RectFrom(const EncodableValue* value) {
  const auto* map = value ? std::get_if<EncodableMap>(value) : nullptr;
  if (map == nullptr) return std::nullopt;
  const auto x = IntFrom(Lookup(*map, "x"));
  const auto y = IntFrom(Lookup(*map, "y"));
  const auto width = IntFrom(Lookup(*map, "width"));
  const auto height = IntFrom(Lookup(*map, "height"));
  if (!x || !y || !width || !height || *width <= 0 || *height <= 0) {
    return std::nullopt;
  }
  return RECT{static_cast<LONG>(*x), static_cast<LONG>(*y),
              static_cast<LONG>(*x + *width), static_cast<LONG>(*y + *height)};
}

// GetWindowPlacement's workspace coordinates are screen coordinates moved by
// where the primary monitor's work area starts (a taskbar at the top or left).
POINT WorkspaceOrigin() {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  HMONITOR primary = ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  if (!::GetMonitorInfo(primary, &info)) return POINT{0, 0};
  return POINT{info.rcWork.left - info.rcMonitor.left,
               info.rcWork.top - info.rcMonitor.top};
}

// |frame| (workspace coordinates) moved, and shrunk where it has to be, onto
// the work area of the monitor it is most on: a window taller than a laptop
// screen would hide its composer below the edge, and one saved on a monitor
// since unplugged would be nowhere.
RECT FitToWorkArea(const RECT& frame) {
  const POINT origin = WorkspaceOrigin();
  RECT screen{frame.left + origin.x, frame.top + origin.y,
              frame.right + origin.x, frame.bottom + origin.y};
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfo(::MonitorFromRect(&screen, MONITOR_DEFAULTTONEAREST),
                        &info)) {
    return frame;
  }
  const RECT& work = info.rcWork;
  const LONG width =
      std::min(screen.right - screen.left, work.right - work.left);
  const LONG height =
      std::min(screen.bottom - screen.top, work.bottom - work.top);
  const LONG left = std::clamp(screen.left, work.left, work.right - width);
  const LONG top = std::clamp(screen.top, work.top, work.bottom - height);
  return RECT{left - origin.x, top - origin.y, left - origin.x + width,
              top - origin.y + height};
}

std::string StringFrom(const EncodableValue* value) {
  if (value == nullptr) return {};
  if (const auto* v = std::get_if<std::string>(value)) return *v;
  return {};
}

}  // namespace

ChatWindow::ChatWindow(
    FlutterDesktopEngineRef engine,
    std::function<void(int64_t)> on_close_requested,
    std::function<void(int64_t, bool, bool)> on_state_changed)
    : engine_(engine),
      on_close_requested_(std::move(on_close_requested)),
      on_state_changed_(std::move(on_state_changed)) {}

void ChatWindow::ReportState(bool active) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || !on_state_changed_ || view_id_ < 0) return;
  const bool visible =
      ::IsWindowVisible(hwnd) != FALSE && ::IsIconic(hwnd) == FALSE;
  if (active == active_ && visible == visible_) return;
  active_ = active;
  visible_ = visible;
  on_state_changed_(view_id_, active, visible);
}

ChatWindow::~ChatWindow() {
  // Here rather than only in the base class: by the time ~Win32Window runs,
  // OnDestroy is no longer this class's, and the view would outlive its
  // window.
  Destroy();
}

void ChatWindow::SetAlwaysOnTop(bool on_top) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  ::SetWindowPos(hwnd, on_top ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

LONG ChatWindow::ExtraWidth() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || extra_width_ == 0) return 0;
  return static_cast<LONG>(
      std::lround(extra_width_ * FlutterDesktopGetDpiForHWND(hwnd) / 96.0));
}

void ChatWindow::Widen(int by) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  by = std::max(by, -extra_width_);
  if (by == 0) return;
  const LONG delta = static_cast<LONG>(
      std::lround(by * FlutterDesktopGetDpiForHWND(hwnd) / 96.0));
  if (::IsZoomed(hwnd) || ::IsIconic(hwnd)) {
    // The card takes its room from the chat for now; the window is that
    // much wider once restored, so that it and the card still agree.
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    if (!::GetWindowPlacement(hwnd, &placement)) return;
    placement.rcNormalPosition.right += delta;
    placement.showCmd =
        ::IsZoomed(hwnd) ? SW_SHOWMAXIMIZED : SW_SHOWMINNOACTIVE;
    if (!::SetWindowPlacement(hwnd, &placement)) return;
    extra_width_ += by;
    return;
  }
  RECT rect;
  if (!::GetWindowRect(hwnd, &rect)) return;
  const LONG width = rect.right - rect.left + delta;
  LONG left = rect.left;
  // Wider to the right, unless that would run off the screen.
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (by > 0 &&
      ::GetMonitorInfo(::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                       &info) &&
      left + width > info.rcWork.right) {
    left = std::max(info.rcWork.left, info.rcWork.right - width);
  }
  ::SetWindowPos(hwnd, nullptr, left, rect.top, width, rect.bottom - rect.top,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  extra_width_ += by;
}

void ChatWindow::Activate() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else if (!::IsWindowVisible(hwnd)) {
    Show();
  }
  ::SetForegroundWindow(hwnd);
  // How it stands now, also when Windows refused to bring it to the front
  // and so sent no WM_ACTIVATE: what was reported while it was still hidden
  // never reached Dart, which starts out with it on screen.
  ReportState(::GetActiveWindow() == hwnd);
}

bool ChatWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;

  const RECT frame = GetClientArea();
  FlutterDesktopViewControllerProperties properties{};
  properties.width = frame.right - frame.left;
  properties.height = frame.bottom - frame.top;
  controller_ = FlutterDesktopEngineCreateViewController(engine_, &properties);
  if (controller_ == nullptr) return false;

  view_id_ = FlutterDesktopViewControllerGetViewId(controller_);
  // Not focused yet: that would activate this window while it is still
  // hidden, and take the keyboard from the main window. Activate does it.
  SetChildContent(
      FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller_)),
      /*focus=*/false);
  return true;
}

void ChatWindow::OnDestroy() {
  // The engine counts the top-level windows on screen for the app's
  // lifecycle, and hears of this one only through the controller: told it is
  // hidden while the controller still forwards, or a closed chat window would
  // keep the app "inactive" rather than "hidden" once the main window is
  // minimised.
  if (controller_ != nullptr) {
    if (HWND hwnd = GetHandle()) {
      LRESULT result;
      FlutterDesktopViewControllerHandleTopLevelWindowProc(
          controller_, hwnd, WM_SHOWWINDOW, FALSE, 0, &result);
    }
  }
  // Forget the controller and the view id before anything else: taking the
  // view down sends this window focus and activation messages, and those
  // must not reach a controller that is halfway destroyed.
  FlutterDesktopViewControllerRef controller = controller_;
  controller_ = nullptr;
  view_id_ = -1;
  if (controller != nullptr) {
    // As Flutter's own windowing does: the view out of this window, so that
    // nothing destroys the view's window before the engine has stopped
    // drawing into it. Before the hide, which moves the focus, so that this
    // window no longer hands it to the view.
    DetachChildContent();
    if (HWND hwnd = GetHandle()) ::ShowWindow(hwnd, SW_HIDE);
    // Removes the view from the engine (the engine itself stays) and
    // destroys the view's window.
    FlutterDesktopViewControllerDestroy(controller);
  }
  Win32Window::OnDestroy();
}

Win32Window::Size ChatWindow::MinimumSize() const {
  // One chat, not the three columns: header, a few messages, the composer.
  return Size(360, 420);
}

const wchar_t* ChatWindow::WindowClassName() const {
  return L"HARDLINE_CHAT_WINDOW";
}

LRESULT ChatWindow::MessageHandler(HWND hwnd, UINT const message,
                                   WPARAM const wparam,
                                   LPARAM const lparam) noexcept {
  // Before the engine sees it: its lifecycle handling takes the close of
  // what it thinks is the last window for the app quitting.
  if (message == WM_CLOSE && on_close_requested_ && view_id_ >= 0) {
    on_close_requested_(view_id_);
    return 0;
  }

  // Plugins that watch top-level windows see this one too, as they do the
  // windows of Flutter's own windowing API.
  if (controller_ != nullptr) {
    LRESULT result;
    if (FlutterDesktopViewControllerHandleTopLevelWindowProc(
            controller_, hwnd, message, wparam, lparam, &result)) {
      return result;
    }
  }

  if (message == WM_ACTIVATE) {
    // Activated while minimised (HIWORD) is not in front.
    ReportState(LOWORD(wparam) != WA_INACTIVE && HIWORD(wparam) == 0);
    // On to Win32Window, which gives the view the keyboard.
  } else if (message == WM_SIZE) {
    // Minimised or restored: visible changes; a minimised window is not in
    // front either.
    const LRESULT result =
        Win32Window::MessageHandler(hwnd, message, wparam, lparam);
    // Not the last WM_ACTIVATE's answer: restoring from the taskbar
    // activates the window while it is still minimised, and no second
    // WM_ACTIVATE follows.
    ReportState(::GetActiveWindow() == hwnd && ::IsIconic(hwnd) == FALSE);
    return result;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

ChatWindowHost::ChatWindowHost(flutter::BinaryMessenger* messenger,
                               HWND main_window)
    : main_window_(main_window) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "hardline/chat_windows",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("bad-args", "Expected a map.");
      return;
    }
    const std::string& method = call.method_name();

    if (method == "open") {
      const auto engine_id = IntFrom(Lookup(*args, "engineId"));
      const auto width = IntFrom(Lookup(*args, "width"));
      const auto height = IntFrom(Lookup(*args, "height"));
      if (!engine_id || !width || !height || *width <= 0 || *height <= 0) {
        result->Error("bad-args", "open needs engineId, width and height.");
        return;
      }
      std::optional<RECT> frame;
      if (const auto* value = Lookup(*args, "frame")) {
        frame = RectFrom(value);
      }
      FlutterDesktopEngineRef engine = FlutterDesktopEngineForId(*engine_id);
      const int64_t view_id =
          engine == nullptr
              ? -1
              : Open(engine, Utf16FromUtf8(StringFrom(Lookup(*args, "title"))),
                     static_cast<int>(*width), static_cast<int>(*height),
                     frame ? &*frame : nullptr);
      result->Success(view_id < 0 ? EncodableValue()
                                  : EncodableValue(view_id));
      return;
    }

    if (method == "showMain") {
      ShowMain();
      result->Success(EncodableValue(true));
      return;
    }
    if (method == "getMainState") {
      // As it is now; from here on, only changes are reported.
      main_visible_ = main_window_ != nullptr &&
                      ::IsWindowVisible(main_window_) &&
                      !::IsIconic(main_window_);
      main_active_ = main_visible_ && ::GetActiveWindow() == main_window_;
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("active"), EncodableValue(main_active_)},
          {EncodableValue("visible"), EncodableValue(main_visible_)},
      }));
      return;
    }

    const auto view_id = IntFrom(Lookup(*args, "viewId"));
    ChatWindow* window = view_id ? Find(*view_id) : nullptr;
    if (window == nullptr) {
      // Already gone: closing twice, or showing a window the person closed
      // in the meantime, is not an error worth reporting.
      result->Success(EncodableValue(false));
      return;
    }
    if (method == "show") {
      window->Activate();
    } else if (method == "setAlwaysOnTop") {
      const auto* on_top = Lookup(*args, "onTop");
      const bool* value = on_top ? std::get_if<bool>(on_top) : nullptr;
      window->SetAlwaysOnTop(value != nullptr && *value);
    } else if (method == "getFrame") {
      RECT normal;
      bool maximized;
      if (!window->GetPlacement(&normal, &maximized)) {
        result->Success();
        return;
      }
      // Without the members card, which opens closed next time.
      normal.right = std::max(normal.left + 1,
                              normal.right - window->ExtraWidth());
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("x"), EncodableValue(static_cast<int>(normal.left))},
          {EncodableValue("y"), EncodableValue(static_cast<int>(normal.top))},
          {EncodableValue("width"),
           EncodableValue(static_cast<int>(normal.right - normal.left))},
          {EncodableValue("height"),
           EncodableValue(static_cast<int>(normal.bottom - normal.top))},
      }));
      return;
    } else if (method == "widen") {
      if (const auto by = IntFrom(Lookup(*args, "by"))) {
        window->Widen(static_cast<int>(*by));
      }
    } else if (method == "setTitle") {
      const std::wstring title =
          Utf16FromUtf8(StringFrom(Lookup(*args, "title")));
      if (!title.empty()) ::SetWindowTextW(window->GetHandle(), title.c_str());
    } else if (method == "close") {
      windows_.erase(*view_id);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success(EncodableValue(true));
  });
}

ChatWindowHost::~ChatWindowHost() {
  alive_.reset();
  // Before the engine goes: each window removes its view from it.
  windows_.clear();
  if (channel_) channel_->SetMethodCallHandler(nullptr);
}

ChatWindow* ChatWindowHost::Find(int64_t view_id) {
  const auto it = windows_.find(view_id);
  return it == windows_.end() ? nullptr : it->second.get();
}

void ChatWindowHost::ReportMainState(bool active, bool visible) {
  if ((active == main_active_ && visible == main_visible_) || !channel_) {
    return;
  }
  main_active_ = active;
  main_visible_ = visible;
  channel_->InvokeMethod(
      "mainStateChanged",
      std::make_unique<EncodableValue>(EncodableMap{
          {EncodableValue("active"), EncodableValue(active)},
          {EncodableValue("visible"), EncodableValue(visible)},
      }));
}

void ChatWindowHost::ShowMain() {
  if (main_window_ == nullptr) return;
  if (::IsIconic(main_window_)) {
    ::ShowWindow(main_window_, SW_RESTORE);
  } else if (!::IsWindowVisible(main_window_)) {
    // In the tray.
    ::ShowWindow(main_window_, SW_SHOW);
  }
  ::SetForegroundWindow(main_window_);
}

void ChatWindowHost::CloseAll(std::function<void()> done) {
  // Whatever Dart answers, the windows go and the main window closes: a
  // close nobody can finish would leave it stuck open. If Dart never
  // answers, the caller ends it with FinishCloseAll.
  close_all_done_ = std::move(done);
  std::weak_ptr<bool> alive = alive_;
  auto finish = [this, alive]() {
    // The host gone means the main window is gone too: nothing to close.
    if (!alive.expired()) FinishCloseAll();
  };
  auto reply = std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
      [finish](const EncodableValue*) { finish(); },
      [finish](const std::string&, const std::string&, const EncodableValue*) {
        finish();
      },
      finish);
  channel_->InvokeMethod("closeAll", nullptr, std::move(reply));
}

void ChatWindowHost::FinishCloseAll() {
  windows_.clear();
  // Once: a late answer from Dart after a timeout finds nothing to do.
  auto done = std::move(close_all_done_);
  close_all_done_ = nullptr;
  if (done) done();
}

int64_t ChatWindowHost::Open(FlutterDesktopEngineRef engine,
                             const std::wstring& title, int width, int height,
                             const RECT* frame) {
  auto window = std::make_unique<ChatWindow>(engine, [this](int64_t view_id) {
    // Dart takes the view out of its tree first, then calls `close`. If
    // nobody on the Dart side answers, the window goes anyway.
    std::weak_ptr<bool> alive = alive_;
    auto close = [this, alive, view_id]() {
      if (!alive.expired()) windows_.erase(view_id);
    };
    auto reply = std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
        nullptr,
        [close](const std::string&, const std::string&,
                const EncodableValue*) { close(); },
        close);
    channel_->InvokeMethod("closeRequested",
                           std::make_unique<EncodableValue>(view_id),
                           std::move(reply));
  }, [this](int64_t view_id, bool active, bool visible) {
    channel_->InvokeMethod(
        "stateChanged",
        std::make_unique<EncodableValue>(EncodableMap{
            {EncodableValue("viewId"), EncodableValue(view_id)},
            {EncodableValue("active"), EncodableValue(active)},
            {EncodableValue("visible"), EncodableValue(visible)},
        }));
  });
  // Hidden until Dart has drawn its first frame into it and calls `show`, so
  // the window never opens empty.
  if (!window->Create(title.empty() ? L"Hardline" : title,
                      Win32Window::Point(10, 10),
                      Win32Window::Size(width, height))) {
    return -1;
  }
  // Then moved where it was last time, or else beside the main window, on
  // its monitor, at that monitor's scale. In physical pixels throughout, and
  // through RestorePlacement, which keeps WM_DPICHANGED from scaling a frame
  // that is already in the target monitor's pixels a second time:
  // Win32Window::Create takes a logical origin, which cannot be left of or
  // above the primary monitor, and finds the monitor to scale for from a
  // point that is not where the window ends up.
  bool placed =
      frame != nullptr && window->RestorePlacement(FitToWorkArea(*frame), false);
  RECT main_frame;
  // Not beside a main window that is minimised or in the tray, whose frame
  // is then nowhere anyone can see.
  if (!placed && main_window_ != nullptr && ::IsWindowVisible(main_window_) &&
      !::IsIconic(main_window_) &&
      ::GetWindowRect(main_window_, &main_frame)) {
    const double scale = FlutterDesktopGetDpiForHWND(main_window_) / 96.0;
    const int offset = static_cast<int>(kCascadeOffset * scale);
    // GetWindowRect is in screen coordinates; placement in workspace ones.
    const POINT origin = WorkspaceOrigin();
    const LONG left = main_frame.left - origin.x + offset;
    const LONG top = main_frame.top - origin.y + offset;
    const RECT beside{left, top, left + static_cast<LONG>(width * scale),
                      top + static_cast<LONG>(height * scale)};
    placed = window->RestorePlacement(FitToWorkArea(beside), false);
  }
  // Where Create put it, but on screen all the same.
  RECT normal;
  bool maximized;
  if (!placed && window->GetPlacement(&normal, &maximized)) {
    window->RestorePlacement(FitToWorkArea(normal), false);
  }
  const int64_t view_id = window->view_id();
  windows_[view_id] = std::move(window);
  return view_id;
}
