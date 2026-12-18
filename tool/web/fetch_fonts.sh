#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Puts the fonts Flutter's web engine falls back to (Roboto, and the Noto
# fonts for emoji and every script the app's own font lacks) in
# web/fallback-fonts/, so the web app serves them itself. Left alone, the
# engine fetches them from fonts.gstatic.com, which tells Google who uses the
# app and when. web/flutter_bootstrap.js points the engine here.
#
# The list comes from the engine of the Flutter SDK that builds the app, so it
# always matches what that engine asks for. Only the files are downloaded,
# from where the engine would have fetched them, over HTTPS; files already
# present are kept. Run before `flutter build web`. See docs/web.md.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
flutter_bin="$(command -v flutter)" || {
  echo "flutter is not on PATH" >&2
  exit 1
}
sdk="$(cd "$(dirname "$(readlink -f "$flutter_bin")")/.." && pwd)"
engine="$sdk/bin/cache/flutter_web_sdk/lib/_engine/engine"
if [[ ! -f "$engine/font_fallback_data.dart" ]]; then
  # The web SDK is downloaded on first use.
  (cd "$root" && flutter precache --web >/dev/null)
fi

out="$root/web/fallback-fonts"
list="$(mktemp)"
trap 'rm -f "$list"' EXIT

# Every font the engine knows by path: the Noto list, and Roboto, its default.
# Files the SDK does not have are skipped (|| true): which of them exist
# varies between Flutter versions. The checks below catch a list gone wrong.
sources=(
  "$engine/font_fallback_data.dart"
  "$engine/canvaskit/fonts.dart"
  "$engine/../../_skwasm_impl/skwasm_impl/font_collection.dart"
)
{
  grep -ho "'[a-z0-9]*/v[0-9]*/[A-Za-z0-9._-]*\.\(woff2\|ttf\|otf\)'" \
    "${sources[@]}" 2>/dev/null || true
  # Roboto's path follows the base URL inside an interpolated string.
  grep -ho "}[a-z0-9]*/v[0-9]*/[A-Za-z0-9._-]*\.\(woff2\|ttf\|otf\)'" \
    "${sources[@]}" 2>/dev/null || true
} | tr -d "}'" | sort -u >"$list"

count="$(wc -l <"$list")"
if ! grep -q '^roboto/' "$list" || ((count < 100)); then
  echo "Could not read the font list from $engine ($count files)" >&2
  exit 1
fi

fetch() {
  local path="$1" dest="$out/$1"
  [[ -s "$dest" ]] && return 0
  mkdir -p "$(dirname "$dest")"
  # Only a complete download takes the font's name; anything else is thrown
  # away and fails the run, so a later run fetches it again.
  if curl --fail --silent --show-error --location --retry 3 --proto '=https' \
    --output "$dest.part" "https://fonts.gstatic.com/s/$path"; then
    mv "$dest.part" "$dest"
  else
    rm -f "$dest.part"
    echo "Could not download $path" >&2
    return 1
  fi
}
export -f fetch
export out
xargs -P 8 -I{} bash -c 'fetch "$1"' _ {} <"$list"

# The licence goes with the fonts (SIL OFL 1.1 asks for that): Roboto's, and
# Noto's for the Noto families, from the Google Fonts repository.
for family in roboto notosans; do
  [[ -s "$out/OFL-$family.txt" ]] && continue
  curl --fail --silent --show-error --location --retry 3 --proto '=https' \
    --output "$out/OFL-$family.txt" \
    "https://raw.githubusercontent.com/google/fonts/main/ofl/$family/OFL.txt"
done

echo "$count fonts in web/fallback-fonts ($(du -sh "$out" | cut -f1))"
