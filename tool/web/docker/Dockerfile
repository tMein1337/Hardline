# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# The web build in nginx: static files, served on port 8080 as an unprivileged
# user, with the headers from docs/web.md. HTTPS comes from a reverse proxy in
# front of it. See "Docker" in docs/web.md.
#
# The app itself is not built here but passed in as the build context `app`,
# the output of `flutter build web --release`:
#
#   docker build --build-context app=build/web -t hardline-web tool/web/docker
#
# No RUN step, so the image builds for every platform the base image has
# without emulation.
#
# The slim variant: nginx, envsubst and busybox, about 20 packages. The full
# one adds curl, apk, image and XSLT libraries and modules nothing here uses,
# each of them one more thing to patch.

FROM nginxinc/nginx-unprivileged:1.31-alpine-slim@sha256:a8cb0f33d51fa107c96fd2bd3a71aaf564ec131e9d2bdf8700944f0ed8b170d7

LABEL org.opencontainers.image.title="Hardline (web)" \
      org.opencontainers.image.description="Hardline, a Matrix client, as a web app" \
      org.opencontainers.image.source="https://github.com/tMein1337/Hardline" \
      org.opencontainers.image.licenses="AGPL-3.0-or-later"

# The servers the app may connect to, for the Content-Security-Policy's
# connect-src: your homeserver, for example "https://matrix.example.org".
# The default allows any server over HTTPS.
# The default allows any server: https: for the homeserver, wss: for the
# LiveKit server of a call (a CSP's https: does not cover wss://).
ENV HARDLINE_CONNECT_SRC="https: wss:"

# The Strict-Transport-Security header. Empty sends none, for a proxy that
# sets its own.
ENV HARDLINE_HSTS="max-age=31536000"

# The push gateway (Sygnal) and its public key, for notifications while the
# app is closed. Empty: none, and the app does not offer them (docs/push.md).
ENV HARDLINE_PUSH_GATEWAY="" \
    HARDLINE_PUSH_KEY=""

# nginx's entrypoint runs the check of the variables, then fills them in and
# writes conf.d/default.conf.
COPY --chmod=755 15-hardline-connect-src.sh 25-hardline-config-written.sh /docker-entrypoint.d/
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=app . /srv/hardline/

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s \
  CMD wget -q --spider http://127.0.0.1:8080/ || exit 1
