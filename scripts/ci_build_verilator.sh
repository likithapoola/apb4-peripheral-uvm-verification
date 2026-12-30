#!/usr/bin/env bash
# Build the pinned Verilator from source into $1 (default ~/verilator).
# Used by .github/workflows/smoke.yml; the same script was run in a local
# ubuntu:24.04 container to check the workflow steps.
set -euo pipefail
PREFIX=${1:-$HOME/verilator}
TAG=v5.054
SRC=$(mktemp -d)
git clone --quiet --depth 1 --branch "$TAG" https://github.com/verilator/verilator.git "$SRC"
cd "$SRC"
autoconf
./configure --prefix="$PREFIX"
make -j"$(nproc)"
make install
"$PREFIX/bin/verilator" --version
