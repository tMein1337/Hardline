// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Shows what the homeserver pushes while Hardline is closed. Part of the
// session worker (session_worker.js loads it): a site has one worker, and
// the push subscription belongs to it.
//
// The way here: the homeserver sends an event its push rules picked to the
// push gateway (Sygnal), which encrypts it for this browser and hands it to
// the browser's push service (Apple's, Google's, Mozilla's). What arrives is
// Sygnal's payload (docs/push.md): the event, as far as the homeserver can
// read it, plus `hardline`, which the app gave the gateway when it signed up
// (lib/features/notifications/web_push.dart): the account, what to show, and
// the words for it, since the worker has no translations.
//
// Every push must end in a notification: iOS takes the permission back from
// a site whose pushes show nothing. So whatever goes wrong below, a plain
// "New message" is shown.

// Where a click leaves the room to open, for the page to pick up: a worker
// may be stopped between the click and the page's start, and on iOS the
// address given to openWindow does not always arrive.
const PUSH_CACHE = "hardline-push";
const CLICKED = "clicked";
// In the same cache, one entry for each account with push on in this browser:
// how much it has unread.
const ACCOUNT = "push-account/";
// And one for each database session_worker.js deleted though its session goes
// on: only the token had run out. The app then ends the pushes.
const EXPIRED = "expired/";

// How long the pages may take to say whether they have an account open.
const ANSWER_MS = 500;

// A one-to-one call, and kRtcRingEventTypes in
// lib/features/voice/matrix_rtc_membership.dart.
const RINGS = new Set([
  "m.call.invite",
  "org.matrix.msc4075.rtc.notification",
  "m.rtc.invite",
  "org.matrix.msc4075.call.notify",
  "m.call.notify",
]);

const MAX_NAME = 100;
const MAX_BODY = 300;

self.addEventListener("push", (event) => event.waitUntil(showPush(event)));
self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil(openClicked(event.notification.data || {}));
});

async function showPush(event) {
  let payload = {};
  try {
    payload = event.data?.json() || {};
  } catch (_) {}
  let shown;
  let known = false;
  // The same event delivered twice shows once, but once for each account in
  // the room: a tap leads to the one it is for.
  const tag =
    typeof payload.event_id === "string"
      ? `${payload.hardline?.account}/${payload.event_id}`
      : undefined;
  try {
    known = await hasAccount(payload.hardline?.account);
    // An account that is signed out here, or has push off: its homeserver
    // was not reached to say so. Nothing of what it still sends is shown.
    if (!known) payload = { hardline: { words: payload.hardline?.words } };
    shown = describePush(payload);
  } catch (_) {
    shown = { title: "Hardline", body: "New message" };
  }
  await self.registration.showNotification(shown.title, {
    body: shown.body,
    icon: "icons/Icon-192.png",
    tag,
    data: {
      account: payload.hardline?.account,
      room: payload.room_id,
      at: Date.now(),
    },
  });
  try {
    const inView = (await hardlinePages()).filter(
      (page) => page.visibilityState === "visible",
    );
    // A page in view closes it again if it shows that very chat. Not showing
    // it at all is no option: see the top.
    for (const page of inView) page.postMessage({ type: "shown" });
    // One that has the account open counts by itself, and may know already
    // that the message was read.
    const account = payload.hardline?.account;
    if (
      known &&
      Number.isInteger(payload.unread) &&
      !(await askPages(account, inView)).page
    ) {
      await setUnread(account, payload.unread);
    }
  } catch (_) {}
}

/** Leaves word for the app that the session of a deleted database goes on. */
async function noteExpired(database) {
  try {
    // Without the cache no account here has ever had push on.
    if (!(await caches.has(PUSH_CACHE))) return;
    const cache = await caches.open(PUSH_CACHE);
    await cache.put(EXPIRED + encodeURIComponent(database), new Response(""));
  } catch (_) {}
}

async function hasAccount(account) {
  if (!account) return false;
  const cache = await caches.open(PUSH_CACHE);
  return !!(await cache.match(ACCOUNT + encodeURIComponent(account)));
}

/** This app's pages: the site may hold others beside or below it. */
async function hardlinePages() {
  const pages = await self.clients.matchAll({
    type: "window",
    includeUncontrolled: true,
  });
  const own = new URL(self.registration.scope).pathname;
  return pages.filter((p) =>
    [own, `${own}index.html`].includes(new URL(p.url).pathname),
  );
}

/**
 * Asks [pages] whether they have [account] open: the one that has, if any
 * says so in time, those that have not, and those that never open a chat (a
 * page with a notice in place of the app). A suspended page says nothing.
 */
function askPages(account, pages) {
  return new Promise((resolve) => {
    const others = [];
    const never = [];
    let open = pages.length;
    const done = (page) => resolve({ page, others, never });
    if (!open) return done();
    setTimeout(done, ANSWER_MS);
    for (const page of pages) {
      const channel = new MessageChannel();
      channel.port1.onmessage = (event) => {
        if (event.data === true) return done(page);
        (event.data === "never" ? never : others).push(page);
        if (--open === 0) done();
      };
      page.postMessage({ type: "has", account }, [channel.port2]);
    }
  });
}

/** What the notification for [payload] says. */
function describePush(payload) {
  const own = payload.hardline || {};
  const words = own.words || {};
  const plain = {
    title: "Hardline",
    body: String(words.message || "New message"),
  };
  // Without a sender the gateway was told to leave the names out.
  const sender = name(payload.sender_display_name) || name(payload.sender);
  if (!own.who || !sender) return plain;

  const room = name(payload.room_name) || name(payload.room_alias);
  const content =
    payload.content && typeof payload.content === "object"
      ? payload.content
      : {};
  if (payload.type === "m.room.member" && payload.membership === "invite") {
    return {
      title: room || sender,
      body: String(words.invited || "{name}").replace("{name}", () => sender),
    };
  }
  let text = plain.body;
  if (RINGS.has(payload.type)) {
    text = String(words.call || text);
  } else if (own.text && payload.type === "m.room.message") {
    text = messageText(content) || text;
  }
  // A direct chat has no name of its own; its title is the person.
  return room && room !== sender
    ? { title: room, body: `${sender}: ${text}` }
    : { title: sender, body: text };
}

function messageText(content) {
  if (typeof content.body !== "string") return "";
  let text = content.body;
  // The quote older clients put in front of a reply.
  if (content["m.relates_to"]?.["m.in_reply_to"] && text.startsWith("> ")) {
    const end = text.indexOf("\n\n");
    if (end >= 0) text = text.slice(end + 2);
  }
  // Spoilers, as Hardline writes them into the plain text; the gateway
  // leaves out the formatted one that would mark them.
  // The marks touch what they hide, unlike an "or" in code.
  text = text.replace(/\|\|(?=\S)[^]*?\S\|\|/g, "▇▇▇");
  // The gateway cuts long texts off, and with them where a spoiler ends.
  if (text.endsWith("…")) text = text.replace(/\|\|[^]*$/, "▇▇▇");
  return clean(text, MAX_BODY, HIDDEN_IN_TEXT);
}

function name(value) {
  return typeof value === "string" ? clean(value, MAX_NAME, HIDDEN) : "";
}

// Control characters, and those that hide or reorder text (as
// display_name.dart has them for the names the app itself shows).
const HIDDEN =
  /[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B-\u200D\u202A-\u202E\u2066-\u2069\uFEFF]/g;
// The same without the joiners U+200C and U+200D: emoji are put together
// with them, and Persian is spelled with them.
const HIDDEN_IN_TEXT =
  /[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B\u202A-\u202E\u2066-\u2069\uFEFF]/g;

/** Without the characters in [hidden], on one line, and not too long. */
function clean(value, max, hidden) {
  const text = value
    .replace(hidden, "")
    .replace(/\s+/g, " ")
    .trim();
  const letters = [...text];
  return letters.length > max ? letters.slice(0, max).join("") + "…" : text;
}

/**
 * Notes what [account] has unread, and shows the sum of all accounts. Under
 * the lock the pages change the entries with (browser_push_web.dart): an
 * account signed out meanwhile must not come back.
 */
function setUnread(account, unread) {
  return self.navigator.locks.request(PUSH_CACHE, () =>
    countUnread(account, unread),
  );
}

async function countUnread(account, unread) {
  if (!(await hasAccount(account))) return;
  const cache = await caches.open(PUSH_CACHE);
  await cache.put(
    ACCOUNT + encodeURIComponent(account),
    new Response(String(unread)),
  );
  let count = 0;
  for (const request of await cache.keys()) {
    if (!request.url.includes(ACCOUNT)) continue;
    const entry = await cache.match(request);
    count += Number(await entry?.text()) || 0;
  }
  if (count > 0) await self.navigator.setAppBadge?.(count);
  else await self.navigator.clearAppBadge?.();
}

async function openClicked({ account, room }) {
  if (account && room) {
    try {
      const cache = await caches.open(PUSH_CACHE);
      await cache.put(
        CLICKED,
        new Response(JSON.stringify({ account, room, at: Date.now() })),
      );
    } catch (_) {}
  }
  let pages = await hardlinePages();
  // An account is open in one tab only, and that one can show the chat. A
  // suspended page does not answer, but may well be the one.
  const answer = await askPages(account, pages);
  pages = pages.filter((p) => !answer.never.includes(p));
  const page =
    answer.page ||
    pages.find((p) => !answer.others.includes(p)) ||
    pages.find((p) => p.focused) ||
    pages[0];
  if (!page) {
    await self.clients.openWindow("./");
    return;
  }
  page.postMessage({ type: "clicked" });
  try {
    await page.focus();
  } catch (_) {}
}
