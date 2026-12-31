#!/usr/bin/env bash
# ============================================================================
# Shared helpers for the provision layers. Sourced by scripts/provision/*.sh
# AFTER ../lib/common.sh, so log/die/warn/skip/have_cmd/ARCH/PROXY are already
# available. Package management is idempotent and OS-branched (dpkg / rpm).
# ============================================================================
set -euo pipefail

IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
sudo_() { if [ "$IS_ROOT" = 1 ]; then "$@"; else sudo "$@"; fi; }

OS_ID="$( (. /etc/os-release 2>/dev/null && printf '%s' "${ID:-}") || true )"
OS_ID_LIKE="$( (. /etc/os-release 2>/dev/null && printf '%s' "${ID_LIKE:-}") || true )"
OS_VERSION="$( (. /etc/os-release 2>/dev/null && printf '%s' "${VERSION_ID:-}") || true )"
is_debian() { case " $OS_ID $OS_ID_LIKE " in *" debian "*|*" ubuntu "*) return 0 ;; *) return 1 ;; esac; }
is_rhel()   { case " $OS_ID $OS_ID_LIKE " in *" rhel "*|*" fedora "*|*" centos "*|*" rocky "*|*" almalinux "*) return 0 ;; *) return 1 ;; esac; }
is_fedora() { [ "$OS_ID" = fedora ]; }

# ---- package management (idempotent) ---------------------------------------
APT_UPDATED=0
pkg_update() {
  if is_debian; then
    [ "$APT_UPDATED" = 1 ] && return 0
    # a flaky mirror must not abort the whole install: package lists already on
    # disk are usually enough to resolve the package names we ask for.
    sudo_ apt-get update -qq || warn "apt-get update failed; using the existing package lists"
    APT_UPDATED=1
  elif is_rhel; then
    sudo_ dnf makecache -q || true
  fi
}

pkg_installed() { # <pkg> -> 0 when installed
  if is_debian; then
    dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'
  elif is_rhel; then
    rpm -q "$1" >/dev/null 2>&1
  else
    return 1
  fi
}

pkg_install() { # <pkg...> installs only what is missing
  local todo=() p
  for p in "$@"; do pkg_installed "$p" || todo+=("$p"); done
  [ "${#todo[@]}" -eq 0 ] && return 0
  log "installing packages: ${todo[*]}"
  if is_debian; then
    pkg_update
    sudo_ apt-get install -y -qq "${todo[@]}"
  elif is_rhel; then
    sudo_ dnf install -y "${todo[@]}"
  else
    die "unsupported OS for package install (ID=$OS_ID ID_LIKE=$OS_ID_LIKE); see docs/QUIRKS.md"
  fi
}

# ensure a command exists, installing the listed packages when it does not
ensure_cmd() { # <cmd> <pkg...>
  local cmd="$1"; shift
  have_cmd "$cmd" && { skip "$cmd already present"; return 0; }
  pkg_install "$@"
}

# ---- device detection ------------------------------------------------------
amd_present() { [ -e /dev/kfd ] || ls /dev/dri/renderD* >/dev/null 2>&1; }
tt_present()  { [ -e /dev/tenstorrent ]; }

user_in_group() { # <grp> [user]
  local grp="$1" u="${2:-$USER}"
  id -nG "$u" 2>/dev/null | tr ' ' '\n' | grep -qx "$grp"
}

# ---- dry-run (internal escape hatch; the CLI deliberately has no --dry-run) --
PREP_DRY_RUN="${PREP_DRY_RUN:-0}"
prun() {
  if [ "$PREP_DRY_RUN" = 1 ]; then step "would run: $*"; else "$@"; fi
}
