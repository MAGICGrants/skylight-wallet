#!/usr/bin/env bash
#
# Release tripwire for the Tor library (libtor_ffi_plugin.so).
#
# F-Droid's rebuild can only match the release if the library carries nothing
# from the build machine, so this fails if any APK's library names a
# build-machine path: a home directory or an unmapped cargo home, the SDK, NDK
# or Rust toolchain, a temporary directory or the app's build directory.
#
# Usage: scripts/repro/check-tor-paths.sh <apk>...
set -euo pipefail
export LC_ALL=C
[ $# -gt 0 ] || { echo 'usage: scripts/repro/check-tor-paths.sh <apk>...' >&2; exit 2; }
lib=$(mktemp)
trap 'rm -f "$lib"' EXIT

status=0
for apk in "$@"; do
  entries=$(unzip -Z1 "$apk" 'lib/*/libtor_ffi_plugin.so' 2>/dev/null || true)
  if [ -z "$entries" ]; then
    echo "$apk: no libtor_ffi_plugin.so" >&2
    status=1
    continue
  fi
  for entry in $entries; do
    unzip -p "$apk" "$entry" > "$lib"
    # Only these roots: the library's own constants (/etc, /dev, /proc, /sys)
    # and crates' relative source paths (such as serde's src/private/de.rs)
    # are not of these forms.
    stray=$( (grep -a -o -E '/(root|home|Users|Volumes|tmp|opt/android-sdk|opt/cargo|opt/rustup|private/var|private/tmp)/[!-~]{1,100}' "$lib"
      grep -a -o -E '[!-~]{0,40}\.cargo/registry/[!-~]{1,40}' "$lib") | sort -u || true)
    if [ -n "$stray" ]; then
      echo "$(basename "$apk") $entry: names build-machine paths: $(printf '%s\n' "$stray" | head -n 5)" >&2
      status=1
    fi
  done
done
[ $status -eq 0 ] && echo "Tor library names no build-machine path in: $*"
exit $status
