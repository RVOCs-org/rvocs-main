#!/usr/bin/env bash
# ============================================================================
# rvocs-main prerequisite registry for `./rvocs.sh --prepare`.
# Sourced (never executed): maps a scenario (--mode) to the provision layers and
# layer ids to their scripts. Pure definitions, no side effects.
# ============================================================================

# canonical layer list (execution order matters)
# shellcheck disable=SC2034  # consumed cross-file by scripts/actions/prepare.sh
PREREQ_ALL_LAYERS="base container toolchain accelerator device-access"

prereq_layer_script() { # <layer> -> NN-<name>.sh under scripts/provision/
  case "$1" in
    base)          echo "10-base.sh" ;;
    container)     echo "20-container.sh" ;;
    toolchain)     echo "30-toolchain.sh" ;;
    accelerator)   echo "40-accelerator.sh" ;;
    device-access) echo "50-device-access.sh" ;;
    *)             return 1 ;;
  esac
}

prereq_layer_label() { # <layer> -> one-line description
  case "$1" in
    base)          echo "core CLI tools (curl/git/gpg/zstd/...)" ;;
    container)     echo "docker engine + daemon + user group" ;;
    toolchain)     echo "build toolchain (gcc/gfortran/cmake/ninja/...)" ;;
    accelerator)   echo "accelerator host deps (AMD kernel patch / Tenstorrent driver)" ;;
    device-access) echo "device access (render/video groups, hugepages)" ;;
    *)             echo "$1" ;;
  esac
}

# layers a scenario pulls in. source = deploy + the full build toolchain.
prereq_layers_for_mode() { # <deploy|source> -> space-separated layers
  case "${1:-deploy}" in
    source)  echo "base container toolchain accelerator device-access" ;;
    deploy|*) echo "base container accelerator device-access" ;;
  esac
}
