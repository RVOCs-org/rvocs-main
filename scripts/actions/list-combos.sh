#!/usr/bin/env bash
# action: list-combos - print the build combinations declared by vendor repos.
#
# Vendor repos that implement the dimension plan (scripts/build.sh --list-combos)
# are the single source of truth; this action only aggregates and formats them.
# usage: bash scripts/actions/list-combos.sh [target ...]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

TARGETS="${1:-${TARGETS:-$ALL_TARGETS}}"

FOUND=0
for t in $TARGETS; do
  [ "$t" = rvocs ] && continue
  if ! repo_dir "$t" >/dev/null 2>&1; then
    if [ "$t" = therock ]; then
      echo "$t: repository not present (run ./rvocs.sh --target $t --clone)"
    fi
    continue
  fi
  if target_supports_plan "$t"; then
    FOUND=1
    echo "=== $t ($(repo_label "$t")) ==="
    target_list_combos "$t" || warn "could not list combos for $t"
    echo
  elif [ "$t" = therock ] || [ "$t" = tt-stack ]; then
    echo "$t: vendor repo has no dimension plan (--list-combos not supported yet)"
  fi
done

if [ "$FOUND" = 0 ]; then
  warn "no vendor repository implements --list-combos yet"
fi

echo "Build-host distro: $(host_os_id) (family $(host_os_family)) is auto-detected; pass --distro <id> only to override it."
echo "Select a baseline with --baseline <id> (see --list-baselines); pass --baseline to --list-combos to filter."
