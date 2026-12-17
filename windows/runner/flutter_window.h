#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>

#include "chat_windows.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // The app engine's messenger, for the overlay bridge to hang its channels
  // on. Null before Create has run, and after the window is destroyed.
  flutter::BinaryMessenger* messenger() const;

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The tray icon, on `hardline/tray`. While it is on, closing the window
  // hides it instead, and the icon brings it back or quits.
  void SetTrayEnabled(bool enabled);
  void ShowFromTray();
  void ShowTrayMenu();

  bool tray_enabled_ = false;
  NOTIFYICONDATAW tray_icon_ = {};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      tray_channel_;

  // Tells Dart, on `hardline/windows`, where the window now is, once it has
  // stopped moving (lib/features/settings/system/window_geometry.dart).
  void ScheduleGeometryReport();
  void ReportGeometry();
  // The window's frame as Dart stores it, or null while it is hidden or
  // minimised, when there is nothing worth remembering.
  flutter::EncodableValue CurrentGeometry();

  // `hardline/windows`: sets the window's title, and puts it back where it
  // was last time.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      windows_channel_;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Chats in windows of their own, drawn by this window's engine. Declared
  // after the controller so that, members going in reverse order, it goes
  // first: each of its windows removes a view from the engine on the way
  // out. (OnDestroy resets it first as well.)
  std::unique_ptr<ChatWindowHost> chat_windows_;

  // While the chat windows are being closed before this one.
  bool closing_chat_windows_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
