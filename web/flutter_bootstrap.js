// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Flutter's loader, with two changes: CanvasKit (the renderer) and the
// fallback fonts (Roboto, and Noto for emoji and other scripts) come from this
// server instead of Google's: CanvasKit where `flutter build web` puts it, the
// fonts where tool/web/fetch_fonts.sh does. The web app runs on its owner's
// own server, so it should not need, or tell, anyone else to run.
{{flutter_js}}
{{flutter_build_config}}

// A reload tells the session worker (session_worker.js) at once that this
// tab is back, before the app has loaded, however long that takes on a slow
// connection: it then waits for the app to say which accounts it has open
// rather than taking the tab for closed.
(() => {
  try {
    const tab = sessionStorage.getItem("hardline.tab.id");
    const [entry] = performance.getEntriesByType("navigation");
    if (!tab || !entry || entry.type !== "reload") return;
    navigator.serviceWorker?.ready
      .then((registration) =>
        registration.active?.postMessage({ type: "back", tab }),
      )
      .catch(() => {});
  } catch (_) {}
})();

_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
    fontFallbackBaseUrl: "fallback-fonts/",
  },
});
