#!/usr/bin/env bash
# Builds catalog-gui-driver (main.rs here) for tests/ab.py and prints its path.
#
# The driver is the desktop app of the very bone that runs the core, so it is
# built from bone3 at the commit `$BONE_BIN --version` names: a git archive of
# it in ~/.cache/catalog-gui-driver/src-<commit>. In that copy, and only there,
# bone-gui's `mod backend;` becomes `pub mod backend;` so the driver can read
# what a frame paints; nothing else changes, and bone3 itself is not touched.
# bone3 is $BONE3, or ../bone3 next to the catalog. A release build, with LTO
# off to build faster.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
catalog=$(cd "$here/../.." && pwd)
bone=${BONE_BIN:-$(command -v bone || true)}
bone3=${BONE3:-$catalog/../bone3}
say() { echo "gui_driver/build.sh: $*" >&2; }
[ -n "$bone" ] && [ -x "$bone" ] || { say "set BONE_BIN to a bone 3 executable"; exit 1; }
rev=$("$bone" --version | sed -n 's/.*(\([0-9a-f]\{7,\}\)).*/\1/p')
[ -n "$rev" ] || { say "no commit in \`$bone --version\`"; exit 1; }
git -C "$bone3" cat-file -e "$rev^{commit}" 2>/dev/null || { say "$bone3 has no commit $rev (set BONE3 to a bone3 checkout)"; exit 1; }
cache=${XDG_CACHE_HOME:-$HOME/.cache}/catalog-gui-driver
src=$cache/src-$rev
if [ ! -e "$src/.ready" ]; then
  rm -rf "$src"
  mkdir -p "$src"
  git -C "$bone3" archive "$rev" | tar -x -C "$src"
  lib=$src/crates/bone-gui/src/lib.rs
  sed -i 's/^mod backend;$/pub mod backend;/' "$lib"
  grep -qx 'pub mod backend;' "$lib" || { say "bone-gui's lib.rs at $rev has no \`mod backend;\` line"; exit 1; }
  touch "$src/.ready"
fi
crate=$src/crates/catalog-gui-driver
mkdir -p "$crate/src"
cmp -s "$here/Cargo.toml" "$crate/Cargo.toml" || cp "$here/Cargo.toml" "$crate/Cargo.toml"
cmp -s "$here/main.rs" "$crate/src/main.rs" || cp "$here/main.rs" "$crate/src/main.rs"
CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
  cargo build --release -p catalog-gui-driver --manifest-path "$src/Cargo.toml" --target-dir "$cache/target" >&2
cp "$cache/target/release/catalog-gui-driver" "$cache/driver-$rev"
echo "$cache/driver-$rev"
