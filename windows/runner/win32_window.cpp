#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <set>
#include <string>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the registration of the Win32Window window classes.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns |class_name|, registering the class if it hasn't previously been
  // registered.
  const wchar_t* GetWindowClass(const wchar_t* class_name);

  // Unregisters every class. Should only be called if there are no instances
  // of the window.
  void UnregisterWindowClasses();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  std::set<std::wstring> registered_;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass(const wchar_t* class_name) {
  if (registered_.count(class_name) == 0) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = class_name;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    registered_.insert(class_name);
  }
  return class_name;
}

void WindowClassRegistrar::UnregisterWindowClasses() {
  for (const std::wstring& class_name : registered_) {
    UnregisterClass(class_name.c_str(), nullptr);
  }
  registered_.clear();
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass(WindowClassName());

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  // Only the first time: a later Show() is somebody asking for the window.
  const bool maximized = start_maximized_;
  start_maximized_ = false;
  if (start_minimized_) {
    start_minimized_ = false;
    if (maximized) {
      // Minimised, but un-minimising brings it back maximised.
      WINDOWPLACEMENT placement{};
      placement.length = sizeof(placement);
      if (GetWindowPlacement(window_handle_, &placement)) {
        placement.showCmd = SW_SHOWMINNOACTIVE;
        placement.flags |= WPF_RESTORETOMAXIMIZED;
        return SetWindowPlacement(window_handle_, &placement);
      }
    }
    return ShowWindow(window_handle_, SW_SHOWMINNOACTIVE);
  }
  return ShowWindow(window_handle_, maximized ? SW_SHOWMAXIMIZED
                                              : SW_SHOWNORMAL);
}

bool Win32Window::RestorePlacement(const RECT& normal, bool maximized) {
  if (window_handle_ == nullptr) return false;
  if (normal.right - normal.left <= 0 || normal.bottom - normal.top <= 0) {
    return false;
  }
  // A monitor that has been unplugged, or rearranged, since: the window would
  // open where nobody can reach it. Enough of it has to be on a work area to
  // grab the title bar.
  HMONITOR monitor = MonitorFromRect(&normal, MONITOR_DEFAULTTONULL);
  if (monitor == nullptr) return false;
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) return false;
  RECT visible;
  if (!IntersectRect(&visible, &normal, &info.rcWork) ||
      visible.right - visible.left < 120 || visible.bottom - visible.top < 60) {
    return false;
  }

  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!GetWindowPlacement(window_handle_, &placement)) return false;
  const bool shown = IsWindowVisible(window_handle_) != FALSE;
  placement.flags = 0;
  placement.rcNormalPosition = normal;
  placement.showCmd =
      !shown ? SW_HIDE : (maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
  restoring_placement_ = true;
  const bool ok = SetWindowPlacement(window_handle_, &placement) != FALSE;
  restoring_placement_ = false;
  if (ok && !shown) start_maximized_ = maximized;
  return ok;
}

bool Win32Window::GetPlacement(RECT* normal, bool* maximized) {
  if (window_handle_ == nullptr) return false;
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!GetWindowPlacement(window_handle_, &placement)) return false;
  *normal = placement.rcNormalPosition;
  *maximized = placement.showCmd == SW_SHOWMAXIMIZED ||
               (placement.showCmd == SW_SHOWMINIMIZED &&
                (placement.flags & WPF_RESTORETOMAXIMIZED) != 0);
  return true;
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_GETMINMAXINFO: {
      // Scaled by DPI so the limit is a logical size.
      const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
      const double scale = dpi / 96.0;
      const Size minimum = MinimumSize();
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = static_cast<LONG>(minimum.width * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(minimum.height * scale);
      return 0;
    }

    case WM_DPICHANGED: {
      if (restoring_placement_) return 0;
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClasses();
  }
}

HWND Win32Window::DetachChildContent() {
  HWND content = child_content_;
  child_content_ = nullptr;
  if (content != nullptr) {
    // The keyboard stays with this window, not with content on its way out.
    HWND focus = GetFocus();
    if (focus != nullptr && (focus == content || IsChild(content, focus))) {
      SetFocus(window_handle_);
    }
    // Hidden first: a visible child without a parent shows on the desktop.
    ShowWindow(content, SW_HIDE);
    SetParent(content, nullptr);
  }
  return content;
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content, bool focus) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  if (focus) SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetStartMinimized(bool start_minimized) {
  start_minimized_ = start_minimized;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

const wchar_t* Win32Window::WindowClassName() const {
  return kWindowClassName;
}

Win32Window::Size Win32Window::MinimumSize() const {
  // Below roughly this width the rail + room list + chat columns stop fitting
  // side by side.
  return Size(940, 560);
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
