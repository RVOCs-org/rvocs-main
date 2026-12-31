#!/usr/bin/env bash
# provision layer: toolchain — compilers and build tools for source builds.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

log "layer toolchain: compilers + build tools"
if is_debian; then
  prun pkg_install build-essential gfortran cmake ninja-build pkg-config git-lfs libffi-dev python3-venv python3-pip
  prun pkg_install meson || warn "meson unavailable (needed by TheRock sysdeps)"
elif is_rhel; then
  prun pkg_install gcc gcc-c++ make gcc-gfortran cmake ninja-build pkgconf-pkg-config git-lfs libffi-devel python3 python3-devel python3-pip
  prun pkg_install meson || warn "meson unavailable (needed by TheRock sysdeps)"
  if is_fedora && [ "${OS_VERSION:-}" = 45 ]; then
    # Fedora 45 source builds use python3.14 and gcc-15 (see rvocs-hcs-amd
    # config/distro/fedora-45.sh): default python3 is 3.15 and GCC 16
    # miscompiles the LLVM 23 optimizer. python3.14 bundles ensurepip/pip, so
    # there is no separate python3.14-pip package (unlike python3.x-pip on
    # older Fedora releases) -- a venv created by python3.14 already ships pip.
    prun pkg_install python3.14 python3.14-devel || warn "python3.14 packages unavailable"
    prun pkg_install gcc15 gcc15-c++ || warn "gcc15 packages unavailable (amd-llvm override needs them)"
  fi
else
  die "unsupported OS for toolchain layer (ID=$OS_ID ID_LIKE=$OS_ID_LIKE)"
fi

if [ "$ARCH" = riscv64 ]; then
  # TheRock kpack unpacking needs patchelf; the distro build is usually enough,
  # the fully-patched variant is documented in docs/QUIRKS.md.
  prun pkg_install patchelf || warn "patchelf unavailable; TheRock kpack needs a patched patchelf (docs/QUIRKS.md)"
fi

# TheRock python build helpers (only source image builds need them). Use the
# interpreter selected by the vendor plan (e.g. python3.14 on Fedora 45, not the
# default python3.15) and only when that interpreter ships pip; otherwise the
# fetch stage installs these modules into the build venv from requirements.txt.
helper_py=""
if type target_plan_field >/dev/null 2>&1 && target_supports_plan therock 2>/dev/null; then
  helper_py="$(target_plan_field therock python-bin "$ARCH" 2>/dev/null || true)"
fi
[ -n "$helper_py" ] || helper_py="$(command -v python3 || true)"
if [ -n "$helper_py" ] && "$helper_py" -m pip --version >/dev/null 2>&1; then
  if "$helper_py" -c 'import CppHeaderParser, msgpack, zstandard' >/dev/null 2>&1; then
    ok "TheRock pip helpers already present ($helper_py)"
  else
    pip_flags=(--user --quiet)
    is_debian && pip_flags+=(--break-system-packages)
    if prun "$helper_py" -m pip install "${pip_flags[@]}" CppHeaderParser msgpack zstandard; then
      if [ "$PREP_DRY_RUN" = 1 ] || "$helper_py" -c 'import CppHeaderParser, msgpack, zstandard' >/dev/null 2>&1; then
        ok "TheRock pip helpers installed into the user site ($helper_py)"
      else
        warn "TheRock pip helpers are still missing after pip install ($helper_py)"
      fi
    else
      warn "TheRock pip helpers could not be installed ($helper_py; only needed for TheRock source builds)"
    fi
  fi
else
  log "TheRock pip helpers: $helper_py has no pip module; the fetch stage installs them into the build venv"
fi
ok "toolchain layer done"
