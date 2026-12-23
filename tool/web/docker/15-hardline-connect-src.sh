#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs before nginx's template step (20-envsubst-on-templates.sh) and checks
# HARDLINE_CONNECT_SRC, which goes verbatim into the CSP's connect-src: only
# sources separated by spaces, nothing that could end the header or add
# another directive. Below it the other variables. A wrong value stops the
# container with a message.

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
if [ "$value" = "https: wss:" ] || [ "$value" = "https:" ]; then
    echo "hardline: HARDLINE_CONNECT_SRC is not set, so the app may connect to any server over HTTPS. Set it to your homeserver to allow only that one (docs/docker.md)." >&2
fi
# Allowed, but a source that is not an https:// (or wss://) address may let
# the app connect without encryption: "*", http:, ws:, or a host without a
# scheme, which takes the page's own. (No globbing while splitting the
# value: "*" is a source here, not a pattern.)
set -f
for source in $value; do
    case "$(printf '%s' "$source" | tr '[:upper:]' '[:lower:]')" in
        https: | https://?* | wss: | wss://?*) ;;
        *)
            echo "hardline: HARDLINE_CONNECT_SRC contains \"$source\", which may let the app connect without HTTPS. Write your homeserver as an https:// address instead (docs/docker.md)." >&2
            ;;
    esac
done
set +f

# The HSTS header's value; empty leaves HSTS to the proxy in front.
# Otherwise directives separated by ";": exactly one max-age=<seconds>, and
# includeSubDomains or preload. A value browsers would ignore stops the
# container rather than leave HSTS off unnoticed.
hsts="${HARDLINE_HSTS-}"
hsts_error() {
    echo "hardline: HARDLINE_HSTS must be empty or Strict-Transport-Security directives such as \"max-age=31536000\" or \"max-age=31536000; includeSubDomains\"; got: $hsts" >&2
    exit 1
}
if [ -n "$hsts" ]; then
    case "$hsts" in
        *[!A-Za-z0-9=\;\ -]*) hsts_error ;;
    esac
    # Each directive at most once (RFC 6797), max-age exactly once.
    seen=" "
    rest="$hsts;"
    while [ -n "$rest" ]; do
        directive="${rest%%;*}"
        rest="${rest#*;}"
        # Spaces around a directive are fine, inside one they are not.
        directive="$(printf '%s' "$directive" | sed 's/^ *//; s/ *$//' | tr '[:upper:]' '[:lower:]')"
        case "$directive" in
            '') continue ;;
            *' '*) hsts_error ;;
            max-age=*)
                case "${directive#max-age=}" in
                    '' | *[!0-9]*) hsts_error ;;
                esac
                name=max-age
                ;;
            includesubdomains | preload) name="$directive" ;;
            *) hsts_error ;;
        esac
        case "$seen" in
            *" $name "*) hsts_error ;;
        esac
        seen="$seen$name "
    done
    case "$seen" in
        *" max-age "*) ;;
        *) hsts_error ;;
    esac
fi

# The push gateway and its public key go verbatim into push.json: both or
# none, an https:// address and an unpadded base64url P-256 point (87
# characters, the first one always a B).
gateway="${HARDLINE_PUSH_GATEWAY-}"
key="${HARDLINE_PUSH_KEY-}"
if [ -n "$gateway$key" ]; then
    case "$gateway" in
        *[!A-Za-z0-9.:/_-]*) gateway= ;;
        https://?*) ;;
        *) gateway= ;;
    esac
    if [ -z "$gateway" ]; then
        echo "hardline: HARDLINE_PUSH_GATEWAY must be the https:// address of your push gateway, such as https://push.example.org; got: ${HARDLINE_PUSH_GATEWAY-}" >&2
        exit 1
    fi
    case "$key" in
        *[!A-Za-z0-9_-]*) key= ;;
        B*) [ "${#key}" -eq 87 ] || key= ;;
        *) key= ;;
    esac
    if [ -z "$key" ]; then
        echo "hardline: HARDLINE_PUSH_KEY must be the gateway's public key, 87 characters starting with B (docs/push.md); got: ${HARDLINE_PUSH_KEY-}" >&2
        exit 1
    fi
fi
