#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

// What the tray icon sends this window, and the ids in its menu.
constexpr UINT kTrayMessage = WM_APP + 0x51;
constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayMenuOpen = 1;
constexpr UINT kTrayMenuQuit = 2;

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int length = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                           utf8.data(),
                                           static_cast<int>(utf8.size()),
                                           nullptr, 0);
  if (length <= 0) return {};
  std::wstring utf16(static_cast<size_t>(length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                        static_cast<int>(utf8.size()), utf16.data(), length);
  return utf16;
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
    } else {
      result->NotImplemented();
    }
  });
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
  SetTrayEnabled(false);
  tray_channel_ = nullptr;
  windows_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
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
