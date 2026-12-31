#!/usr/bin/env bash
# ============================================================================
# RVOCs shared environment and helpers (sourced by rvocs.sh and scripts/actions/*.sh)
#
# Same conventions as the three sub-repos: path derivation, arch normalization,
# proxy mode, logging helpers. The only addition is cross-repo discovery
# (repo_dir / require_repo / target_supports).
# ============================================================================
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
# shellcheck source=../../config/defaults.sh
source "$REPO_ROOT/config/defaults.sh"
# shellcheck source=../../config/repos.sh
source "$REPO_ROOT/config/repos.sh"

WORK_DIR="${WORK_DIR:-$REPO_ROOT/work}"
LOG_DIR="${LOG_DIR:-$WORK_DIR/logs}"
RELEASES_FILE="${RELEASES_FILE:-$REPO_ROOT/RELEASES.list}"
# sibling root: the parent of rvocs-main by default (flat sibling layout)
SIBLINGS_DIR="${RVOCS_SIBLINGS_DIR:-$(cd "$REPO_ROOT/.." && pwd)}"

ARCH="${ARCH:-$(uname -m)}"
PROXY_MODE="${PROXY_MODE:-$DEFAULT_PROXY_MODE}"
PROXY="${PROXY:-}"          # 1|0, resolved by resolve_proxy
# --dry-run / --yes are gone from the CLI. Keep DRY_RUN fixed at 0 for
# the shared execution wrappers; actions with side effects always run.
DRY_RUN=0
STAGE="${STAGE:-}"
DISTRO="${DISTRO:-}"
BASELINE="${BASELINE:-}"
TARGETS="${TARGETS:-}"
TARGET="${TARGET:-}"

# ---------------------------------------------------------------- logging
log()  { printf '\033[1;32m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
step() { printf '\033[1;36m  ->\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
ok()   { printf '\033[1;32m  [PASS]\033[0m %s\n' "$*"; }
bad()  { printf '\033[1;31m  [FAIL]\033[0m %s\n' "$*"; }
skip() { printf '\033[1;33m  [WARN]\033[0m %s\n' "$*"; }

require_cmd() { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }
have_cmd()    { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------- architecture
# Accept short forms (x86 / riscv) and emit the canonical names the
# sub-repos expect (x86_64 / riscv64).
normalize_arch() {
  case "${1:-}" in
    host|"")                      uname -m ;;
    x86|x86_64|amd64|x64)         echo x86_64 ;;
    riscv|riscv64|rv64|rv64gc)    echo riscv64 ;;
    *)                            echo "$1" ;;
  esac
}

arch_ok() {
  case "$1" in x86_64|riscv64) return 0 ;; *) return 1 ;; esac
}

# ---------------------------------------------------------------- host OS / distro
host_os_release_field() { # <ID|VERSION_ID|ID_LIKE>
  local f="${RVOCS_OS_RELEASE:-/etc/os-release}" key="$1" v=""
  [ -r "$f" ] && v=$(sed -n "s/^${key}=//p" "$f" | head -1 | tr -d '"' | tr -d "'")
  printf '%s' "$v"
}
host_os_id() { # normalized id-version, e.g. ubuntu-26.04 / fedora-45
  local id vid
  id=$(host_os_release_field ID | tr '[:upper:]' '[:lower:]')
  vid=$(host_os_release_field VERSION_ID | tr -cd '0-9.')
  [ -n "$id" ] || id=unknown
  if [ -n "$vid" ]; then printf '%s-%s' "$id" "$vid"; else printf '%s' "$id"; fi
}
host_os_family() { # deb | rpm | unknown  (arg: distro id; default host)
  local id="${1:-$(host_os_id)}"
  case "${id%%-*}" in
    ubuntu|debian|linuxmint|pop)                    echo deb ;;
    fedora|rhel|centos|rocky|almalinux|ol|openruyi) echo rpm ;;
    *)                                              echo unknown ;;
  esac
}
host_os_pretty() {
  local f="${RVOCS_OS_RELEASE:-/etc/os-release}"
  [ -r "$f" ] && sed -n 's/^PRETTY_NAME=//p' "$f" | head -1 | tr -d '"' || uname -s
}

# ---------------------------------------------------------------- vendor plan contract
# A vendor repo that implements the dimension plan exposes read-only queries:
#   scripts/build.sh --show-plan [--arch A] [--distro D] [--baseline B] --print <field>
#   scripts/build.sh --list-combos [--baseline B]
#   scripts/build.sh --list-baselines [--baseline B]
#   scripts/build.sh --describe --format json
target_supports_plan() { # <id>
  local id="$1" dir entry
  dir=$(repo_dir "$id" 2>/dev/null) || return 1
  entry=$(repo_entry "$id")
  [ -f "$dir/$entry" ] && grep -q -- '--show-plan' "$dir/$entry"
}

target_plan_field() { # target_plan_field <id> <field> [arch]
  local id="$1" field="$2" arch="${3:-$ARCH}" dir entry out
  local args
  target_supports_plan "$id" || return 1
  dir=$(repo_dir "$id") || return 1
  entry=$(repo_entry "$id")
  args=(--show-plan --arch "$arch")
  [ -n "${DISTRO:-}" ] && args+=(--distro "$DISTRO")
  [ -n "${BASELINE:-}" ] && args+=(--baseline "$BASELINE")
  args+=(--print "$field")
  out=$( cd "$dir" && bash "$entry" "${args[@]}" 2>/dev/null ) || return 1
  [ -n "$out" ] || return 1
  printf '%s' "$out"
}

target_list_combos() { # <id> -> vendor buildable combos table (raw)
  local id="$1" dir entry
  local args=(--list-combos)
  target_supports_plan "$id" || return 1
  dir=$(repo_dir "$id") || return 1
  entry=$(repo_entry "$id")
  [ -n "${BASELINE:-}" ] && args+=(--baseline "$BASELINE")
  ( cd "$dir" && bash "$entry" "${args[@]}" 2>/dev/null )
}

target_list_baselines() { # <id> -> vendor baseline table (raw)
  local id="$1" dir entry
  local args=(--list-baselines)
  target_supports_plan "$id" || return 1
  dir=$(repo_dir "$id") || return 1
  entry=$(repo_entry "$id")
  [ -n "${BASELINE:-}" ] && args+=(--baseline "$BASELINE")
  ( cd "$dir" && bash "$entry" "${args[@]}" 2>/dev/null )
}

target_plan_available() { # <id> [arch] -> compact resolved plan description
  local id="$1" arch="${2:-$ARCH}" combo baseline tag exec
  combo=$(target_plan_field "$id" combo "$arch" || true)
  [ -n "$combo" ] || return 1
  baseline=$(target_plan_field "$id" baseline "$arch" || true)
  tag=$(target_plan_field "$id" image-tag "$arch" || true)
  exec=$(target_plan_field "$id" build-exec "$arch" || true)
  printf 'combo=%s baseline=%s exec=%s tag=%s' "$combo" "$baseline" "$exec" "$tag"
}

# Fail before build starts when auto host-distro detection (no --distro override)
# finds no vendor plan/profile for the current host.
target_plan_preflight() { # <id> [arch]
  local id="$1" arch="${2:-$ARCH}" host dir
  target_supports_plan "$id" || return 0
  dir=$(repo_dir "$id" 2>/dev/null) || return 0
  host="$(host_os_id)"
  if ! target_plan_field "$id" combo "$arch" >/dev/null 2>&1; then
    if [ -n "${DISTRO:-}" ]; then
      die "distro '$DISTRO' is not supported by $id for arch $arch on host $host.
       declared combinations:
$(BASELINE= target_list_combos "$id" 2>/dev/null | sed 's/^/         /')"
    fi
    die "auto-detected build host distro '$host' has no available profile/combo for $id (arch $arch).
       host os      : $host (package family: $(host_os_family))
       auto-detected: main passes no --distro, so the vendor resolves the host from /etc/os-release
       options:
         - pass --distro <id> to override the build environment (e.g. --distro fedora-45 / ubuntu-26.04)
         - add $(repo_dir "$id")/config/distro/$host.sh (and a matching combo) in the vendor repo
       declared combinations:
$(BASELINE= target_list_combos "$id" 2>/dev/null | sed 's/^/         /')"
  fi
}

# reverse direction: canonical name -> short form (for hint commands, matches --arch)
arch_short() {
  case "$1" in
    x86_64)  echo x86 ;;
    riscv64) echo riscv ;;
    *)       echo "$1" ;;
  esac
}

# Package-install hint for the host family (deb: apt-get, rpm: dnf).
pkg_hint() { # pkg_hint <command> -> install hint
  local cmd="$1" pkg="$1" fam
  fam="$(host_os_family)"
  case "$cmd" in
    gfortran) [ "$fam" = rpm ] && pkg=gcc-gfortran || pkg=gfortran ;;
    gcc-15)   [ "$fam" = rpm ] && pkg=gcc15 || pkg=gcc-15 ;;
    g++-15)   [ "$fam" = rpm ] && pkg=gcc15-c++ || pkg=g++-15 ;;
    ninja)    pkg=ninja-build ;;
  esac
  case "$fam" in
    rpm) echo "dnf install -y $pkg" ;;
    *)   echo "apt-get install -y $pkg" ;;
  esac
}

# Probe the two direct-network dependencies: GitHub (sources) and PyPI (wheels).
# Sets PROBE_FAILED to a readable list; returns non-zero when either is blocked.
probe_direct_network() {
  PROBE_FAILED=""
  curl -fsSI -m 8 https://github.com >/dev/null 2>&1 || PROBE_FAILED="github.com"
  curl -fsSL -m 8 -o /dev/null https://pypi.org/simple/pip/ 2>/dev/null \
    || PROBE_FAILED="${PROBE_FAILED:+$PROBE_FAILED, }pypi.org"
  [ -z "$PROBE_FAILED" ]
}

# ---------------------------------------------------------------- proxy
resolve_proxy() {
  [ -n "$PROXY" ] && return 0
  case "$PROXY_MODE" in
    cn)     PROXY=1 ;;
    direct) PROXY=0 ;;
    auto)
      if probe_direct_network; then
        PROXY=0
      else
        PROXY=1
        warn "direct access failed (${PROBE_FAILED}); enabling mirror mode (gh-proxy + Tsinghua PyPI/Rust)"
      fi ;;
    *) die "unknown --proxy mode: $PROXY_MODE (expected cn|direct|auto)" ;;
  esac
  export PROXY
  if [ "$PROXY" = 1 ]; then
    export PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
    export PIP_EXTRA_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
    export UV_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
    export UV_DEFAULT_INDEX=https://pypi.tuna.tsinghua.edu.cn/simple
    export RUSTUP_DIST_SERVER=https://mirrors.tuna.tsinghua.edu.cn/rustup
    export RUSTUP_UPDATE_ROOT=https://mirrors.tuna.tsinghua.edu.cn/rustup/rustup
  fi
}

gh_url() { # gh_url <https://github.com/...>
  if [ "${PROXY:-0}" = 1 ]; then echo "https://gh-proxy.com/$1"; else echo "$1"; fi
}

# ---------------------------------------------------------------- execution wrappers
run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '  [dry-run] %s\n' "$*"
    return 0
  fi
  "$@"
}

# run a command inside a sub-repo: run_in <dir> <cmd...>
run_in() {
  local dir="$1"; shift
  if [ "$DRY_RUN" = 1 ]; then
    printf '  [dry-run] (cd %s && %s)\n' "$dir" "$*"
    return 0
  fi
  ( cd "$dir" && "$@" )
}

# Table rendering: tab-separated columns aligned by column(1); without column
# (e.g. Git Bash) the raw TSV is printed rather than pretending to align.
render_tsv() { if have_cmd column; then column -t -s "$(printf '\t')"; else cat; fi; }

quote_cmd() { # join an argument vector into a copy-pasteable command line
  local a out=""
  for a in "$@"; do
    case "$a" in
      *[[:space:]]*|*\"*|*\'*) out="$out $(printf '%q' "$a")" ;;
      *)                       out="$out $a" ;;
    esac
  done
  printf '%s' "${out# }"
}

# ---------------------------------------------------------------- sub-repo discovery
repo_env_var() { printf 'RVOCS_%s_DIR' "$(printf '%s' "$1" | tr '[:lower:]-' '[:upper:]_')"; }

# repo_dir <id> -> absolute path; returns 1 when absent
repo_dir() {
  local id="$1" var dir cand
  var=$(repo_env_var "$id")
  dir="${!var:-}"
  if [ -n "$dir" ]; then
    [ -d "$dir" ] || die "$var points to a missing directory: $dir"
    ( cd "$dir" && pwd )
    return 0
  fi
  if [ "$id" = rvocs ]; then printf '%s' "$REPO_ROOT"; return 0; fi
  for cand in $(repo_dirs_for "$id"); do
    if [ -d "$SIBLINGS_DIR/$cand" ]; then
      ( cd "$SIBLINGS_DIR/$cand" && pwd )
      return 0
    fi
  done
  return 1
}
# In cn mode, let git subprocesses go through gh-proxy without touching the
# user's global gitconfig.
run_git() {
  if [ "${PROXY:-0}" = 1 ]; then
    git -c "url.https://gh-proxy.com/https://github.com/.insteadOf=https://github.com/" "$@"
  else
    git "$@"
  fi
}

# Clone a vendor repository explicitly (`--clone`). Nothing clones implicitly,
# so a missing repository produces a clear, actionable error instead of silently
# reaching the network. The clone is built in a temporary directory: an existing
# checkout is never removed, even when the clone fails.
clone_repo() { # clone_repo <id> -> prints the path
  local id="$1" url branch dest
  if dest=$(repo_dir "$id" 2>/dev/null); then
    log "already present: $dest" >&2
    printf '%s' "$dest"
    return 0
  fi
  url=$(repo_url "$id" 2>/dev/null) || return 1
  [ -n "$url" ] || return 1
  branch=$(repo_branch_for "$id" "$ARCH")
  dest="$SIBLINGS_DIR/$(repo_dirs_for "$id" | awk '{print $1}')"

  require_cmd git
  log "cloning $url (branch $branch)" >&2
  mkdir -p "$SIBLINGS_DIR"

  # Sub-repos are single-branch on main; a mirror that still uses master is
  # accepted too: try the configured branch, then the other common name, then let
  # git pick the remote default.
  local try_branches="$branch" b cloned=0 tmp
  for b in main master; do
    case " $try_branches " in
      *" $b "*) ;;
      *) try_branches="$try_branches $b" ;;
    esac
  done
  tmp="$dest.partial.$$"
  for b in $try_branches; do
    rm -rf "$tmp"
    if run_git clone --branch "$b" "$url" "$tmp"; then
      cloned=1
      [ "$b" = "$branch" ] || log "cloned branch $b of $url (configured: $branch)" >&2
      break
    fi
    warn "branch $b not found on $url"
  done
  if [ "$cloned" = 0 ]; then
    rm -rf "$tmp"
    if run_git clone "$url" "$tmp"; then
      cloned=1
      log "cloned the remote default branch of $url" >&2
    fi
  fi
  if [ "$cloned" = 0 ]; then
    warn "clone failed: $url"
    rm -rf "$tmp"
    return 1
  fi
  if [ -e "$dest" ]; then
    rm -rf "$tmp"
    warn "refusing to overwrite an existing directory: $dest"
    return 1
  fi
  if ! mv "$tmp" "$dest"; then
    warn "could not move the clone into place: $dest"
    rm -rf "$tmp"
    return 1
  fi
  printf '%s' "$dest"
}

# require_repo <id> -> directory; never fetches anything
require_repo() {
  local id="$1" dir var
  if dir=$(repo_dir "$id" 2>/dev/null); then printf '%s' "$dir"; return 0; fi
  var=$(repo_env_var "$id")
  die "sub-repo $id not found.
       expected: $SIBLINGS_DIR/$(repo_dirs_for "$id" | awk '{print $1}')
       fetch it: ./rvocs.sh --target $id --clone
       or point at an existing copy: $var=/path/to/repo
       remote:   $(repo_url "$id" 2>/dev/null || echo '(not configured)')"
}

# require_entry <id> -> directory that also contains the build entry point
require_entry() {
  local id="$1" dir entry
  dir=$(require_repo "$id")
  entry=$(repo_entry "$id")
  if [ ! -f "$dir/$entry" ]; then
    die "$id is missing the entry script: $dir/$entry"
  fi
  printf '%s' "$dir"
}

# entry script path of a target (used when invoking the sub-repo build)
entry_for() { # entry_for <id>
  repo_entry "$1"
}

# repo_git <id> <git args...> (empty output when the directory is not a git repo)
repo_git() {
  local id="$1"; shift
  local dir
  dir=$(repo_dir "$id" 2>/dev/null) || return 1
  git -C "$dir" "$@" 2>/dev/null || true
}

repo_branch() { repo_git "$1" rev-parse --abbrev-ref HEAD; }
repo_head()   { repo_git "$1" rev-parse --short HEAD; }
repo_describe() {
  local dir d
  dir=$(repo_dir "$1" 2>/dev/null) || { printf '(repo missing)'; return 0; }
  if ! git -C "$dir" rev-parse HEAD >/dev/null 2>&1; then printf '(no commits)'; return 0; fi
  d=$(git -C "$dir" describe --tags --always 2>/dev/null || true)
  printf '%s' "${d:-(no commits)}"
}
repo_dirty_count() {
  local out
  out=$(repo_git "$1" status --porcelain)
  [ -n "$out" ] && printf '%s' "$out" | wc -l | tr -d ' ' || printf '0'
}

# ---------------------------------------------------------------- validation
assert_arch_supported() { # assert_arch_supported <id> <arch>
  local id="$1" arch="$2" a
  for a in $(target_archs "$id"); do
    [ "$a" = "$arch" ] && return 0
  done
  die "$id does not support arch $arch (supported: $(target_archs "$id"))"
}

assert_action_supported() { # assert_action_supported <id> <action>
  local id="$1" action="$2"
  if target_supports "$id" "$action"; then return 0; fi
  die "$id does not support --$action. $(target_hint "$id" "$action")"
}

# riscv64 source builds need the porting branch; fail early with a fix command
# instead of letting the sub-repo blow up deep inside the build.
check_porting_branch() { # check_porting_branch <id> <arch>
  local id="$1" arch="$2" want branch
  [ "$arch" = riscv64 ] || return 0
  want=$(repo_porting_branch "$id")
  [ -n "$want" ] || return 0
  branch=$(repo_branch "$id")
  [ -n "$branch" ] || return 0
  if [ "$branch" != "$want" ]; then
    die "$id must use branch $want on riscv64 (current: ${branch:-unknown}).
       fix: git -C $(repo_dir "$id") checkout $want && git -C $(repo_dir "$id") submodule update --init"
  fi
}

# ---------------------------------------------------------------- images
image_tag_for() { # image_tag_for <id> [arch]
  local id="$1" arch="${2:-$ARCH}"
  case "$id" in
    tt-stack) tt_image_tag "$arch" ;;
    therock)     amdg_image_tag "$arch" ;;
    *)           return 1 ;;
  esac
}

image_exists() { # image_exists <tag>
  have_cmd docker || return 1
  docker image inspect "$1" >/dev/null 2>&1
}

# ---------------------------------------------------------------- published artifacts
# Pull a published image and keep the short name, so the deploy helper (which
# uses the local name) does not need to know where it came from.
registry_ref() { # registry_ref <name:tag> -> <registry>/<name:tag>
  printf '%s/%s' "${RVOCS_REGISTRY%/}" "$1"
}

# OCI name of this host (amd64 / riscv64)
host_image_arch() {
  case "$(uname -m)" in
    x86_64)        echo amd64 ;;
    riscv64)       echo riscv64 ;;
    *)             uname -m ;;
  esac
}

# architecture encoded in the image name (rvocs-vllm-tt-amd64, ...-r9700-riscv64)
ref_image_arch() { # ref_image_arch <name:tag> -> amd64|riscv64 or empty
  local name="${1%%:*}"
  case "$name" in
    *-amd64)   printf 'amd64' ;;
    *-riscv64) printf 'riscv64' ;;
  esac
}

# Digest of a pulled image: docker records the registry manifest digest in
# RepoDigests (both the classic and the containerd image store do this). Fall
# back to the image ID for images that carry no repo digest.
image_digest_matches() { # <ref> <sha256:...>
  local ref="$1" want="$2" have
  have=$(docker image inspect "$ref" --format '{{range .RepoDigests}}{{println .}}{{end}}' 2>/dev/null \
         | sed -n 's/.*@\(sha256:[0-9a-f]\{64\}\)$/\1/p')
  case "$(printf '%s\n' "$have")" in
    *"$want"*) return 0 ;;
  esac
  have=$(docker image inspect "$ref" --format '{{.Id}}' 2>/dev/null)
  [ "$have" = "$want" ]
}

pull_published() { # pull_published <name:tag> [expected-digest]
  local ref="$1" want_digest="${2:-}" full img_arch host_arch host_short
  full=$(registry_ref "$ref")

  img_arch=$(ref_image_arch "$ref")
  host_arch=$(host_image_arch)
  host_short=$(arch_short "$(normalize_arch host)")

  # cross-arch images are never pulled implicitly: the artifact must match this host
  if [ -n "$img_arch" ]; then
    if [ "$img_arch" != "$host_arch" ]; then
      die "unsupported image arch: $ref targets linux/$img_arch but this host is linux/$host_arch
       cross-arch downloads are not supported; pull an image built for this host:
       ./rvocs.sh --target <target> --arch $host_short --download"
    fi
  fi

  if [ "$DRY_RUN" = 1 ]; then
    printf '  [dry-run] docker pull %s\n' "$full"
    if [ -n "$want_digest" ]; then
      printf '  [dry-run] verify digest %s\n' "$want_digest"
    fi
    if [ "$full" != "$ref" ]; then
      printf '  [dry-run] docker tag %s %s\n' "$full" "$ref"
      printf '  [dry-run] docker rmi %s\n' "$full"
    fi
    return 0
  fi

  require_cmd docker
  log "pulling: $full"
  run docker pull "$full"
  if [ -n "$want_digest" ]; then
    if image_digest_matches "$full" "$want_digest"; then
      log "digest verified: $want_digest"
    else
      die "digest mismatch for $full
       expected: $want_digest
       actual  : $(docker image inspect "$full" --format '{{.Id}}' 2>/dev/null)
       the tag was republished or RELEASES.list is stale; verify before using it"
    fi
  else
    warn "no digest recorded for $ref in $RELEASES_FILE: skipping verification"
  fi
  if [ "$full" != "$ref" ]; then
    run docker tag "$full" "$ref"
    # keep a single reference: drop the registry-prefixed tag so `docker images`
    # does not list the same image twice (the image stays reachable as $ref)
    if run docker rmi "$full" >/dev/null 2>&1; then
      log "tagged locally as: $ref (registry reference removed)"
    else
      warn "could not drop the registry reference $full (harmless; the image is tagged as $ref)"
    fi
  fi
}

# ---------------------------------------------------------------- published releases
# RELEASES.list is the single source of truth for published artifacts. One line
# per artifact:  <target> <version> <artifact> [digest]. Lines are grouped by target and,
# inside each target, by host architecture (comment separators); within a
# (target, architecture) block the newest version comes first, so every
# target/architecture pair can advance independently.
release_rows() { # -> target<TAB>version<TAB>artifact<TAB>digest
  [ -f "$RELEASES_FILE" ] || return 1
  awk 'BEGIN { FS="[[:space:]]+" }
       /^[[:space:]]*#/ || NF == 0 { next }
       NF >= 3 { print $1 "\t" $2 "\t" $3 "\t" $4 }' "$RELEASES_FILE"
}

release_latest_version() { # <target> -> highest version listed for the target
  local t="$1"
  { release_rows || true; } | awk -v t="$t" '$1 == t { print $2 }' \
    | sort -Vr | sed -n '1p'
}

release_latest_artifacts() { # <target> -> artifacts of the highest version
  local t="$1" v
  v=$(release_latest_version "$t")
  [ -n "$v" ] || return 1
  { release_rows || true; } | awk -v t="$t" -v v="$v" '$1 == t && $2 == v { print $3 }'
}

release_arch_matches() { # <artifact> <arch> -> 0 when the artifact targets that arch
  local a="$1" img deb
  img=$(image_arch "$2")
  deb=$(arch_deb "$2")
  case "$a" in
    *_"$deb".deb|*-"$img":*) return 0 ;;
  esac
  return 1
}

release_rows_for_arch() { # <target> <arch> -> version<TAB>artifact<TAB>digest
  local t="$1" arch="$2" ver art dg
  while IFS=$'\t' read -r _ ver art dg; do
    if release_arch_matches "$art" "$arch"; then
      printf '%s\t%s\t%s\n' "$ver" "$art" "$dg"
    fi
  done < <({ release_rows || true; } | awk -v t="$t" '$1 == t')
}

release_latest_for_arch() { # <target> <arch> -> newest version<TAB>artifact<TAB>digest
  release_rows_for_arch "$1" "$2" | sed -n '1p'
}

release_version_for_arch() { # <target> <arch> -> version of that newest artifact
  release_latest_for_arch "$1" "$2" | cut -f1
}

release_artifact_for_arch() { # <target> <arch> -> newest artifact for that arch
  local a
  a=$(release_latest_for_arch "$1" "$2" | cut -f2)
  [ -n "$a" ] || return 1
  printf '%s' "$a"
}

release_digest_for_arch() { # <target> <arch> -> digest of the newest artifact
  release_latest_for_arch "$1" "$2" | cut -f3
}

release_version_of_artifact() { # <target> <artifact> -> version of that exact artifact
  local t="$1" art="$2"
  { release_rows || true; } | awk -v t="$t" -v a="$art" \
    '$1 == t && $3 == a { print $2; exit }'
}

release_digest_of_artifact() { # <artifact> (any target) -> recorded digest, empty if absent
  local art="$1"
  { release_rows || true; } | awk -v a="$art" '$3 == a { print $4; exit }'
}

release_download_url() { # <version> <artifact> -> tt-host .deb download URL
  printf '%s/download/%s/%s' "${RVOCS_TT_HOST_RELEASES_PAGE%/}" "$1" "$2"
}

published_image_for() { # <target> <arch> -> published tag, else the local build name
  local t="$1" arch="$2" ref
  if ref=$(release_artifact_for_arch "$t" "$arch"); then
    printf '%s' "$ref"
  else
    image_tag_for "$t" "$arch"
  fi
}

# newest previously downloaded .deb in the work dir
tt_host_deb_local() { # <debarch>
  ls -1t "$WORK_DIR"/packages/*_"$1".deb 2>/dev/null | head -1 || true
}
