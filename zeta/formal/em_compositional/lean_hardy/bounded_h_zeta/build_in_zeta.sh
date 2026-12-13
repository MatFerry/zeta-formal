#!/usr/bin/env bash
# Build bounded H (BoundedH.boundedH) inside a checkout of smmercuri/zeta at tag v1-1e5.
#
#   formal/em_compositional/lean_hardy/bounded_h_zeta/build_in_zeta.sh <zeta-checkout-dir>
#
# If the directory does not exist, it is cloned (tag v1-1e5, Lean/Mathlib v4.35.0). The script
# then writes, inside the checkout:
#   BoundedH/Basic.lean  generated from ../BoundedH.lean (WP2, WP7) with a module header
#   BoundedH/Main.lean   copied from Main.lean here (WP1, WP3-WP6, WP8)
#   BoundedH.lean        the library root
# and appends a `BoundedH` lean_lib to its lakefile.toml once. It fetches the Mathlib cache,
# builds the zero certificates with zeta's own scripts/build.sh --proofs=discard (each batch is
# kernel-checked, then its proof term dropped; about 1.5 h on one M1 core with 8 GB), and builds
# BoundedH. The #guard_msgs blocks in Main.lean make the build fail if boundedH depends on any
# axiom other than propext, Classical.choice and Quot.sound.
#
# Nothing in zeta-formal is written. Run it again to rebuild after editing Main.lean; Lake skips
# what is up to date.
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
[[ $# -eq 1 ]] || { echo "usage: $0 <zeta-checkout-dir>" >&2; exit 2; }
zeta=$1
tag=v1-1e5
if [[ ! -d $zeta ]]; then
    git clone --depth 1 --branch "$tag" https://github.com/smmercuri/zeta.git "$zeta"
fi
cd -- "$zeta"
head=$(git rev-parse HEAD)
want=$(git rev-parse "$tag^{commit}" 2>/dev/null || echo "")
if [[ $head != "$want" ]]; then
    echo "build_in_zeta.sh: $zeta is at $head, not tag $tag" >&2
    exit 2
fi
[[ $(cat lean-toolchain) == leanprover/lean4:v4.35.0 ]] ||
    { echo "build_in_zeta.sh: expected toolchain v4.35.0, found $(cat lean-toolchain)" >&2; exit 2; }

mkdir -p BoundedH
python3 - "$here/../BoundedH.lean" BoundedH/Basic.lean <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
head, body = src.split("open Complex\n", 1)
doc = head[:head.index("import")].strip()
imports = [l for l in head.splitlines() if l.startswith("import ")]
out = ("module\n\n" + "\n".join("public " + l for l in imports) + "\n\n" + doc
       + "\n\n@[expose] public section\n\nopen Complex\n" + body)
open(sys.argv[2], "w", encoding="utf-8").write(out)
PY
cp "$here/Main.lean" BoundedH/Main.lean
printf 'module\n\npublic import BoundedH.Basic\npublic import BoundedH.Main\n' > BoundedH.lean
if ! grep -q '^name = "BoundedH"' lakefile.toml; then
    cat >> lakefile.toml <<'TOML'

# Bounded H (zeta-formal, formal/em_compositional/lean_hardy/BOUNDED_H_SCOPE.md):
# |xi(sigma + t i)| strictly increasing in sigma > 1/2 for |t| <= 32768.
[[lean_lib]]
name = "BoundedH"
globs = ["BoundedH", "BoundedH.+"]
TOML
fi

lake exe cache get
scripts/build.sh --proofs=discard
LEAN_NUM_THREADS=${LEAN_NUM_THREADS:-1} lake build BoundedH
echo "build_in_zeta.sh: BoundedH built in $zeta (zeta $tag, $head)"
