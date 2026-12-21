// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Ends the accounts a closed tab took along, when "Stay logged in" is off for
// them (lib/features/accounts/browser_session.dart).
//
// A page cannot tell, while it goes away, whether it is closing or reloading:
// the browser's own reload button tells it nothing. So the page hands its
// sessions to this worker instead, which outlives it, and waits a moment.
// Every page of the site tells the worker which accounts it has open
// ("hello"), and the worker asks again whenever it has sessions to settle
// ("who"), since the browser may have restarted it meanwhile and it keeps
// nothing. A session whose account a page has open by then stays: the
// reloaded tab, or another tab that has it. Otherwise the worker logs it out
// at its homeserver and deletes its database. While a page of the site is
// still starting (has not said hello yet), it waits on, up to MAX_WAIT_MS,
// so a slow reload is not taken for a closed tab.
//
// It handles no requests: no `fetch` listener, so the app loads as it would
// without it.

// Everything, the logout included, well below what browsers let a worker
// spend on one event (Firefox stops it after about 30 seconds).
const GRACE_MS = 6000;
const STEP_MS = 2000;
const MAX_WAIT_MS = 15000;
const FETCH_MS = 8000;

/** Page (client id) -> the databases it has open, as it last said. */
const openBy = new Map();

/** Database -> the session waiting to be settled. */
const leaving = new Map();

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) =>
  event.waitUntil(self.clients.claim()),
);

self.addEventListener("message", (event) => {
  const message = event.data || {};
  const page = event.source && event.source.id;
  if (message.type === "hello" && page) {
    openBy.set(page, new Set((message.open || []).map(String)));
    return;
  }
  if (message.type !== "leave" || !Array.isArray(message.sessions)) return;
  if (page) openBy.delete(page);
  const since = Date.now();
  const settling = [];
  for (const raw of message.sessions) {
    const session = {
      homeserver: String(raw.homeserver || ""),
      token: String(raw.token || ""),
      database: String(raw.database || ""),
    };
    if (!session.database) continue;
    leaving.set(session.database, session);
    settling.push(settle(session, page, since));
  }
  event.waitUntil(askWho(page).then(() => Promise.allSettled(settling)));
});

async function askWho(leaver) {
  for (const page of await pages()) {
    if (page.id !== leaver) page.postMessage({ type: "who" });
  }
}

async function settle(session, leaver, since) {
  await sleep(GRACE_MS);
  for (;;) {
    if (leaving.get(session.database) !== session) return;
    const others = (await pages()).filter((page) => page.id !== leaver);
    if (others.some((page) => openBy.get(page.id)?.has(session.database))) {
      leaving.delete(session.database);
      return;
    }
    const starting = others.some((page) => !openBy.has(page.id));
    if (!starting || Date.now() - since >= MAX_WAIT_MS) break;
    await sleep(STEP_MS);
  }
  leaving.delete(session.database);
  // The database goes only once the session is over. If the logout does not
  // get through (offline, the server down), it stays, and the next start of
  // the app finds the token there, ends the session and then deletes it.
  if (!(await logOut(session))) return;
  await deleteDatabase(session.database);
  // Other tabs may still list the account; they drop it.
  for (const page of await pages()) {
    page.postMessage({ type: "gone", database: session.database });
  }
}

function pages() {
  return self.clients.matchAll({ type: "window", includeUncontrolled: true });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** Whether the session is over: ended now, or no longer valid (401). */
async function logOut({ homeserver, token }) {
  if (!homeserver || !token) return true;
  try {
    // The path is kept: a homeserver may live below one.
    const base = homeserver.endsWith("/") ? homeserver : homeserver + "/";
    const url = new URL("_matrix/client/v3/logout", base);
    const response = await fetch(url, {
      method: "POST",
      headers: { Authorization: "Bearer " + token },
      credentials: "omit",
      signal: AbortSignal.timeout(FETCH_MS),
    });
    return response.ok || response.status === 401;
  } catch (_) {
    return false;
  }
}

function deleteDatabase(name) {
  if (!name) return Promise.resolve();
  return new Promise((resolve) => {
    const request = indexedDB.deleteDatabase(name);
    request.onsuccess = request.onerror = request.onblocked = resolve;
  });
}
