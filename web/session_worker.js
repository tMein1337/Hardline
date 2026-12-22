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
// at its homeserver and deletes its database. A reloaded page of the app
// says so as soon as it loads ("back", from flutter_bootstrap.js), long
// before the app runs. While one has not said which accounts it has open,
// the worker waits on: up to MAX_WAIT_MS, and for a reload of the closing
// tab itself as long as the app takes to start, up to BACK_WAIT_MS, so a
// slow connection does not end the session a reload is meant to keep. Should the
// browser stop the worker sooner, the next start of the app ends it.
//
// It handles no requests: no `fetch` listener, so the app loads as it would
// without it. Push notifications are the worker's other job, in a file of
// their own.
importScripts("push_worker.js");

// Without a reload to wait for, everything, the logout included, stays well
// below what browsers let a worker spend on one event (Firefox stops it after
// about 30 seconds).
// GRACE_MS is also how long a reload may take before its page exists at all
// (the server's first answer): one slower than that counts as closed.
const GRACE_MS = 12000;
const STEP_MS = 2000;
const MAX_WAIT_MS = 18000;
const FETCH_MS = 8000;
// Shorter than a tab keeps others off the account it handed over (_leavingFor
// in lib/features/accounts/browser_session.dart).
const BACK_WAIT_MS = 120000;

/** Page (client id) -> the databases it has open, as it last said. */
const openBy = new Map();

/** Database -> the session waiting to be settled. */
const leaving = new Map();

/** Page -> the tab it reloads, for a page that is back but not started. */
const backFrom = new Map();

/** Page -> what to call once it has said hello. */
const helloFrom = new Map();

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) =>
  event.waitUntil(self.clients.claim()),
);

self.addEventListener("message", (event) => {
  const message = event.data || {};
  const page = event.source && event.source.id;
  if (message.type === "hello" && page) {
    openBy.set(page, new Set((message.open || []).map(String)));
    backFrom.delete(page);
    helloFrom.get(page)?.();
    return;
  }
  if (message.type === "back" && page && message.tab) {
    backFrom.set(page, String(message.tab));
    // Keeps the worker running while the page starts, where the browser
    // lets an event do that.
    event.waitUntil(
      new Promise((resolve) => {
        helloFrom.set(page, resolve);
        setTimeout(resolve, BACK_WAIT_MS);
      }).then(() => {
        helloFrom.delete(page);
        backFrom.delete(page);
      }),
    );
    return;
  }
  if (message.type !== "leave" || !Array.isArray(message.sessions)) return;
  if (page) {
    openBy.delete(page);
    backFrom.delete(page);
  }
  const tab = message.tab ? String(message.tab) : null;
  // Pages there already: any other turning up meanwhile may be the reload,
  // still loading.
  const before = pages().then((list) => new Set(list.map((p) => p.id)));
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
    settling.push(settle(session, page, tab, since, before));
  }
  event.waitUntil(askWho(page).then(() => Promise.allSettled(settling)));
});

async function askWho(leaver) {
  for (const page of await pages()) {
    if (page.id !== leaver) page.postMessage({ type: "who" });
  }
}

async function settle(session, leaver, tab, since, before) {
  const known = await before;
  await sleep(GRACE_MS);
  for (;;) {
    if (leaving.get(session.database) !== session) return;
    const others = (await pages()).filter((page) => page.id !== leaver);
    if (others.some((page) => openBy.get(page.id)?.has(session.database))) {
      leaving.delete(session.database);
      return;
    }
    const waited = Date.now() - since;
    const reloading =
      tab !== null &&
      others.some(
        (page) => backFrom.get(page.id) === tab && !openBy.has(page.id),
      );
    if (reloading && waited < BACK_WAIT_MS) {
      await sleep(STEP_MS);
      continue;
    }
    // Only pages of the app count, while they have not said which accounts
    // they have open: those that said they are back from a reload, and new
    // ones of the app that may be about to.
    const starting = others.some(
      (page) =>
        !openBy.has(page.id) &&
        (backFrom.has(page.id) ||
          (!known.has(page.id) && page.url.startsWith(self.registration.scope))),
    );
    if (!starting || waited >= MAX_WAIT_MS) break;
    await sleep(STEP_MS);
  }
  leaving.delete(session.database);
  // The database goes only once the session is over. If the logout does not
  // get through (offline, the server down), it stays, and the next start of
  // the app finds the token there, ends the session and then deletes it.
  const end = await logOut(session);
  if (end === "failed") return;
  const expired = end === "expired";
  if (expired) await noteExpired(session.database);
  await deleteDatabase(session.database);
  // Other tabs may still list the account; they drop it.
  for (const page of await pages()) {
    page.postMessage({ type: "gone", database: session.database, expired });
  }
}

function pages() {
  return self.clients.matchAll({ type: "window", includeUncontrolled: true });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * "over": ended now, or no longer valid (401). "expired": only the token ran
 * out, so that nothing here can end the session. Or "failed".
 */
async function logOut({ homeserver, token }) {
  if (!homeserver || !token) return "over";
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
    if (response.ok) return "over";
    if (response.status !== 401) return "failed";
    const answer = await response.json().catch(() => null);
    return answer?.soft_logout === true ? "expired" : "over";
  } catch (_) {
    return "failed";
  }
}

/** Deletes an account's database, and its media cache of the same name. */
async function deleteDatabase(name) {
  if (!name) return;
  try {
    await caches.delete(name);
  } catch (_) {
    // No Cache API here, so no media in it.
  }
  await new Promise((resolve) => {
    const request = indexedDB.deleteDatabase(name);
    request.onsuccess = request.onerror = request.onblocked = resolve;
  });
}
