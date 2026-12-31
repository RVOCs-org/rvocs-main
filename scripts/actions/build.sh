#!/usr/bin/env bash
# action: build - build from source (image or host bundle)
#
# Argument translation (rvocs -> sub-repo):
#   --arch x86|riscv       -> --arch x86_64|riscv64
#   --proxy cn|direct|auto -> --proxy unchanged
#   --stage <s>            -> --stage unchanged (sub-repo default when omitted)
#   -- <args...>           -> appended unchanged (e.g. therock --gpu / --jobs / --components)
#
# usage: bash scripts/actions/build.sh <target> [-- passthrough args]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

TARGET="${1:?usage: build.sh <target> [-- args]}"; shift || true
EXTRA=("$@")

dir=$(require_entry "$TARGET")
args=(--arch "$ARCH" --proxy "$PROXY_MODE")
[ -n "$STAGE" ] && args+=(--stage "$STAGE")

# --distro is a target dimension validated against the vendor's own plan. When
# omitted, the vendor auto-detects the build host distro from /etc/os-release.
if [ -n "${DISTRO:-}" ]; then
  case "$TARGET" in
    therock)
      args+=(--distro "$DISTRO")
      if target_supports_plan therock; then
        target_plan_field therock plan-fp "$ARCH" >/dev/null 2>&1 || die "distro '$DISTRO' is not supported by therock for arch $ARCH.
       declared combinations:
$(BASELINE= target_list_combos therock | sed 's/^/         /')"
      fi ;;
    *)
      die "target $TARGET has no build-environment dimension; --distro is currently supported by: therock" ;;
  esac
fi

# --baseline: software version set (validated against the vendor's baseline table)
if [ -n "${BASELINE:-}" ]; then
  case "$TARGET" in
    therock)
      args+=(--baseline "$BASELINE")
      if target_supports_plan therock; then
        target_plan_field therock baseline "$ARCH" >/dev/null 2>&1 || die "baseline '$BASELINE' is not supported by therock for arch $ARCH.
       declared baselines:
$(BASELINE= target_list_baselines therock | sed 's/^/         /')"
      fi ;;
    *)
      die "target $TARGET has no baseline dimension; --baseline is currently supported by: therock" ;;
  esac
fi

case "$TARGET" in
  tt-stack)
    log "building the Tenstorrent stack image from source (tt-metal + vLLM + plugin)"
    case "$ARCH" in
      riscv64)
        log "expected: about 2-4 hours on riscv64 with the bundled SFPI package, +90 min when it has to be built" ;;
      *)
        log "expected: about 5-6 hours for the first x86_64 source build; minutes when the Docker layers are cached" ;;
    esac
    log "output image: $(image_tag_for tt-stack "$ARCH")"
    ;;
  therock)
    # x86_64 is deliver-only: the image is AMD's official ROCm image retagged
    # into our namespace, built outside this repository.
    if [ "$ARCH" = x86_64 ]; then
      die "therock on x86_64 is publish-only (AMD's official ROCm image, retagged):
      use: ./rvocs.sh --target therock --arch x86 --download
      source builds are riscv64-only"
    fi
    if target_supports_plan therock; then
      target_plan_preflight therock "$ARCH"
      _combo=$(target_plan_field therock combo "$ARCH" || true)
      _baseline=$(target_plan_field therock baseline "$ARCH" || true)
      _exec=$(target_plan_field therock build-exec "$ARCH" || true)
      _bimg=""
      [ "${_exec:-host}" = builder ] && _bimg=$(target_plan_field therock builder-image "$ARCH" || true)
      _bvers=$(target_plan_field therock baseline-versions "$ARCH" || true)
      log "build host distro: $(host_os_id) (family $(host_os_family))$([ -n "${DISTRO:-}" ] && echo " [override: $DISTRO]" || echo " [auto-detected]")"
      log "resolved plan: combo=${_combo:-?} baseline=${_baseline:-?} build-exec=${_exec:-host}${_bimg:+ ($_bimg)}"
      [ -n "$_bvers" ] && log "baseline versions: $_bvers"
    fi
    log "building the ROCm/TheRock + Python stack image from source (gpu=$AMDG_GPU_ID)"
    log "expected: about 23 hours on riscv64 (TheRock ~17h + wheels ~5h + image ~50min)"
    log "output image: $(image_tag_for therock "$ARCH")"
    ;;
  tt-host)
    log "building the host dependency bundle (tt-deps, $ARCH)"
    log "artifacts: $(repo_part "$TARGET")/dist/rvocs-tt-deps_<version>_<debarch>.tar.zst and .deb"
    ;;
  *)
    die "build does not support $TARGET. $(target_hint "$TARGET" build)"
    ;;
esac

log "run: (cd $dir && bash $(repo_entry "$TARGET") $(quote_cmd "${args[@]}" "${EXTRA[@]}"))"
run_in "$dir" bash "$(repo_entry "$TARGET")" "${args[@]}" "${EXTRA[@]}"

case "$TARGET" in
  tt-stack|therock)
    log "build finished. start it with the docker run example in the target README (--deploy is not exposed yet)" ;;
  tt-host)
    log "build finished. install with: ./rvocs.sh --target tt-host --arch $ARCH --install" ;;
esac
