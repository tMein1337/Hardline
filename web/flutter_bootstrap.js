// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Flutter's loader. CanvasKit (the renderer) and the
// fallback fonts (Roboto, and Noto for emoji and other scripts) come from this
// server instead of Google's: CanvasKit where `flutter build web` puts it, the
// fonts where tool/web/fetch_fonts.sh does. The web app runs on its owner's
// own server, so it should not need, or tell, anyone else to run.
{{flutter_js}}
{{flutter_build_config}}

// flutter_rust_bridge, which loads the encryption library (vodozemac), runs
// exactly one line through `new Function` once the library's script is in:
// `window.wasm_bindgen = wasm_bindgen`. That alone would need 'unsafe-eval'
// in the Content-Security-Policy, which would let any script on the page
// turn text into code. So `Function` answers that one line itself, without
// evaluating anything, and hands everything else to the real `Function`,
// which the policy then refuses.
{
  const RealFunction = window.Function;
  const exposeBindings = "window.wasm_bindgen = wasm_bindgen";
  const AnsweringFunction = function Function(...args) {
    if (args.length === 1 && args[0] === exposeBindings) {
      return () => {
        // The script declares `wasm_bindgen` with a top-level `let`, so it
        // is a global name, but not a property of `window`.
        window.wasm_bindgen = wasm_bindgen;
      };
    }
    return new RealFunction(...args);
  };
  AnsweringFunction.prototype = RealFunction.prototype;
  window.Function = AnsweringFunction;
}

// The app never runs inside another page. A page that framed it could lay
// its own content over it and lead clicks onto Sign out or Verify. Servers
// should forbid that themselves (`frame-ancestors 'none'`, docs/web.md), but
// not every server sends that header.
if (window.top !== window.self) {
  const note = document.createElement("p");
  note.style.cssText = "font: 15px sans-serif; color: #888; margin: 2em;";
  note.textContent = "Hardline does not run inside another page. ";
  const link = document.createElement("a");
  link.href = window.location.href;
  link.target = "_blank";
  link.rel = "noopener noreferrer";
  link.textContent = "Open it on its own.";
  note.append(link);
  document.body.append(note);
} else {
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

  // On iOS, Flutter takes its height from the root element's clientHeight. In
  // a home-screen app that can stay short by the status bar after iOS has
  // given the page the whole screen, while innerHeight and the visual
  // viewport's height are right (measured:
  // https://livingsparks10.github.io/ios-pwa-status-bar-gap/). So innerHeight
  // counts there while it is ahead by no more than a status bar. A larger
  // lead would be a height from before a rotation.
  if (window.navigator.standalone === true) {
    const root = document.documentElement;
    const { get } = Object.getOwnPropertyDescriptor(
      Element.prototype,
      "clientHeight",
    );
    Object.defineProperty(root, "clientHeight", {
      configurable: true,
      get: () => {
        const height = get.call(root);
        const lead = window.innerHeight - height;
        return lead > 0 && lead <= 70 ? window.innerHeight : height;
      },
    });
    // Flutter listens to the visual viewport only.
    window.addEventListener("resize", () =>
      window.visualViewport?.dispatchEvent(new Event("resize")),
    );

    // With an icon added while the status bar style was black-translucent,
    // iOS gives the page the whole screen shortly after the start and leaves
    // it scrolled to minus the status bar's height (measured with iOS 26.5).
    // The app is drawn in the right place, but every tap is reported that
    // much too high and misses its button. The page itself never scrolls, so
    // it goes back to the top. A field being typed in may move it up to stay
    // above the keyboard, never down. Not under a finger: between its press
    // and its lift the move would turn a tap into a drag.
    let touching = false;
    const settle = () => {
      if (touching) return;
      const typing = document.activeElement?.matches("input, textarea");
      if (window.scrollY < 0 || (window.scrollY > 0 && !typing)) {
        window.scrollTo(0, 0);
      }
    };
    for (const type of ["scroll", "resize", "pageshow"]) {
      window.addEventListener(type, settle);
    }
    window.visualViewport?.addEventListener("resize", settle);
    window.visualViewport?.addEventListener("scroll", settle);
    // Once the focus has moved on to another field, or to none.
    window.addEventListener("focusout", () => setTimeout(settle, 300));
    // Once the finger is up and what it tapped has had time to take the
    // focus, for what was put off meanwhile.
    for (const type of ["touchstart", "touchend", "touchcancel"]) {
      window.addEventListener(
        type,
        (event) => {
          touching = event.touches.length > 0;
          if (!touching) setTimeout(settle, 300);
        },
        { capture: true, passive: true },
      );
    }
  }

  _flutter.loader.load({
    config: {
      canvasKitBaseUrl: "canvaskit/",
      fontFallbackBaseUrl: "fallback-fonts/",
    },
  });
}
