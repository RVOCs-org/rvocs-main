#!/usr/bin/env bash
# provision layer: accelerator — host deps for the device stack.
#   AMD (therock / R9700): configure the rvocs-kernel apt channel and install the
#     install-once follow package (the amdgpu/amdkfd P2P fix for riscv64).
#   Tenstorrent (tt-host/tt-stack): delegate to ./rvocs.sh --target tt-host --install.
# Selection: an explicit --target biases the branch; without one, devices are
# auto-detected (both may be provisioned on a mixed host).
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

# rvocs-kernel is consumed as a published apt channel, never cloned or compiled.
provision_kernel_patch() {
  if ! is_debian; then
    skip "rvocs-kernel channel is Debian-family only; $(host_os_id) uses the inbox amdgpu driver for now (no RPM channel published)"
    return 0
  fi
  local keyring=/usr/share/keyrings/rvocs-kernel.gpg
  local list=/etc/apt/sources.list.d/rvocs-kernel.list
  local line="deb [signed-by=$keyring] $RVOCS_KERNEL_BASE_URL $RVOCS_KERNEL_SUITE $RVOCS_KERNEL_COMPONENT"

  have_cmd curl || die "curl missing (run the base layer first: ./rvocs.sh --prepare)"
  have_cmd gpg  || die "gpg missing (run the base layer first: ./rvocs.sh --prepare)"

  # Idempotent source sync: repair when the keyring or the exact source line is
  # missing (also covers a changed RVOCS_KERNEL_BASE_URL, unlike a bare
  # "follow is installed" skip).
  local need_source=0
  [ -f "$keyring" ] || need_source=1
  if [ ! -f "$list" ] || ! grep -Fqx "$line" "$list" 2>/dev/null; then
    need_source=1
  fi
  if [ "$need_source" = 1 ]; then
    log "configuring rvocs-kernel apt source: $RVOCS_KERNEL_BASE_URL"
    prun bash -c "curl -fsSL '$RVOCS_KERNEL_BASE_URL/repo.key' | sudo gpg --batch --yes --dearmor -o '$keyring'"
    prun bash -c "echo '$line' | sudo tee '$list' >/dev/null"
    prun sudo_ apt-get update -o Dir::Etc::sourceparts=/dev/null -o Dir::Etc::sourcelist="$list" -o APT::Get::List-Cleanup=0 -qq
  fi

  if pkg_installed rvocs-kfd-p2p-follow; then
    ok "rvocs-kfd-p2p-follow already installed"
  else
    prun sudo_ apt-get install -y rvocs-kfd-p2p-follow
  fi

  # pull the module package for the running kernel right away (best effort);
  # the follow hook covers the other installed / ABI-changed kernels on the next
  # apt transaction.
  local mpkg
  mpkg="rvocs-kfd-p2p-modules-$(uname -r)"
  if pkg_installed "$mpkg"; then
    ok "$mpkg already installed"
  elif prun sudo_ apt-get install -y "$mpkg"; then
    ok "module package $mpkg installed"
    warn "reboot required to load the patched amdgpu (never modprobe -r amdgpu on this platform)"
  else
    warn "no prebuilt module for $(uname -r); the follow hook will retry on the next apt transaction"
  fi
}

WANT_AMD=0; WANT_TT=0
case " ${TARGETS:-} " in
  *" therock "*) WANT_AMD=1 ;;
esac
case " ${TARGETS:-} " in
  *" tt-host "*|*" tt-stack "*) WANT_TT=1 ;;
esac
if [ "$WANT_AMD" = 0 ] && [ "$WANT_TT" = 0 ]; then
  amd_present && WANT_AMD=1
  tt_present  && WANT_TT=1
fi

if [ "$WANT_AMD" = 0 ] && [ "$WANT_TT" = 0 ]; then
  skip "no accelerator device detected and no --target given; skipping accelerator layer"
  exit 0
fi

if [ "$WANT_AMD" = 1 ]; then
  log "accelerator (AMD): rvocs-kernel kernel patch"
  if [ "$ARCH" != riscv64 ]; then
    skip "rvocs-kernel patch targets riscv64; $ARCH uses the inbox driver, skipping"
  elif ! amd_present; then
    skip "no AMD device (/dev/kfd or /dev/dri/renderD*); skipping kernel patch"
  else
    provision_kernel_patch
  fi
fi

if [ "$WANT_TT" = 1 ]; then
  log "accelerator (Tenstorrent): delegate to tt-host --install"
  prun bash "$REPO_ROOT/scripts/actions/install.sh" tt-host
fi

ok "accelerator layer done"
