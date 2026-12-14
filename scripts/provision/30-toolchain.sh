#!/usr/bin/env bash
# provision layer: toolchain — compilers and build tools for source builds.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

log "layer toolchain: compilers + build tools"
prun pkg_install build-essential gfortran cmake ninja-build pkg-config git-lfs python3-venv python3-pip

if [ "$ARCH" = riscv64 ]; then
  # TheRock kpack unpacking needs patchelf; the distro build is usually enough,
  # the fully-patched variant is documented in docs/QUIRKS.md.
  prun pkg_install patchelf || warn "patchelf unavailable; TheRock kpack needs a patched patchelf (docs/QUIRKS.md)"
fi

# TheRock python build helpers (only source image builds need them). Ubuntu is
# PEP 668 "externally managed", so a plain pip install is refused; these are
# small pure-python libs, installed into the user site with the explicit flag.
if have_cmd pip3; then
  if python3 -c 'import CppHeaderParser, msgpack, zstandard' >/dev/null 2>&1; then
    ok "TheRock pip helpers already present"
  elif prun bash -c 'pip3 install --user --quiet --break-system-packages CppHeaderParser msgpack zstandard'; then
    ok "TheRock pip helpers installed into the user site"
  else
    warn "TheRock pip helpers could not be installed (only needed for TheRock source builds)"
  fi
fi
ok "toolchain layer done"
