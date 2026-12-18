// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

#ifndef RUNNER_CHAT_WINDOWS_H_
#define RUNNER_CHAT_WINDOWS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// How a window is framed on this desktop, decided once in my_application.cc.
enum class WindowFrame {
  // The system's title bar.
  kSystem,
  // GTK's header bar (GNOME).
  kHeaderBar,
  // None: a tiling compositor arranges and closes windows itself.
  kNone,
};

// `hardline/chat_windows` on the app engine: chats in windows of their own
// (lib/features/shell/chat_windows.dart).
//
// Each window holds a further FlView of the app's one engine, not an engine of
// its own, so the same isolate draws into it, with the same Matrix client and
// the same providers.
typedef struct _ChatWindowHost ChatWindowHost;

// |main_window| is the app's own window: while chat windows are open, the
// app's lifecycle is worked out from all of them together.
ChatWindowHost* chat_window_host_new(FlEngine* engine, GtkWindow* main_window,
                                     WindowFrame frame);

// For the main window's delete-event: while chat windows are open, asks Dart
// to close them (which keeps their frames for next time), closes the main
// window again once that is done or after a few seconds, and returns TRUE
// so that this close stops here. FALSE when there is nothing to close first.
gboolean chat_window_host_close_all_first(ChatWindowHost* host);

// Closes every chat window and stops answering on the channel.
void chat_window_host_free(ChatWindowHost* host);

#endif  // RUNNER_CHAT_WINDOWS_H_
