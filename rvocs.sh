#!/usr/bin/env bash
# RVOCs unified entry point - one command to drive the sibling vendor repositories.
#
# Usage:
#   ./rvocs.sh [action] [--target TARGET] [--arch ARCH] [options] [-- passthrough args]
#
# Actions (mutually exclusive, pick one):
#   --version          print the rvocs-main version; with --target, print that
#                      target's version plus its upstream component pins
#   --list-releases    print published artifacts from RELEASES.list (global, or
#                      filtered by --target); newest first
#   --clone            clone the target vendor repository into the sibling dir
#                      (no target given: clone all of them)
#   --doctor           environment self-check: host conditions, known quirks and
#                      the commands to run next
#   --install          install host dependencies (tt-kmd / tt-smi / hugepages / udev)
#   --prepare          one-shot host prerequisite install (docker, tools,
#                      toolchain, rvocs-kernel kernel patch, device access)
#   --download [tag]   download the newest published artifact for the target from
#                      RELEASES.list; with an explicit tag, pull that image
#   --build            build from source (image or host bundle)
#   --list-targets     print the target/action capability matrix
#   --list-combos      print buildable platform combinations declared by vendor repos:
#                      ARCH/BUILDER/IMAGE_OS/COMBO/SUPPORTED_BASELINES
#   --list-baselines   print software baselines declared by vendor repos
#                      (therock/rocm/torch/triton/vllm versions + arches)
#
# Targets (--target; multiple separated by / or ,):
#   tt-host    host dependencies (tt-kmd / tt-smi / tt-flash / tt-topology / hugepages)
#   tt-stack   TT-Metal + vLLM inference image (aliases: stack)
#   tt         the whole Tenstorrent repository = tt-host + tt-stack; aggregate
#              actions only (doctor / prepare / version / list-releases / clone);
#              --install / --build / --download need the part explicitly
#   therock    ROCm/TheRock + vLLM inference image (aliases: amd, rocm)
#   rvocs      this repository itself (version / doctor only)
#   all        all of the above
#
# Options:
#   --target <t>                target(s); required for install/build (--deploy is not exposed yet)
#   --arch x86|riscv|host       target arch (default host; must match host for install/build/download)
#   --distro <id>               explicit build-environment override (e.g. ubuntu-26.04,
#                               fedora-45). Optional: --build auto-detects the host distro
#                               via /etc/os-release; use this only to override it
#   --baseline <id>             software baseline (e.g. therock-10.0-torch2.12-triton3.8-vllm0.27);
#                               forwarded to vendors that implement the baseline dimension
#                               (currently: therock). Default: vendor DEFAULT_BASELINE
#   --engine vllm               inference engine (default vllm; llamacpp / sglang are
#                               planned and rejected until implemented)
#   --stage <stage>             forwarded to the sub-repo build (e.g. image / prep)
#   --proxy cn|direct|auto      network mode (default auto)
#   --workdir <dir>             work directory (default ./work)
#   --mode deploy|source        prepare scope: deploy (run published images) or
#                               source (also install the build toolchain)
#   --only <layer>              prepare a single layer (base|container|toolchain|
#                               accelerator|device-access)
#   -q, --quiet                 suppress the context banner (also: RVOCS_BANNER=0)
#                               banner is shown by default only for build / prepare /
#                               install; RVOCS_BANNER=1 forces it for any action
#   -h, --help                  show this help
#   -- <args...>                pass through to the sub-repo script
#
# Examples:
#   ./rvocs.sh --version
#   ./rvocs.sh --list-releases
#   ./rvocs.sh --target amd --list-releases
#   ./rvocs.sh --target therock --clone
#   ./rvocs.sh --list-combos
#   ./rvocs.sh --list-baselines
#   ./rvocs.sh --target therock --arch riscv --build   # host distro auto-detected
#   ./rvocs.sh --target therock --arch riscv --baseline therock-10.0-torch2.12-triton3.8-vllm0.27 --build
#   ./rvocs.sh --target therock --arch riscv --distro ubuntu-26.04 --build   # explicit override
#   ./rvocs.sh --target tt --doctor
#   ./rvocs.sh --target tt-host --arch riscv --install
#   ./rvocs.sh --prepare --mode deploy
#   ./rvocs.sh --prepare --mode source
#   ./rvocs.sh --target tt-stack --arch riscv --download
#   ./rvocs.sh --target tt-stack --arch riscv --build
#   ./rvocs.sh --target tt-stack/therock --version
#
# Notes: sub-repos live as sibling directories (../rvocs-hcs-tenstorrent,
#        ../rvocs-hcs-amd). They are NOT fetched automatically: run
#        `./rvocs.sh --clone` (or --target <t> --clone) once, or point at an
#        existing copy with RVOCS_SIBLINGS_DIR / RVOCS_TT_HOST_DIR /
#        RVOCS_TT_STACK_DIR / RVOCS_THEROCK_DIR. This script only translates
#        arguments and chains stages; it never reimplements build logic.
#        Deployment (--deploy) is not exposed yet: start the image with the
#        docker run example in the vendor repository README.
#        See docs/CLI.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
source "$SCRIPT_DIR/scripts/lib/common.sh"

_usage_text() { awk 'NR>1 && /^#/ { sub(/^# ?/,""); print; next } NR>1 { exit }' "$0"; }
usage() { _usage_text; exit 0; }

ACTION=""
TARGETS_RAW=""
ARCH_RAW=""
QUIET=0
EXTRA=()

while [ $# -gt 0 ]; do
  case "$1" in
    --target)        TARGETS_RAW="${2:?--target requires an argument}"; shift 2 ;;
    --arch)          ARCH_RAW="${2:?--arch requires an argument}"; shift 2 ;;
    --distro)        DISTRO="${2:?--distro requires an argument}"; shift 2 ;;
    --baseline)      BASELINE="${2:?--baseline requires an argument}"; shift 2 ;;
    --engine)        RVOCS_ENGINE_RAW="${2:?--engine requires an argument}"; shift 2 ;;
    --stage)         STAGE="${2:?--stage requires an argument}"; shift 2 ;;
    --proxy)         PROXY_MODE="${2:?--proxy requires an argument}"; shift 2 ;;
    --workdir)       WORK_DIR="${2:?--workdir requires an argument}"; shift 2; LOG_DIR="$WORK_DIR/logs" ;;
    --mode)          PREPARE_MODE="${2:?--mode requires an argument}"; shift 2 ;;
    --only)          PREPARE_ONLY="${2:?--only requires an argument}"; shift 2 ;;
    --list-targets)  ACTION=list-targets; shift ;;
    --list-combos)   ACTION=list-combos; shift ;;
    --list-baselines) ACTION=list-baselines; shift ;;
    --list-releases) ACTION=list-releases; shift ;;
    --clone)         ACTION=clone; shift ;;
    --download)
                     [ -n "$ACTION" ] && die "only one action allowed (already --$ACTION, got $1)"
                     ACTION=download; shift
                     # optional positional tag: --download rvocs-vllm-tt-amd64:v0.1.0
                     if [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; then DOWNLOAD_REF="$1"; shift; fi ;;
    --version|--doctor|--install|--prepare|--build)
                     [ -n "$ACTION" ] && die "only one action allowed (already --$ACTION, got $1)"
                     ACTION="${1#--}"; shift ;;
    -q|--quiet)      QUIET=1; shift ;;
    -h|--help)       usage ;;
    --)              shift; EXTRA=("$@"); break ;;
    *)               die "unknown argument: $1 (top-level options only; vendor options go after --, e.g. ./rvocs.sh --target therock --build -- --gpu <id>; see --help)" ;;
  esac
done


# ---------------------------------------------------------------- arch normalization
ARCH=$(normalize_arch "${ARCH_RAW:-${ARCH:-host}}")
arch_ok "$ARCH" || die "unsupported arch: $ARCH (expected x86|riscv|host)"

# ---------------------------------------------------------------- engine
RVOCS_ENGINE=$(printf '%s' "${RVOCS_ENGINE_RAW:-${RVOCS_ENGINE:-vllm}}" | tr '[:upper:]' '[:lower:]')
export RVOCS_ENGINE
if ! engine_supported "$RVOCS_ENGINE"; then
  if engine_planned "$RVOCS_ENGINE"; then
    die "engine '$RVOCS_ENGINE' is on the roadmap but not implemented yet
       supported now: $RVOCS_SUPPORTED_ENGINES
       planned:       $RVOCS_PLANNED_ENGINES"
  fi
  die "unknown engine: $RVOCS_ENGINE (supported: $RVOCS_SUPPORTED_ENGINES; planned: $RVOCS_PLANNED_ENGINES)"
fi

# ---------------------------------------------------------------- target parsing
TARGETS=""
add_target() {
  # normalize_target may expand a group alias to several canonical ids
  # (tt -> "tt-host tt-stack"), so add and dedup word by word.
  local t="$1" norm n
  norm=$(normalize_target "$t") || die "unknown target: $t (choices: $ALL_TARGETS all; see --list-targets)"
  for n in $norm; do
    case " $TARGETS " in *" $n "*) continue ;; esac
    TARGETS="${TARGETS:+$TARGETS }$n"
  done
}

if [ -n "$TARGETS_RAW" ]; then
  case "$TARGETS_RAW" in
    all) for t in $ALL_TARGETS; do add_target "$t"; done ;;
    *)
      for t in $(printf '%s' "$TARGETS_RAW" | tr '/,' '  '); do add_target "$t"; done ;;
  esac
fi
# did the user pick the targets explicitly? doctor uses this to decide between
# "honor the given scope" and "infer the scope from the hardware present"
RVOCS_TARGETS_EXPLICIT="$([ -n "$TARGETS_RAW" ] && echo 1 || echo 0)"

# no action: --arch and --target have been validated above, so invalid
# values get a precise error first; otherwise show usage.
if [ -z "$ACTION" ]; then
  _usage_text >&2
  exit 1
fi

# `tt` (or `tenstorrent`) names the whole vendor repository and only makes sense
# for aggregate actions; --install / --build / --download operate on one part
# and must be told which one.
if [ -n "$TARGETS_RAW" ] && [ "$ACTION" != "" ]; then
  case "$ACTION" in
    install|build|download)
      for _t in $(printf '%s' "$TARGETS_RAW" | tr '/,' '  '); do
        case "$_t" in
          tt|tenstorrent) die "target 'tt' covers the whole Tenstorrent repository and is for aggregate actions only (doctor / prepare / version / list-releases / clone).
       for --$ACTION pick the part explicitly: --target tt-host (host dependencies) or --target tt-stack (image)" ;;
        esac
      done
      ;;
  esac
fi

# read-only / orchestration actions work on all targets by default; actions with
# side effects must name a target explicitly.
case "$ACTION" in
  version)
    [ -n "$TARGETS" ] || TARGETS="rvocs" ;;
  doctor|list-targets|list-combos|list-baselines|list-releases|clone)
    [ -n "$TARGETS" ] || TARGETS="$ALL_TARGETS" ;;
  prepare)
    # cross-target host prep; --target only biases the accelerator layer
    : ;;
  download)
    # an explicit tag needs no target; otherwise require one
    if [ -n "${DOWNLOAD_REF:-}" ] && [ -z "$TARGETS" ]; then TARGETS="registry"; fi
    [ -n "$TARGETS" ] || die "download requires a tag or --target:
       ./rvocs.sh --download rvocs-vllm-tt-amd64:v0.1.0
       ./rvocs.sh --target tt-stack --arch riscv --download" ;;
  *)
    [ -n "$TARGETS" ] || die "$ACTION requires an explicit --target (choices: $ALL_TARGETS all; see --list-targets)
       e.g. ./rvocs.sh --target tt-host --arch x86 --$ACTION" ;;
esac

read -r -a TARGET_ARR <<< "$TARGETS"

# --distro: explicit override of the auto-detected build-environment profile
# (currently therock). Validate against the vendor repository's plan contract.
if [ -n "${DISTRO:-}" ]; then
  case "$ACTION" in
    build|doctor|list-combos|list-baselines|version|download|install) ;;
    *) die "--distro is not supported for --$ACTION" ;;
  esac
  for t in "${TARGET_ARR[@]}"; do
    case "$t" in
      therock|rvocs) ;;
      *)
        if [ "$ACTION" = build ]; then
          die "target $t has no build-environment dimension; --distro is currently supported by: therock"
        fi ;;
    esac
  done
  if target_supports_plan therock 2>/dev/null; then
    if ! target_plan_field therock plan-fp "$ARCH" >/dev/null 2>&1; then
      die "distro '$DISTRO' is not supported by therock for arch $ARCH.
       declared combinations:
$(BASELINE= target_list_combos therock | sed 's/^/         /')"
    fi
  fi
fi

# --baseline: software version set (currently therock). Validated against the
# vendor's own baseline registry; never keep a second table in main.
if [ -n "${BASELINE:-}" ]; then
  case "$ACTION" in
    build|doctor|list-combos|list-baselines|version|download|install) ;;
    *) die "--baseline is not supported for --$ACTION" ;;
  esac
  for t in "${TARGET_ARR[@]}"; do
    case "$t" in
      therock|rvocs) ;;
      *)
        if [ "$ACTION" = build ]; then
          die "target $t has no baseline dimension; --baseline is currently supported by: therock"
        fi ;;
    esac
  done
  if target_supports_plan therock 2>/dev/null; then
    case "$ACTION" in
      list-combos|list-baselines)
        if [ "$(BASELINE= target_list_baselines therock 2>/dev/null | awk -v id="$BASELINE" '$1==id{c++} END{print c+0}')" = 0 ]; then
          die "unknown baseline: $BASELINE
       declared baselines:
$(BASELINE= target_list_baselines therock | sed 's/^/         /')"
        fi ;;
      *)
        if ! target_plan_field therock baseline "$ARCH" >/dev/null 2>&1; then
          die "baseline '$BASELINE' is not supported by therock for arch $ARCH on host $(host_os_id)${DISTRO:+ with --distro $DISTRO}.
       declared baselines:
$(BASELINE= target_list_baselines therock | sed 's/^/         /')"
        fi ;;
    esac
  fi
fi

case "$ACTION" in
  version|doctor|list-targets|list-combos|list-baselines|list-releases|clone) AGGREGATE=1 ;;
  *)                                                           AGGREGATE=0 ;;
esac

# only build actions need the sub-repo entry script in place
case "$ACTION" in
  build) NEEDS_ENTRY=1 ;;
  *)     NEEDS_ENTRY=0 ;;
esac

# --install / --build / --download target the current host only (no cross-arch)
case "$ACTION" in
  install|build|download)
    host_arch=$(normalize_arch host)
    if [ "$ARCH" != "$host_arch" ]; then
      die "unsupported arch for this host: target arch $ARCH ($(arch_short "$ARCH")) but host is $host_arch
       valid --arch choices: x86|riscv|host; the target arch must match the host
       on this host use: --arch $(arch_short "$host_arch") (or --arch host)"
    fi
    ;;
esac

# ---------------------------------------------------------------- pre-flight checks
if [ "$AGGREGATE" = 0 ] && [ "$ACTION" != prepare ] && [ -z "${DOWNLOAD_REF:-}" ]; then
  for t in "${TARGET_ARR[@]}"; do
    assert_action_supported "$t" "$ACTION"
    [ "$t" = rvocs ] || assert_arch_supported "$t" "$ARCH"
  done
fi

mkdir -p "$WORK_DIR" "$LOG_DIR"

# `sudo -E ./rvocs.sh ...` runs the whole tool as root, so work/ and the log
# files are created root-owned and a later unprivileged run dies with
# "tee: ... Permission denied". Hand the writable parts back to the caller, and
# do it again on exit for the logs written during this run.
if [ "$(id -u)" = 0 ] && [ -n "${SUDO_UID:-}" ] && [ "${SUDO_UID}" != 0 ]; then
  SUDO_GID="${SUDO_GID:-$SUDO_UID}"
  chown "$SUDO_UID:$SUDO_GID" "$WORK_DIR" 2>/dev/null || true
  chown -R "$SUDO_UID:$SUDO_GID" "$LOG_DIR" 2>/dev/null || true
  if [ -d "$WORK_DIR/packages" ]; then
    chown -R "$SUDO_UID:$SUDO_GID" "$WORK_DIR/packages" 2>/dev/null || true
  fi
  trap 'chown -R "$SUDO_UID:$SUDO_GID" "$LOG_DIR" 2>/dev/null || true; chown "$SUDO_UID:$SUDO_GID" "$WORK_DIR" 2>/dev/null || true' EXIT
fi

case "$ACTION" in
  # these actions never touch the network (except an explicit download, which
  # talks to the image registry / GitHub Releases, not github.com)
  list-targets|list-combos|list-baselines|version|doctor|download|list-releases) : ;;
  *) resolve_proxy ;;
esac

# action scripts run as separate processes: export the facts they need
export ARCH DISTRO BASELINE PROXY_MODE PROXY STAGE WORK_DIR LOG_DIR SIBLINGS_DIR
export -n TARGETS 2>/dev/null || true
export RVOCS_SIBLINGS_DIR="$SIBLINGS_DIR"
export DOWNLOAD_REF="${DOWNLOAD_REF:-}"
export PREPARE_MODE="${PREPARE_MODE:-}"
export PREPARE_ONLY="${PREPARE_ONLY:-}"
export PREPARE_DRY_RUN="${PREPARE_DRY_RUN:-0}"
export RVOCS_TARGETS_EXPLICIT="${RVOCS_TARGETS_EXPLICIT:-0}"

if [ "$NEEDS_ENTRY" = 1 ] && [ -z "${DOWNLOAD_REF:-}" ]; then
  for t in "${TARGET_ARR[@]}"; do require_entry "$t" >/dev/null; done
  for t in "${TARGET_ARR[@]}"; do check_porting_branch "$t" "$ARCH"; done
  # auto-detect the build host distro; fail before starting when the vendor has
  # no profile/combo for it (unless --distro was given as an explicit override)
  for t in "${TARGET_ARR[@]}"; do target_plan_preflight "$t" "$ARCH"; done
fi

# ---------------------------------------------------------------- plan banner
banner() {
  echo "============================================================"
  echo " RVOCs | orchestration layer ${RVOCS_VERSION}  .  baseline ${RVOCS_BASELINE}"
  echo "============================================================"
  printf '  %-12s: %s\n' "action" "$ACTION"
  printf '  %-12s: %s\n' "targets" "${TARGET_ARR[*]}"
  if [ -n "${DOWNLOAD_REF:-}" ]; then
    printf '  %-12s: %s\n' "image" "${RVOCS_REGISTRY%/}/${DOWNLOAD_REF}"
  fi
  printf '  %-12s: %s\n' "arch" "$ARCH"
  printf '  %-12s: %s\n' "host os" "$(host_os_id) ($(host_os_family))"
  printf '  %-12s: %s\n' "distro" "${DISTRO:-auto}"
  [ -n "${BASELINE:-}" ] && printf '  %-12s: %s\n' "baseline" "$BASELINE"
  if [ -n "${RVOCS_ENGINE_RAW:-}" ]; then
    printf '  %-12s: %s\n' "engine" "$RVOCS_ENGINE"
  fi
  if [ -n "$PROXY" ]; then
    printf '  %-12s: %s (%s)\n' "network" "$PROXY_MODE" \
      "$([ "$PROXY" = 1 ] && echo 'mirrors: gh-proxy + Tsinghua' || echo 'direct')"
  fi
  printf '  %-12s: %s\n' "siblings" "$SIBLINGS_DIR"
  printf '  %-12s: %s\n' "workdir" "$WORK_DIR"
  [ -n "$STAGE" ] && printf '  %-12s: %s\n' "stage" "$STAGE"
  [ ${#EXTRA[@]} -gt 0 ] && printf '  %-12s: %s\n' "passthrough" "${EXTRA[*]}"
  for t in "${TARGET_ARR[@]}"; do
    if [ "$t" = rvocs ] || [ "$t" = registry ]; then continue; fi
    if d=$(repo_dir "$t" 2>/dev/null); then
      _br=$(repo_branch "$t"); _hd=$(repo_head "$t")
      printf '  %-13s: %s (%s @ %s)\n' "$t" "$d" "${_br:-not a git repo}" "${_hd:--}"
    else
      printf '  %-13s: \033[1;33mmissing\033[0m (clone with: ./rvocs.sh --target %s --clone)\n' "$t" "$t"
    fi
  done
  echo "============================================================"
}
# Banner policy: informative/read-only commands (list/version/doctor/clone/download)
# print their own clean output; only long-running state-changing actions show the
# full context banner by default. Override with RVOCS_BANNER=1/0 or -q/--quiet.
_show_banner=0
case "${RVOCS_BANNER:-auto}" in
  1|true|yes|on|full) _show_banner=1 ;;
  0|false|no|off|never) _show_banner=0 ;;
  auto|"")
    case "$ACTION" in
      build|prepare|install) _show_banner=1 ;;
    esac ;;
esac
[ "$QUIET" = 1 ] && _show_banner=0
[ "$_show_banner" = 1 ] && banner

# ---------------------------------------------------------------- execution
print_matrix() {
  {
    printf 'TARGET\tARCH\tACTIONS\n'
    for t in $ALL_TARGETS; do
      printf '%s\t%s\t%s\n' "$t" "$(target_archs "$t")" "$(target_actions "$t")"
    done
  } | render_tsv

  echo
  echo "Targets (--arch accepts the short forms x86|riscv|host):"
  for t in $ALL_TARGETS; do
    printf '  %-13s %s\n' "$t" "$(repo_label "$t")"
  done
  echo "  tt           the whole Tenstorrent repository (tt-host + tt-stack); aggregate actions only"
}

run_aggregate() { # one call with all targets
  local script="$SCRIPT_DIR/scripts/actions/$ACTION.sh" logf="$LOG_DIR/rvocs.log"
  [ -f "$script" ] || die "missing action script: $script"
  if ! : >>"$logf" 2>/dev/null; then
    warn "cannot write $logf; continuing without a log file"
    logf=/dev/null
  fi
  if bash "$script" "$TARGETS" 2>&1 | tee -a "$logf"; then
    return 0
  fi
  die "action failed: $ACTION (log: $logf)"
}

run_per_target() {
  local t="$1" script="$SCRIPT_DIR/scripts/actions/$ACTION.sh" logf="$LOG_DIR/build.log"
  [ -f "$script" ] || die "missing action script: $script"
  if ! : >>"$logf" 2>/dev/null; then
    warn "cannot write $logf; continuing without a log file"
    logf=/dev/null
  fi
  echo
  log "===== $t ($(repo_label "$t")) ====="
  if bash "$script" "$t" "${EXTRA[@]}" 2>&1 | tee -a "$logf"; then
    log "done: $t"
  else
    die "failed: $t --$ACTION (log: $logf)"
  fi
}

case "$ACTION" in
  list-targets) print_matrix ;;
  version|doctor|list-combos|list-baselines|list-releases|clone) run_aggregate ;;
  prepare)
    plog="$LOG_DIR/prepare.log"
    if ! : >>"$plog" 2>/dev/null; then warn "cannot write $plog; continuing without a log file"; plog=/dev/null; fi
    bash "$SCRIPT_DIR/scripts/actions/prepare.sh" "$TARGETS" 2>&1 | tee -a "$plog" || die "action failed: prepare (log: $plog)"
    ;;
  download)
    if [ -n "${DOWNLOAD_REF:-}" ]; then
      echo
      log "===== download ${DOWNLOAD_REF} ====="
      dlog="$LOG_DIR/build.log"
      if ! : >>"$dlog" 2>/dev/null; then
        warn "cannot write $dlog; continuing without a log file"
        dlog=/dev/null
      fi
      if bash "$SCRIPT_DIR/scripts/actions/download.sh" registry "$DOWNLOAD_REF" 2>&1 | tee -a "$dlog"; then
        log "done: $DOWNLOAD_REF"
      else
        die "failed: --download $DOWNLOAD_REF (log: $dlog)"
      fi
      echo
      log "all done. action: download  image: $DOWNLOAD_REF"
    else
      for t in "${TARGET_ARR[@]}"; do run_per_target "$t"; done
      echo
      log "all done. action: $ACTION  targets: ${TARGET_ARR[*]}"
    fi
    ;;
  *)
    for t in "${TARGET_ARR[@]}"; do run_per_target "$t"; done
    echo
    log "all done. action: $ACTION  targets: ${TARGET_ARR[*]}"
    ;;
esac
