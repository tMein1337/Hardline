// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Flutter's loader, with one change: CanvasKit (the renderer) comes from this
// server, where `flutter build web` puts it, instead of Google's CDN. The web
// app runs on its owner's own server, so it should not need, or tell, anyone
// else to start.
{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
  },
});
