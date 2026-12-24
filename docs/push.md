<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Push notifications for the web build

With a push gateway next to your homeserver, the [web build](web.md) notifies
you while it is closed: on an iPhone or iPad (iOS 16.4 or later, only as a web
app from the Home Screen), on Android and in desktop browsers. Without one the
app does not offer it.

A message travels homeserver → gateway → the browser maker's push service
(Apple, Google, Mozilla, Microsoft) → the device. The gateway is
[Sygnal](https://github.com/matrix-org/sygnal), from the makers of Synapse. No
Apple developer account is needed.

## Setting up Sygnal

1. Make a key pair, in an empty folder:

   ```sh
   docker run --rm -v "$PWD":/data -w /data --entrypoint vapid \
     matrixdotorg/sygnal --gen --applicationServerKey
   ```

   It writes `private_key.pem` and prints the public key as
   `Application Server Key`. Keep both: with a new pair, every account has to
   be opened once on each device before it is notified again.

2. Next to the key, write `sygnal.yaml`. The name of the app must be exactly
   this one:

   ```yaml
   http:
     bind_addresses: ["0.0.0.0"]
     port: 5000
   apps:
     com.mein1337.hardline.web:
       type: webpush
       vapid_private_key: /data/private_key.pem
       vapid_contact_email: you@example.org
       # How long a push service keeps a message for a device that is off, in
       # seconds. Sygnal's own default is 15 minutes.
       ttl: 86400
       allowed_endpoints:
         - "*.push.apple.com"
         - "fcm.googleapis.com"
         - "*.push.services.mozilla.com"
         - "*.notify.windows.com"
   log:
     setup:
       version: 1
       handlers:
         stderr: {class: logging.StreamHandler}
       root: {level: INFO, handlers: [stderr]}
   ```

   The push services see the contact address. Apple refuses pushes without a
   valid one.

3. Run it, here with Docker Compose:

   ```yaml
   services:
     sygnal:
       image: matrixdotorg/sygnal
       restart: unless-stopped
       environment:
         SYGNAL_CONF: /data/sygnal.yaml
       volumes:
         - ./:/data:ro
   ```

4. Give it an HTTPS address, here with Caddy:

   ```caddy
   push.example.org {
   	reverse_proxy /_matrix/push/v1/notify sygnal:5000
   }
   ```

   The homeserver must be able to reach that address. If it resolves to a
   private address there, Synapse refuses it until `homeserver.yaml` allows it:

   ```yaml
   ip_range_whitelist: ["192.168.1.10"]
   ```

## Telling Hardline

With the [Docker image](docker.md), set two variables:

```yaml
HARDLINE_PUSH_GATEWAY: "https://push.example.org"
HARDLINE_PUSH_KEY: "<the Application Server Key>"
```

With any other web server, put a file `push.json` next to `index.html`:

```json
{"gateway": "https://push.example.org", "key": "<the Application Server Key>"}
```

Then open Hardline and turn on **Push notifications** under **You ›
Notifications**. `Content-Security-Policy` needs no change: only the
homeserver talks to the gateway.

To give push up again, leave both values empty (`{"gateway": "", "key": ""}`):
Hardline then signs every account off the gateway when it is next opened, and
on again should there be a gateway later. Removing `push.json` is not enough:
the homeserver goes on sending to the gateway it knows.

## What gets through

The homeserver decides by your notification settings, which are the same in
every client.

- **Encrypted rooms:** it cannot read the messages. The notification names the
  room and the sender and says "New message". Mentions, keywords and calls are
  not recognised, so a room set to mentions and keywords sends nothing.
- **Other rooms:** with the text, unless you turn off **Show message text**.
- **Group chats without a name:** Synapse names their members. A homeserver
  that sends no name for them makes the notification look like one from a
  direct chat, with the sender alone.
- Quiet hours and "Do not disturb" do not hold pushes back. Use the device's
  own, such as a Focus.
- A very long message in a script outside Latin can exceed what push services
  take, and is then not announced. The same goes for one-to-one calls in rooms
  without encryption, whose invites carry a lot of technical data.

## Who sees what

The gateway sees the room's name, the sender and, for rooms that are not
encrypted, the text. It encrypts all of it for the device, so the push service
sees only that something arrived, and when. With **Show who wrote** off, the
gateway gets only the ids of the room and the message. **Show message text**
only decides what the device shows; the gateway gets the text all the same.

## When nothing arrives

- `docker compose logs sygnal` shows each request from the homeserver, and
  a warning when a push service refuses one. No request: the homeserver does
  not reach the gateway; its own log says why.
- Opening an account signs it up again, for example after iOS dropped the
  subscription. With several accounts on a device, open each one once, also
  after signing out of one while its homeserver was unreachable.
- A tap that only brings Hardline to the front: something typed there was not
  saved yet. The chat opens once that is done, within two minutes.
- "Stay logged in" must be on. Without it, closing Hardline logs you out.
