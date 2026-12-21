// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Ends an account whose tab has closed, when "Stay logged in" is off for it
// (lib/features/accounts/browser_session.dart).
//
// A page cannot tell, while it goes away, whether it is closing or reloading:
// the browser's own reload button tells it nothing. So the page hands its
// session to this worker instead, which outlives it, and waits a moment. A
// reload is back within that moment and says so; the account stays. A closed
// tab is not, and the worker logs it out at its homeserver and deletes its
// database.
//
// It handles no requests: no `fetch` listener, so the app loads as it would
// without it.

const GRACE_MS = 10000;

/** Tab id -> what it left behind, until the grace runs out. */
const leaving = new Map();

self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("message", (event) => {
  const message = event.data || {};
  if (typeof message.tab !== "string") return;
  if (message.type === "back") {
    leaving.delete(message.tab);
    return;
  }
  if (message.type !== "leave") return;
  const left = {
    homeserver: String(message.homeserver || ""),
    token: String(message.token || ""),
    database: String(message.database || ""),
  };
  leaving.set(message.tab, left);
  event.waitUntil(
    new Promise((resolve) => setTimeout(resolve, GRACE_MS)).then(() => {
      if (leaving.get(message.tab) !== left) return;
      leaving.delete(message.tab);
      return Promise.allSettled([logOut(left), deleteDatabase(left.database)]);
    }),
  );
});

function logOut({ homeserver, token }) {
  if (!homeserver || !token) return Promise.resolve();
  const url = new URL("_matrix/client/v3/logout", homeserver);
  return fetch(url, {
    method: "POST",
    headers: { Authorization: "Bearer " + token },
    credentials: "omit",
  });
}

function deleteDatabase(name) {
  if (!name) return Promise.resolve();
  return new Promise((resolve) => {
    const request = indexedDB.deleteDatabase(name);
    request.onsuccess = request.onerror = request.onblocked = resolve;
  });
}
