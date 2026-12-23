#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {

// What the tray icon sends this window, and the ids in its menu.
constexpr UINT kTrayMessage = WM_APP + 0x51;
constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayMenuOpen = 1;
constexpr UINT kTrayMenuQuit = 2;

// Moving or resizing sends a stream of messages; Dart hears about the frame
// once it has stayed put this long.
constexpr UINT_PTR kGeometryTimerId = 0x4C;
// How long closing waits for Dart to close the chat windows: past it, they
// close without, rather than the app staying open.
constexpr UINT_PTR kCloseChatWindowsTimerId = 0x4D;
constexpr UINT kCloseChatWindowsTimeoutMs = 4000;
constexpr UINT kGeometryReportDelayMs = 500;
// How long closing waits for Dart to hang up and tidy up.
constexpr UINT_PTR kExitRequestTimerId = 0x4E;
constexpr UINT kExitRequestTimeoutMs = 8000;

// An int from Dart, which arrives as 32 or 64 bits depending on its size.
std::optional<int64_t> IntFrom(const flutter::EncodableMap& map,
                               const char* key) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) return std::nullopt;
  if (const auto* value = std::get_if<int32_t>(&it->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&it->second)) return *value;
  return std::nullopt;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

flutter::BinaryMessenger* FlutterWindow::messenger() const {
  return flutter_controller_ ? flutter_controller_->engine()->messenger()
                             : nullptr;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "hardline/tray",
          &flutter::StandardMethodCodec::GetInstance());
  tray_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "setEnabled") {
      const auto* args = call.arguments();
      SetTrayEnabled(args != nullptr && std::holds_alternative<bool>(*args) &&
                     std::get<bool>(*args));
      result->Success();
    } else {
      result->NotImplemented();
    }
  });

  // The window's title, which names the account once there is more than one
  // (lib/features/accounts/account_windows.dart).
  windows_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "hardline/windows",
          &flutter::StandardMethodCodec::GetInstance());
  windows_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = call.arguments();
    if (call.method_name() == "setTitle" && args != nullptr &&
        std::holds_alternative<std::string>(*args)) {
      const std::wstring title = Utf16FromUtf8(std::get<std::string>(*args));
      if (!title.empty()) ::SetWindowTextW(GetHandle(), title.c_str());
      result->Success();
    } else if (call.method_name() == "restoreGeometry" && args != nullptr &&
               std::holds_alternative<flutter::EncodableMap>(*args)) {
      const auto& map = std::get<flutter::EncodableMap>(*args);
      const auto x = IntFrom(map, "x");
      const auto y = IntFrom(map, "y");
      const auto width = IntFrom(map, "width");
      const auto height = IntFrom(map, "height");
      const auto maximized_it =
          map.find(flutter::EncodableValue(std::string("maximized")));
      const bool maximized =
          maximized_it != map.end() &&
          std::holds_alternative<bool>(maximized_it->second) &&
          std::get<bool>(maximized_it->second);
      bool restored = false;
      if (x && y && width && height) {
        RECT normal{static_cast<LONG>(*x), static_cast<LONG>(*y),
                    static_cast<LONG>(*x + *width),
                    static_cast<LONG>(*y + *height)};
        restored = RestorePlacement(normal, maximized);
      }
      result->Success(flutter::EncodableValue(restored));
    } else if (call.method_name() == "getGeometry") {
      result->Success(CurrentGeometry());
    } else {
      result->NotImplemented();
    }
  });
  exit_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "hardline/exit",
          &flutter::StandardMethodCodec::GetInstance());
  chat_windows_ = std::make_unique<ChatWindowHost>(
      flutter_controller_->engine()->messenger(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Moved out first so it runs once, however often Destroy is reached.
  if (auto callback = std::move(before_engine_destroyed_)) {
    before_engine_destroyed_ = nullptr;
    callback();
  }
  if (HWND hwnd = GetHandle()) {
    ::KillTimer(hwnd, kGeometryTimerId);
    ::KillTimer(hwnd, kCloseChatWindowsTimerId);
    ::KillTimer(hwnd, kExitRequestTimerId);
  }
  SetTrayEnabled(false);
  tray_channel_ = nullptr;
  windows_channel_ = nullptr;
  exit_channel_ = nullptr;
  chat_windows_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Dart has finished up, or had its time: the window goes, without asking
  // the engine, which would ask Dart once more and wait for it without limit.
  if (message == WM_CLOSE && exit_answered_) {
    ::DestroyWindow(hwnd);
    return 0;
  }

  // Closing (not to the tray) while chat windows are open: they go first,
  // then this window closes again as the only one. Before the engine sees
  // it, since the engine asks the app whether it may quit only when the last
  // window closes, and with chat windows open this is not it.
  if (message == WM_CLOSE && !tray_enabled_ && chat_windows_ &&
      chat_windows_->HasWindows()) {
    if (!closing_chat_windows_) {
      closing_chat_windows_ = true;
      ::SetTimer(hwnd, kCloseChatWindowsTimerId, kCloseChatWindowsTimeoutMs,
                 nullptr);
      chat_windows_->CloseAll([this, hwnd]() {
        ::KillTimer(hwnd, kCloseChatWindowsTimerId);
        closing_chat_windows_ = false;
        ::PostMessage(hwnd, WM_CLOSE, 0, 0);
      });
    }
    return 0;
  }

  if (message == WM_CLOSE && !tray_enabled_ && exit_channel_ &&
      !exit_answered_) {
    RequestExit();
    return 0;
  }

  // Whether this window is in front and on screen, for the chat windows'
  // sake (ChatWindowHost::ReportMainState). Only reported, never handled.
  if (chat_windows_) {
    switch (message) {
      case WM_ACTIVATE:
        // Activated while minimised (HIWORD) is not in front.
        chat_windows_->ReportMainState(
            LOWORD(wparam) != WA_INACTIVE && HIWORD(wparam) == 0,
            ::IsWindowVisible(hwnd) && !::IsIconic(hwnd));
        break;
      case WM_SIZE:
        chat_windows_->ReportMainState(
            ::GetActiveWindow() == hwnd && wparam != SIZE_MINIMIZED,
            ::IsWindowVisible(hwnd) && wparam != SIZE_MINIMIZED);
        break;
      case WM_SHOWWINDOW:
        // Into the tray and back: no WM_SIZE for those.
        chat_windows_->ReportMainState(
            wparam != FALSE && ::GetActiveWindow() == hwnd,
            wparam != FALSE && !::IsIconic(hwnd));
        break;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  // Explorer broadcasts this when it (re)starts, with every tray icon gone.
  // Without putting ours back, a window hidden to the tray would have nothing
  // left to bring it back, and closing would keep hiding it.
  static const UINT taskbar_created =
      ::RegisterWindowMessageW(L"TaskbarCreated");
  if (message == taskbar_created && taskbar_created != 0) {
    // The message also comes when the icon survived (a taskbar or DPI
    // change), and then adding fails because it is still there: updating it
    // in place is the answer to that case. Only when neither works is the
    // icon really gone, and then the window is shown rather than stranded.
    if (tray_enabled_ && ::Shell_NotifyIconW(NIM_ADD, &tray_icon_) == FALSE &&
        ::Shell_NotifyIconW(NIM_MODIFY, &tray_icon_) == FALSE) {
      SetTrayEnabled(false);
    }
    return 0;
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;

    case WM_CLOSE:
      if (tray_enabled_) {
        ::ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;

    case WM_MOVE:
    case WM_SIZE:
      ScheduleGeometryReport();
      break;

    case WM_TIMER:
      if (wparam == kCloseChatWindowsTimerId) {
        ::KillTimer(hwnd, kCloseChatWindowsTimerId);
        if (chat_windows_) chat_windows_->FinishCloseAll();
        return 0;
      }
      if (wparam == kExitRequestTimerId) {
        FinishExitRequest();
        return 0;
      }
      if (wparam == kGeometryTimerId) {
        ::KillTimer(hwnd, kGeometryTimerId);
        ReportGeometry();
        return 0;
      }
      break;

    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
          ShowFromTray();
          break;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          break;
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::RequestExit() {
  // Asked already: this close waits for that one.
  if (exit_requested_) return;
  exit_requested_ = true;
  ::SetTimer(GetHandle(), kExitRequestTimerId, kExitRequestTimeoutMs, nullptr);
  // Whatever Dart answers, and if it never does, the window closes.
  auto finish = [this]() { FinishExitRequest(); };
  auto reply = std::make_unique<
      flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [finish](const flutter::EncodableValue*) { finish(); },
      [finish](const std::string&, const std::string&,
               const flutter::EncodableValue*) { finish(); },
      finish);
  exit_channel_->InvokeMethod("requestExit", nullptr, std::move(reply));
}

void FlutterWindow::FinishExitRequest() {
  HWND hwnd = GetHandle();
  // Once, and not when the window is already on its way out.
  if (exit_answered_ || hwnd == nullptr) return;
  exit_answered_ = true;
  ::KillTimer(hwnd, kExitRequestTimerId);
  ::PostMessage(hwnd, WM_CLOSE, 0, 0);
}

void FlutterWindow::ScheduleGeometryReport() {
  HWND hwnd = GetHandle();
  // Restarts the timer if it is already running.
  if (hwnd != nullptr) {
    ::SetTimer(hwnd, kGeometryTimerId, kGeometryReportDelayMs, nullptr);
  }
}

flutter::EncodableValue FlutterWindow::CurrentGeometry() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || !::IsWindowVisible(hwnd) || ::IsIconic(hwnd)) {
    return flutter::EncodableValue();
  }
  RECT normal;
  bool maximized = false;
  if (!GetPlacement(&normal, &maximized)) return flutter::EncodableValue();
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("x"),
       flutter::EncodableValue(static_cast<int32_t>(normal.left))},
      {flutter::EncodableValue("y"),
       flutter::EncodableValue(static_cast<int32_t>(normal.top))},
      {flutter::EncodableValue("width"),
       flutter::EncodableValue(
           static_cast<int32_t>(normal.right - normal.left))},
      {flutter::EncodableValue("height"),
       flutter::EncodableValue(
           static_cast<int32_t>(normal.bottom - normal.top))},
      {flutter::EncodableValue("maximized"), flutter::EncodableValue(maximized)},
  });
}

void FlutterWindow::ReportGeometry() {
  if (!windows_channel_) return;
  auto geometry = CurrentGeometry();
  if (geometry.IsNull()) return;
  windows_channel_->InvokeMethod(
      "geometryChanged",
      std::make_unique<flutter::EncodableValue>(std::move(geometry)));
}

void FlutterWindow::SetTrayEnabled(bool enabled) {
  if (enabled == tray_enabled_) return;
  HWND hwnd = GetHandle();
  if (enabled) {
    if (hwnd == nullptr) return;
    tray_icon_ = {};
    tray_icon_.cbSize = sizeof(tray_icon_);
    tray_icon_.hWnd = hwnd;
    tray_icon_.uID = kTrayIconId;
    tray_icon_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    tray_icon_.uCallbackMessage = kTrayMessage;
    tray_icon_.hIcon = ::LoadIcon(::GetModuleHandle(nullptr),
                                  MAKEINTRESOURCE(IDI_APP_ICON));
    wcscpy_s(tray_icon_.szTip, L"Hardline");
    tray_enabled_ = ::Shell_NotifyIconW(NIM_ADD, &tray_icon_) != FALSE;
  } else {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
    tray_enabled_ = false;
    // Hidden with nothing left to bring it back: show it again.
    if (hwnd != nullptr && !::IsWindowVisible(hwnd)) {
      ::ShowWindow(hwnd, SW_SHOWNORMAL);
    }
  }
}

void FlutterWindow::ShowFromTray() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  ::ShowWindow(hwnd, ::IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) return;
  ::AppendMenuW(menu, MF_STRING, kTrayMenuOpen, L"Open Hardline");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayMenuQuit, L"Quit");
  ::SetMenuDefaultItem(menu, kTrayMenuOpen, FALSE);

  POINT cursor;
  ::GetCursorPos(&cursor);
  // Without this the menu does not close when the person clicks elsewhere.
  ::SetForegroundWindow(hwnd);
  const UINT chosen = static_cast<UINT>(::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x,
      cursor.y, 0, hwnd, nullptr));
  ::DestroyMenu(menu);

  if (chosen == kTrayMenuOpen) {
    ShowFromTray();
  } else if (chosen == kTrayMenuQuit) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
    tray_enabled_ = false;
    ::PostMessage(hwnd, WM_CLOSE, 0, 0);
  }
}
