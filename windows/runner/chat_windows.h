// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef RUNNER_CHAT_WINDOWS_H_
#define RUNNER_CHAT_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter_windows.h>
#include <windows.h>

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>

#include "win32_window.h"

// A chat in a window of its own (lib/features/shell/chat_windows.dart).
//
// Not a second engine, like the overlay, but a second *view* of the app's one
// engine: the same isolate draws into it, with the same Matrix client and the
// same providers, so a message typed here is sent by the client the main
// window shows. The engine has supported several views since Flutter 3.22;
// what stable Flutter still lacks is the API that makes the window for one,
// which is all this class adds.
class ChatWindow : public Win32Window {
 public:
  // |on_close_requested| runs when the person closes the window. The window
  // stays until Dart has taken its view out of the widget tree and asks for
  // it to go, since drawing into a view that is gone is an error.
  // |on_state_changed| runs when it comes to the front or leaves it, and
  // when it is minimised or comes back.
  ChatWindow(FlutterDesktopEngineRef engine,
             std::function<void(int64_t view_id)> on_close_requested,
             std::function<void(int64_t view_id, bool active, bool visible)>
                 on_state_changed);
  ~ChatWindow() override;

  // The view's id, as Dart's `FlutterView.viewId` has it; -1 before Create.
  int64_t view_id() const { return view_id_; }

  // Shows the window and gives it the keyboard.
  void Activate();

  // Keeps the window above all others, or stops doing so.
  void SetAlwaysOnTop(bool on_top);

  // Wider by |by| logical pixels for the members card, keeping the window on
  // its screen, or narrower if negative, though never by more than was
  // added. A maximised window keeps its size and changes once restored.
  void Widen(int by);

  // What Widen has added and not taken back, in physical pixels now.
  LONG ExtraWidth();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  Size MinimumSize() const override;
  const wchar_t* WindowClassName() const override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  FlutterDesktopEngineRef engine_;
  std::function<void(int64_t)> on_close_requested_;
  std::function<void(int64_t, bool, bool)> on_state_changed_;
  // As last reported, so that only changes are.
  bool active_ = false;
  bool visible_ = false;
  void ReportState(bool active);
  FlutterDesktopViewControllerRef controller_ = nullptr;
  int64_t view_id_ = -1;
  // Logical pixels, so that a move to a monitor of another scale keeps it.
  int extra_width_ = 0;
};

// `hardline/chat_windows` on the app engine: opens, shows, retitles and closes
// chat windows, and tells Dart when the person closes one.
class ChatWindowHost {
 public:
  // |main_window| is where a new window opens beside.
  ChatWindowHost(flutter::BinaryMessenger* messenger, HWND main_window);
  ~ChatWindowHost();

  ChatWindowHost(const ChatWindowHost&) = delete;
  ChatWindowHost& operator=(const ChatWindowHost&) = delete;

  bool HasWindows() const { return !windows_.empty(); }

  // Tells Dart whether the main window is in front and whether it is on
  // screen. While a chat window has the focus the app counts as in front
  // whatever the main window does.
  void ReportMainState(bool active, bool visible);

  // Brings the main window to the front.
  void ShowMain();

  // Asks Dart to close every window, which takes their views out of its
  // tree first, and runs |done| once it has, or once it cannot. Before the
  // main window closes: the engine only asks the app whether it may quit
  // when the last window closes.
  void CloseAll(std::function<void()> done);

  // Closes every window without waiting for Dart any longer, and runs the
  // |done| CloseAll was given, if it has not run yet.
  void FinishCloseAll();

 private:
  // Returns the new view's id, or -1 if the window could not be made. At
  // |frame| (physical pixels, as GetFrame gives it) when there is one and it
  // is still on a screen, else |width| x |height| logical pixels beside the
  // main window.
  int64_t Open(FlutterDesktopEngineRef engine, const std::wstring& title,
               int width, int height, const RECT* frame);
  ChatWindow* Find(int64_t view_id);

  HWND main_window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::map<int64_t, std::unique_ptr<ChatWindow>> windows_;
  // Cleared when the host goes, for answers from Dart that arrive after.
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  // What CloseAll runs once the windows are gone.
  std::function<void()> close_all_done_;
  // Last reported by ReportMainState.
  bool main_active_ = true;
  bool main_visible_ = true;
};

#endif  // RUNNER_CHAT_WINDOWS_H_
