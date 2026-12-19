<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# The web build as a Docker image

The [web build](web.md) also comes as an image:
`ghcr.io/tmein1337/hardline-web`. It is nginx with the app's static files
and the headers from [Serving](web.md#serving), nothing else. Nothing runs on
the server but nginx; the app runs in the browser.

## Quick start

```sh
docker run -d --name hardline-web --restart unless-stopped \
  -p 127.0.0.1:8080:8080 \
  -e HARDLINE_CONNECT_SRC="https://matrix.example.org" \
  ghcr.io/tmein1337/hardline-web:<version>
```

Then point your HTTPS reverse proxy at `127.0.0.1:8080` and open its address.
To try it on the same machine first, open <http://localhost:8080>: browsers
treat `localhost` as secure, any other plain-HTTP address is refused by the
app.

## With Docker Compose and Caddy

Caddy gets and renews the certificate on its own. Both names must point at
the server, and ports 80 and 443 must be reachable.

`compose.yaml`:

```yaml
services:
  hardline-web:
    image: ghcr.io/tmein1337/hardline-web:<version>
    restart: unless-stopped
    environment:
      HARDLINE_CONNECT_SRC: "https://matrix.example.org"

  caddy:
    image: caddy:2
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy-data:/data

volumes:
  caddy-data:
```

`Caddyfile`:

```caddy
hardline.example.org {
	reverse_proxy hardline-web:8080
}
```

The headers come from the image, so the proxy needs none of its own. Any
other proxy (nginx, Traefik, a homeserver's existing one) works the same way:
HTTPS outside, plain HTTP to port 8080 of the container.

## Settings

| Variable | Default | What it does |
|---|---|---|
| `HARDLINE_CONNECT_SRC` | `https:` | The servers the app may connect to, separated by spaces: the `connect-src` of the Content-Security-Policy. The default allows any server over HTTPS. |

Name your homeserver there, so that the page cannot be used against any
other. If your Matrix IDs use another domain than the homeserver
(`@you:example.org` on `matrix.example.org`), list that domain too: the app
looks the homeserver up there. Example:
`"https://matrix.example.org https://example.org"`. The container checks
the value at start: it stops on anything but addresses separated by spaces,
and warns in its log while the default is in use.

The container listens on port **8080** and runs as the unprivileged user
`nginx` (uid 101). It writes only its configuration at start and nginx's
temporary files, inside the container, and needs no volume.

## Tags and updates

- `<version>`, such as `1.0.0-beta.5`: one release, from 1.0.0-beta.5 on.
- `latest`: the newest release that is not a pre-release. There is none yet.

Each image is built for `linux/amd64` and `linux/arm64` by the release's CI
run, from the release tag. To update, set the new version in `compose.yaml`
(with `latest` there, skip that), then:

```sh
docker compose pull && docker compose up -d
```

Without Compose, remove the container and run it again with the new tag.
Open tabs switch to the new version when they are reloaded.

## Building the image yourself

Build the app as under [Building](web.md#building), then, from the
repository:

```sh
docker build --build-context app=build/web -t hardline-web tool/web/docker
```

`--build-context app=` is the folder with the built app; a downloaded and
unpacked `hardline-web` artifact works too. The files of the image are in
[`tool/web/docker/`](../tool/web/docker/): the `Dockerfile` and the nginx
configuration.

## Checking that it works

```sh
curl -I http://127.0.0.1:8080/
```

shows the headers, among them the Content-Security-Policy with your
`HARDLINE_CONNECT_SRC`. If the app shows a notice about a secure connection,
the page did not come over HTTPS. If sign-in fails with a network error while
the homeserver is up, it is most likely missing from `HARDLINE_CONNECT_SRC`;
the browser's console names the address it blocked.

## What the server can do

The same as for any web build: whoever controls the server controls the app.
See [What the server can do](web.md#what-the-server-can-do).
