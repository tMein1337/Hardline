#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs before nginx's template step (20-envsubst-on-templates.sh) and checks
# HARDLINE_CONNECT_SRC, which goes verbatim into the CSP's connect-src: only
# sources separated by spaces, nothing that could end the header or add
# another directive. A wrong value stops the container with a message.

set -eu

value="${HARDLINE_CONNECT_SRC:-}"
if [ -z "$value" ]; then
    echo "hardline: HARDLINE_CONNECT_SRC is empty; set it to your homeserver, for example https://matrix.example.org" >&2
    exit 1
fi
case "$value" in
    *[!A-Za-z0-9.:/*\ _-]*)
        echo "hardline: HARDLINE_CONNECT_SRC may only list addresses separated by spaces, such as \"https://matrix.example.org https://example.org\"; got: $value" >&2
        exit 1
        ;;
esac
if [ "$value" = "https:" ]; then
    echo "hardline: HARDLINE_CONNECT_SRC is not set, so the app may connect to any server over HTTPS. Set it to your homeserver to allow only that one (docs/docker.md)." >&2
fi
# Allowed, but wider than the default: any server, or plain HTTP. (No
# globbing while splitting the value: "*" is a source here, not a pattern.)
set -f
for source in $value; do
    case "$(printf '%s' "$source" | tr '[:upper:]' '[:lower:]')" in
        '*' | http: | http://* | ws: | ws://*)
            echo "hardline: HARDLINE_CONNECT_SRC contains \"$source\", which lets the app connect without HTTPS or to any server. Name your homeserver's https:// address instead (docs/docker.md)." >&2
            ;;
    esac
done
set +f

# The HSTS header's value; empty leaves HSTS to the proxy in front.
hsts="${HARDLINE_HSTS-}"
case "$hsts" in
    *[!A-Za-z0-9=\;\ _-]*)
        echo "hardline: HARDLINE_HSTS must be a Strict-Transport-Security value such as \"max-age=31536000\", or empty; got: $hsts" >&2
        exit 1
        ;;
esac
