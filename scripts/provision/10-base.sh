#!/usr/bin/env bash
# provision layer: base — core CLI tools every path (deploy or source) needs.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

log "layer base: core CLI tools"
prun pkg_install ca-certificates curl git gnupg zstd wget tar sudo python3
ok "base layer done"
