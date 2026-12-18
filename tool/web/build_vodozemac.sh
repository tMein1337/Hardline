#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds vodozemac (Olm/Megolm) for the browser and puts it in web/pkg/, where
# the web build loads it from. Desktop builds get it as a native library from
# flutter_vodozemac; for the web the package ships nothing and every app builds
# it itself.
#
# Built from the Rust sources inside the resolved flutter_vodozemac package,
# so it is exactly the version pubspec.lock pins, with pub's checksum on it,
# and nothing else is downloaded but the Rust crates (Cargo.lock'd).
#
# Needs: Rust nightly with rust-src and the wasm32-unknown-unknown target,
# wasm-pack, and flutter_rust_bridge_codegen in the version of the
# flutter_rust_bridge package in pubspec.lock. Run after `flutter pub get`.
# See docs/web.md.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/hardline-vodozemac-web"

package_root() {
  python3 - "$root/.dart_tool/package_config.json" "$1" <<'PY'
import json, sys, urllib.parse, os
config = json.load(open(sys.argv[1]))
for package in config["packages"]:
    if package["name"] == sys.argv[2]:
        uri = package["rootUri"]
        if uri.startswith("file://"):
            print(urllib.parse.unquote(uri[len("file://"):]))
        else:
            print(os.path.normpath(os.path.join(os.path.dirname(sys.argv[1]), uri)))
        break
else:
    sys.exit(f"{sys.argv[2]} is not in package_config.json; run flutter pub get")
PY
}

locked_version() {
  awk -v name="$1" '
    $0 == "  " name ":" { found = 1 }
    found && /^    version:/ { gsub(/"/, "", $2); print $2; exit }
  ' "$root/pubspec.lock"
}

plugin="$(package_root flutter_vodozemac)"
bridge="$(locked_version flutter_rust_bridge)"
codegen="$(flutter_rust_bridge_codegen --version | awk '{print $NF}')"
if [ "$codegen" != "$bridge" ]; then
  echo "flutter_rust_bridge_codegen is $codegen, but pubspec.lock has" \
    "flutter_rust_bridge $bridge. Install that one:" >&2
  echo "  cargo install flutter_rust_bridge_codegen --version $bridge --locked" >&2
  exit 1
fi

rm -rf "$work"
mkdir -p "$work"
cp -R "$plugin/rust" "$work/rust"
# The codegen runs inside the Dart package the bindings belong to, which is
# the resolved vodozemac package, and puts web/pkg/ into it.
cp -R "$(package_root vodozemac)" "$work/dart"
chmod -R u+w "$work"
(cd "$work/dart" && dart pub get)

flutter_rust_bridge_codegen build-web \
  --dart-root "$work/dart" \
  --rust-root "$work/rust" \
  --release

rm -rf "$root/web/pkg"
mkdir -p "$root/web/pkg"
cp "$work/dart/web/pkg/vodozemac_bindings_dart.js" \
  "$work/dart/web/pkg/vodozemac_bindings_dart_bg.wasm" \
  "$root/web/pkg/"
echo "vodozemac for the web is in web/pkg/."
