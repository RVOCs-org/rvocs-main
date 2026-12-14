#!/usr/bin/env bash
# action: prepare — one-shot host prerequisite install (docker, tools, toolchain,
#         rvocs-kernel kernel patch, device access). The "fixer" counterpart of
#         --doctor: same facts, but actually installs what is missing.
#
# usage: bash scripts/actions/prepare.sh [targets]
#   driven by env: PREPARE_MODE (deploy|source), PREPARE_ONLY (one layer),
#   PREPARE_DRY_RUN (1 = print plan only, internal escape hatch)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
# shellcheck source=../../config/prereqs.sh
source "$REPO_ROOT/config/prereqs.sh"

TARGETS="${1:-${TARGETS:-}}"
export TARGETS        # layer scripts (esp. accelerator) read the target bias

MODE="${PREPARE_MODE:-$RVOCS_PREPARE_DEFAULT_MODE}"
case "$MODE" in deploy|source) ;; *) die "unknown --mode: $MODE (expected deploy|source)" ;; esac
PREP_DRY_RUN="${PREPARE_DRY_RUN:-0}"
export PREP_DRY_RUN

# ---- layer selection --------------------------------------------------------
if [ -n "${PREPARE_ONLY:-}" ]; then
  LAYERS="$PREPARE_ONLY"
else
  LAYERS="$(prereq_layers_for_mode "$MODE")"
fi

PLAN=()
for L in $LAYERS; do
  script="$SCRIPT_DIR/../provision/$(prereq_layer_script "$L" 2>/dev/null)" || \
    die "unknown prepare layer: $L (choices: $PREREQ_ALL_LAYERS)"
  [ -f "$script" ] || die "missing provision script: $script"
  PLAN+=("$L|$script")
done

echo
echo "============================================================"
printf ' RVOCs prepare  mode=%s  arch=%s%s\n' "$MODE" "$ARCH" "${TARGETS:+  targets=$TARGETS}"
[ "$PREP_DRY_RUN" = 1 ] && printf '   (dry-run: no changes will be made)\n'
echo "============================================================"
for e in "${PLAN[@]}"; do
  L="${e%%|*}"
  printf '  %-14s %s\n' "$L" "$(prereq_layer_label "$L")"
done
echo "============================================================"

for e in "${PLAN[@]}"; do
  L="${e%%|*}"; script="${e#*|}"
  echo
  log "===== prepare layer: $L ($(prereq_layer_label "$L")) ====="
  bash "$script"
done

echo
log "prepare finished. verify with ./rvocs.sh --doctor; reboot if a kernel patch was applied"
