// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Ends an account whose tab has closed, when "Stay logged in" is off for it
// (lib/features/accounts/browser_session.dart).
//
// A page cannot tell, while it goes away, whether it is closing or reloading:
// the browser's own reload button tells it nothing. So the page hands its
// session to this worker instead, which outlives it, and waits a moment. A
// reload is back within that moment and says so; the accounts stay. A
// closed tab is not, and the worker logs its accounts out at their
// homeserver and deletes their databases.
//
// It handles no requests: no `fetch` listener, so the app loads as it would
// without it.

// How long a reload has to say it is back. While a page of the site is
// still starting (it has not said hello yet, which it does early in main()),
// the wait goes on, up to MAX_WAIT_MS, so a slow reload is not taken for a
// closed tab.
const GRACE_MS = 10000;
const STEP_MS = 5000;
const MAX_WAIT_MS = 120000;

/** Tab id -> the sessions it left behind, until they are settled. */
const leaving = new Map();

/** Pages that have said hello: these are not still starting. */
const started = new Set();

self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("message", (event) => {
  const message = event.data || {};
  if (typeof message.tab !== "string") return;
  if (message.type === "back") {
    if (event.source && event.source.id) started.add(event.source.id);
    leaving.delete(message.tab);
    return;
  }
  if (message.type !== "leave" || !Array.isArray(message.sessions)) return;
  const left = message.sessions.map((session) => ({
    homeserver: String(session.homeserver || ""),
    token: String(session.token || ""),
    database: String(session.database || ""),
  }));
  leaving.set(message.tab, left);
  event.waitUntil(settle(message.tab, left, Date.now()));
});

async function settle(tab, left, since) {
  await sleep(GRACE_MS);
  while (
    leaving.get(tab) === left &&
    Date.now() - since < MAX_WAIT_MS &&
    (await somePageStarting())
  ) {
    await sleep(STEP_MS);
  }
  if (leaving.get(tab) !== left) return;
  leaving.delete(tab);
  await Promise.allSettled(
    left.flatMap((session) => [logOut(session), deleteDatabase(session.database)]),
  );
}

async function somePageStarting() {
  const pages = await self.clients.matchAll({
    type: "window",
    includeUncontrolled: true,
  });
  return pages.some((page) => !started.has(page.id));
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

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
