# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# Native libraries the *built app* links against and needs at runtime.
# Almost every one of these is dragged in by flutter_webrtc's prebuilt
# libwebrtc.so (confirmed with `ldd`); the voice-message libraries at the
# end are the other exception. A plain Flutter app on NixOS
# needs none of them; that is why this is the app's concern, not the
# Flutter toolchain's. Shared by the devShell and the package.
pkgs:
with pkgs;
[
  libgbm # libgbm.so.1  — WebRTC screen/video capture (GBM)
  libdrm # libdrm.so.2
  glib # libglib-2.0 / libgio-2.0 / libgobject-2.0
  gtk3 # gtk/gdk — Flutter's Linux shell
  stdenv.cc.cc.lib # libstdc++.so.6
  pulseaudio # libpulse — enables system-audio loopback capture and
  #             silences flutter_webrtc's CMake libpulse warning;
  #             libpulse-simple — plays the call join/leave cues
  #             (lib/features/voice/call_sounds.dart)
  sqlite # libsqlite3.so — the store itself no longer loads this: the
  #        package links SQLite3 Multiple Ciphers by absolute path (see
  #        sqlite3mc.nix and postPatch in package.nix). Kept because a
  #        missing SQLite fails silently — the Matrix client throws
  #        before runApp and no window ever appears — so anything still
  #        asking for plain libsqlite3 by name should find it.
  # X11 libs pulled in by libwebrtc.so (top-level attrs; the `xorg.*`
  # set was deprecated in nixpkgs):
  libx11
  libxcomposite
  libxdamage
  libxext
  libxfixes
  libxrandr
  # Wayland screen sharing (linux/screencast/): the portal hands over a
  # PipeWire stream, and its GPU buffers are read back through EGL/GLES.
  # libglvnd only dispatches; the driver itself comes from
  # /run/opengl-driver at runtime.
  pipewire
  libglvnd
  # Voice messages (ogg_opus_player): its plugin library links SDL2 for
  # recording and playback and libopus/libogg for the codec; opusfile and
  # libopusenc come with the package as static archives.
  SDL2
  libopus
  libogg
  # The call overlay on Wayland (linux/runner/overlay_window.cc): a
  # layer-shell surface above every window, games included.
  gtk-layer-shell
  # Which process made an X11 window, for the overlay's per-game layouts.
  libxres
  # Mouse buttons pressed in other programs, for the hotkeys on X11.
  libxi
]
