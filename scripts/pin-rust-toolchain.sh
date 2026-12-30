#!/usr/bin/env bash
#
# Pin cargokit's Rust toolchain for reproducible Rust-plugin builds
# (wallet_monero_oxide and wallet_openalias).
#
# cargokit hardcodes the toolchain to "stable" and runs `rustup run stable cargo ...`
# — a MOVING channel, so the plugin would be built with whatever stable is latest at
# build time (non-reproducible across time). The explicit `rustup run` also overrides
# both RUSTUP_TOOLCHAIN and the plugin's rust-toolchain.toml, so those pins don't take.
# cargokit's config only allows the channel enum (stable/beta/nightly), not an exact
# version — so we patch the default in the package instead.
#
# wallet_monero_oxide (the Monero wallet library) and wallet_openalias are git
# dependencies from wallet-core, each with its own cargokit copy in PUB_CACHE;
# every copy found is patched. Both crates then build with this toolchain, not
# the one in their own rust/rust-toolchain.toml, so it must be at least the
# rust-version in wallet_monero_oxide's Cargo.toml. We still scan the in-repo
# plugins/ dir for any local path plugin, though there are none today.
# tor_ffi_plugin no longer uses cargokit (since cypherstack/tor native-0.2.0):
# its native-assets build hook builds with the toolchain pinned in the
# package's own rust/rust-toolchain.toml and `cargo --locked`, and rustup
# downloads that toolchain on first use.
#
# Run AFTER `flutter pub get` (so both packages are in PUB_CACHE) and BEFORE the
# flutter build. Idempotent, and replaces an earlier pin. Fails if it pinned
# nothing: the build would go ahead on `stable`. Runs on Linux, macOS and
# Windows (Git Bash).
#
set -euo pipefail

CACHE="${PUB_CACHE:-$HOME/.pub-cache}"
if command -v cygpath > /dev/null; then CACHE="$(cygpath -u "$CACHE")"; fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Single source of truth: rust-toolchain.toml (arg still overrides, for ad-hoc use).
TOOLCHAIN="${1:-$(sed -n 's/^[[:space:]]*channel[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/rust-toolchain.toml" | head -1)}"

[ -n "$TOOLCHAIN" ] || { echo "pin-rust-toolchain: no channel in $ROOT/rust-toolchain.toml" >&2; exit 1; }

# GNU and BSD (macOS) sed disagree on a bare `-i`; a suffix joined to it is the
# same on both.
edit() { sed -i.bak "$1" "$2" && rm -f "$2.bak"; }

n=0
locked=0
while IFS= read -r f; do
  if ! grep -q "toolchain\.name ?? '$TOOLCHAIN'" "$f"; then
    edit "s/\(toolchain\.name ?? \)'[^']*'/\1'$TOOLCHAIN'/" "$f"
  fi
  if grep -q "toolchain\.name ?? '$TOOLCHAIN'" "$f"; then n=$((n + 1)); fi
  # Force cargo to honor each plugin's committed Cargo.lock — fail rather than
  # resolve new dependency versions at build time. Idempotent.
  if ! grep -q "'--locked'" "$f"; then
    edit "s/\.\.\.extraArgs,/...extraArgs, '--locked',/" "$f"
  fi
  if grep -q "\.\.\.extraArgs, '--locked'," "$f"; then locked=$((locked + 1)); fi
done < <(find "$CACHE" "$ROOT/plugins" -path '*/cargokit/build_tool/lib/src/builder.dart' 2>/dev/null | sort -u)

echo "pin-rust-toolchain: cargokit builds with $TOOLCHAIN in $n file(s) and --locked in $locked file(s) (PUB_CACHE=$CACHE, repo=$ROOT)"
if [ "$n" -eq 0 ] || [ "$locked" -eq 0 ]; then
  echo "pin-rust-toolchain: no cargokit builder.dart pinned; check PUB_CACHE, and that builder.dart still has the strings this edits" >&2
  exit 1
fi
