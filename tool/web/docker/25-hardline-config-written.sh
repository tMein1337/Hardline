#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs after nginx's template step (20-envsubst-on-templates.sh). That step
# only logs it when it cannot write conf.d (a read-only container without a
# tmpfs there, another user), and nginx would then serve the base image's
# welcome page without any of Hardline's headers, or an older configuration
# left in a mounted conf.d. This stops the container instead: conf.d must be
# writable, and the file must be Hardline's.

set -eu

if [ ! -w /etc/nginx/conf.d ] \
    || ! grep -q '/srv/hardline' /etc/nginx/conf.d/default.conf 2>/dev/null; then
    echo "hardline: /etc/nginx/conf.d/default.conf was not written. Give the container a writable /etc/nginx/conf.d, for example --tmpfs /etc/nginx/conf.d:uid=101 (docs/docker.md)." >&2
    exit 1
fi
