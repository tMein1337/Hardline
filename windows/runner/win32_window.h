#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling
class Win32Window {
 public:
  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  Win32Window();
  virtual ~Win32Window();

  // Creates a win32 window with |title| that is positioned and sized using
  // |origin| and |size|. New windows are created on the default monitor. Window
  // sizes are specified to the OS in physical pixels, hence to ensure a
  // consistent size this function will scale the inputted width and height as
  // as appropriate for the default monitor. The window is invisible until
  // |Show| is called. Returns true if the window was created successfully.
  bool Create(const std::wstring& title, const Point& origin, const Size& size);

  // Show the current window. Returns true if the window was successfully shown.
  bool Show();

  // Release OS resources associated with window.
  void Destroy();

  // Inserts |content| into the window tree, and gives it the keyboard
  // unless |focus| is false. Focusing it activates this window, hidden or
  // not.
  void SetChildContent(HWND content, bool focus = true);

  // Hides the hosted content, takes it out of the window tree (it becomes a
  // window without a parent) and forgets it, so that this window no longer
  // sizes or focuses it. Returns it, or nullptr if there was none.
  HWND DetachChildContent();

  // Returns the backing Window handle to enable clients to set icon and other
  // window properties. Returns nullptr if the window has been destroyed.
  HWND GetHandle();

  // If true, closing this window will quit the application.
  void SetQuitOnClose(bool quit_on_close);

  // Makes the first Show() minimise the window without activating it, for a
  // start with `--minimized` (autostart).
  void SetStartMinimized(bool start_minimized);

  // Puts the window back at |normal|, its frame when neither maximised nor
  // minimised, in the workspace coordinates GetWindowPlacement uses, and
  // maximised if |maximized|. Before the first Show() the window stays hidden
  // and Show() maximises it. Refused, leaving the window where it is, when
  // too little of |normal| would be on any monitor's work area.
  bool RestorePlacement(const RECT& normal, bool maximized);

  // The window's normal frame and whether it is maximised, as
  // RestorePlacement takes them.
  bool GetPlacement(RECT* normal, bool* maximized);

  // Return a RECT representing the bounds of the current client area.
  RECT GetClientArea();

 protected:
  // Processes and route salient window messages for mouse handling,
  // size change and DPI. Delegates handling of these to member overloads that
  // inheriting classes can handle.
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // Called when CreateAndShow is called, allowing subclass window-related
  // setup. Subclasses should return false if setup fails.
  virtual bool OnCreate();

  // Called when Destroy is called.
  virtual void OnDestroy();

  // The smallest the window may be dragged to, in logical pixels.
  virtual Size MinimumSize() const;

  // The window class, so that tests (and Windows) can tell kinds of window
  // apart. Must be a string that lives as long as the program.
  virtual const wchar_t* WindowClassName() const;

 private:
  friend class WindowClassRegistrar;

  // OS callback called by message pump. Handles the WM_NCCREATE message which
  // is passed when the non-client area is being created and enables automatic
  // non-client DPI scaling so that the non-client area automatically
  // responds to changes in DPI. All other messages are handled by
  // MessageHandler.
  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;

  // Retrieves a class instance pointer for |window|
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;

  // Update the window frame's theme to match the system theme.
  static void UpdateTheme(HWND const window);

  bool quit_on_close_ = false;

  bool start_minimized_ = false;

  // Set by RestorePlacement before the first Show().
  bool start_maximized_ = false;

  // While RestorePlacement moves the window: the saved frame is already in
  // the target monitor's pixels, so WM_DPICHANGED must not scale it again.
  bool restoring_placement_ = false;

  // window handle for top level window.
  HWND window_handle_ = nullptr;

  // window handle for hosted content.
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
