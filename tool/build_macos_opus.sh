#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Rebuilds the four static libraries ogg_opus_player links on macOS — libogg,
# libopus, opusfile, libopusenc — from Xiph's release tarballs, and puts them
# in place of the prebuilt copies in the resolved package.
#
# Why: the package ships them as LLVM bitcode (built with -flto by Apple clang
# 21), and a linker older than that refuses to read it ("Invalid bitcode
# version"). The CI runners have Xcode 26 (LLVM 17); a Mac with Xcode 27 links
# the shipped copies and does not need this. Built here as ordinary machine
# code, for both architectures, with the same versions and configure options
# the package's own build scripts (darwin/build-lib*.sh) use.
#
# Run after `flutter pub get`, before `flutter build macos`. Every download is
# checked against a pinned SHA-256.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/hardline-opus-build"
min_macos=10.15

plugin="$(python3 - "$root/.dart_tool/package_config.json" <<'PY'
import json, sys, urllib.parse, os
config = json.load(open(sys.argv[1]))
for package in config["packages"]:
    if package["name"] == "ogg_opus_player":
        uri = package["rootUri"]
        if uri.startswith("file://"):
            print(urllib.parse.unquote(uri[len("file://"):]))
        else:
            print(os.path.normpath(os.path.join(os.path.dirname(sys.argv[1]), uri)))
        break
PY
)"
frameworks="$plugin/darwin/ogg_opus_player/Frameworks"
test -d "$frameworks" || { echo "ogg_opus_player not found (run flutter pub get first)" >&2; exit 1; }

# name|version|url|sha256|mirror
#
# The mirror is Ubuntu's archive, which keeps the same files. It has no https;
# the checksum is what vouches for a download.
sources=(
  "libogg|1.3.5|https://github.com/xiph/ogg/releases/download/v1.3.5/libogg-1.3.5.tar.gz|0eb4b4b9420a0f51db142ba3f9c64b333f826532dc0f48c6410ae51f4799b664"
  "opus|1.3.1|https://downloads.xiph.org/releases/opus/opus-1.3.1.tar.gz|65b58e1e25b2a114157014736a3d9dfeaad8d41be1c8179866f144a2fb44ff9d|http://archive.ubuntu.com/ubuntu/pool/main/o/opus/opus_1.3.1.orig.tar.gz"
  "opusfile|0.12|https://github.com/xiph/opusfile/releases/download/v0.12/opusfile-0.12.tar.gz|118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b"
  "libopusenc|0.2.1|https://downloads.xiph.org/releases/opus/libopusenc-0.2.1.tar.gz|8298db61a8d3d63e41c1a80705baa8ce9ff3f50452ea7ec1c19a564fe106cbb9|http://archive.ubuntu.com/ubuntu/pool/universe/libo/libopusenc/libopusenc_0.2.1.orig.tar.gz"
)

rm -rf "$work"
mkdir -p "$work/src"

for entry in "${sources[@]}"; do
  IFS='|' read -r name version url sha mirror <<<"$entry"
  tarball="$work/src/$name-$version.tar.gz"
  fetched=
  for from in "$url" ${mirror:+"$mirror"}; do
    # Without --retry-all-errors, a reset connection is not tried again.
    if curl -fsSL --connect-timeout 20 --retry 3 --retry-all-errors \
      -o "$tarball" "$from" &&
      echo "$sha  $tarball" | shasum -a 256 -c -; then
      fetched=1
      break
    fi
    echo "$name: could not fetch $from" >&2
  done
  test -n "$fetched" || exit 1
done

build() {
  local name="$1" version="$2" arch="$3" prefix="$4"
  shift 4
  local host
  case "$arch" in
    arm64) host=aarch64-apple-darwin ;;
    x86_64) host=x86_64-apple-darwin ;;
  esac
  local dir="$work/build-$arch/$name-$version"
  mkdir -p "$work/build-$arch"
  tar -xzf "$work/src/$name-$version.tar.gz" -C "$work/build-$arch"
  (
    cd "$dir"
    ./configure --host="$host" --prefix="$prefix" \
      --disable-shared --enable-static --with-pic "$@" \
      CFLAGS="-arch $arch -mmacosx-version-min=$min_macos -O2 -I$prefix/include" \
      LDFLAGS="-arch $arch -mmacosx-version-min=$min_macos -L$prefix/lib" \
      PKG_CONFIG_PATH="$prefix/lib/pkgconfig" \
      PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" >/dev/null
    make -j"$(sysctl -n hw.ncpu)" >/dev/null
    make install >/dev/null
  )
}

for arch in arm64 x86_64; do
  prefix="$work/out-$arch"
  echo "Building for $arch"
  build libogg 1.3.5 "$arch" "$prefix"
  build opus 1.3.1 "$arch" "$prefix" --enable-float-approx --disable-extra-programs --disable-doc
  build opusfile 0.12 "$arch" "$prefix" --disable-http --disable-examples --disable-doc
  build libopusenc 0.2.1 "$arch" "$prefix" --disable-examples --disable-doc
done

for lib in ogg opus opusfile opusenc; do
  target="$frameworks/lib$lib.xcframework/macos-arm64_x86_64/lib$lib.a"
  test -f "$target" || { echo "missing $target" >&2; exit 1; }
  chmod u+w "$target"
  lipo -create "$work/out-arm64/lib/lib$lib.a" "$work/out-x86_64/lib/lib$lib.a" -output "$target"
  lipo -info "$target"
done
