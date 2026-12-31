#!/usr/bin/env bash
# action: list-baselines - print software baselines declared by vendor repos.
#
# Vendor repos that implement the dimension plan (scripts/build.sh --list-baselines)
# are the single source of truth; this action only aggregates and formats them.
# usage: bash scripts/actions/list-baselines.sh [target ...]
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
    target_list_baselines "$t" || warn "could not list baselines for $t"
    echo
  elif [ "$t" = therock ] || [ "$t" = tt-stack ]; then
    echo "$t: vendor repo has no dimension plan (--list-baselines not supported yet)"
  fi
done

if [ "$FOUND" = 0 ]; then
  warn "no vendor repository implements --list-baselines yet"
fi

echo "Baselines are selected with --baseline <id>; --list-combos shows platform x baseline combinations."
