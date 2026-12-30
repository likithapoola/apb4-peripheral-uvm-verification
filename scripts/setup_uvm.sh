#!/usr/bin/env bash
# Fetch the pinned Accellera UVM reference implementation (Apache-2.0) into
# third_party/uvm-core. Not vendored: third_party/ is git-ignored.
set -euo pipefail
URL=https://github.com/accellera-official/uvm-core.git
TAG=2020.3.1
COMMIT=78c06547a2a0a29b3dc9dcafae62b75b2ff61544
DEST=third_party/uvm-core
if [ ! -d "$DEST/.git" ]; then
  mkdir -p third_party
  git clone --quiet --depth 1 --branch "$TAG" "$URL" "$DEST"
fi
GOT=$(git -C "$DEST" rev-parse HEAD)
if [ "$GOT" != "$COMMIT" ]; then
  echo "ERROR: $DEST is at $GOT, expected $COMMIT ($TAG)" >&2; exit 1
fi
echo "UVM ready: $DEST @ $TAG ($COMMIT)"
