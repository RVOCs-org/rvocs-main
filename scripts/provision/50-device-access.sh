#!/usr/bin/env bash
# provision layer: device-access — user group membership so containers can reach
# the accelerator devices without root.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

log "layer device-access: user groups + device nodes"
local_u="${SUDO_USER:-$USER}"

if amd_present; then
  for g in render video; do
    if getent group "$g" >/dev/null 2>&1; then
      if user_in_group "$g" "$local_u"; then
        ok "user $local_u in group $g"
      else
        log "adding $local_u to group $g"
        prun sudo_ usermod -aG "$g" "$local_u"
        warn "group $g changed: re-login before deploying AMD containers"
      fi
    else
      skip "group $g does not exist"
    fi
  done
fi

if tt_present; then
  note "Tenstorrent devices present; udev + 1G hugepages are provisioned by tt-host --install"
fi

[ "$IS_ROOT" = 1 ] && warn "running as root: group changes are no-ops; containers run as root instead"
ok "device-access layer done"
