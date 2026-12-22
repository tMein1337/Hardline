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
  try {
    shown = describePush(payload);
  } catch (_) {
    shown = { title: "Hardline", body: "New message" };
  }
  await self.registration.showNotification(shown.title, {
    body: shown.body,
    icon: "icons/Icon-192.png",
    // The same event delivered twice shows once.
    tag: typeof payload.event_id === "string" ? payload.event_id : undefined,
    data: {
      account: payload.hardline?.account,
      room: payload.room_id,
      at: Date.now(),
    },
  });
  try {
    if (Number.isInteger(payload.unread)) await setBadge(payload.unread);
  } catch (_) {}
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
  if (
    payload.type === "m.call.invite" ||
    payload.type === "org.matrix.msc4075.rtc.notification" ||
    payload.type === "m.rtc.notification"
  ) {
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
  return clean(text, MAX_BODY);
}

function name(value) {
  return typeof value === "string" ? clean(value, MAX_NAME) : "";
}

/**
 * Without characters that hide or reorder text (as display_name.dart does
 * for the names the app itself shows), on one line, and not too long.
 */
function clean(value, max) {
  const text = value
    .replace(
      /[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B-\u200D\u202A-\u202E\u2066-\u2069\uFEFF]/g,
      "",
    )
    .replace(/\s+/g, " ")
    .trim();
  const letters = [...text];
  return letters.length > max ? letters.slice(0, max).join("") + "…" : text;
}

async function setBadge(count) {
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
  const pages = await self.clients.matchAll({
    type: "window",
    includeUncontrolled: true,
  });
  const page = pages.find((p) => p.focused) || pages[0];
  if (!page) {
    await self.clients.openWindow("./");
    return;
  }
  page.postMessage({ type: "clicked" });
  try {
    await page.focus();
  } catch (_) {}
}
