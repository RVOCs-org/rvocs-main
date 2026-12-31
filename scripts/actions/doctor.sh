#!/usr/bin/env bash
# action: doctor - environment self-check (the first step of Quickstart), known-quirk
#         detection, and the commands to run next
#
# Why check first: on RISC-V with heterogeneous accelerators, most failures are not in
# application code but in host semantics (glibc symbol versions, vendor rustc triples,
# hugepages, IOMMU, drivers). This script checks those preconditions once, reports them,
# and never modifies the system.
#
# usage: bash scripts/actions/doctor.sh [target ...]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

TARGETS="${1:-${TARGETS:-$ALL_TARGETS}}"
N_PASS=0; N_WARN=0; N_FAIL=0; N_FAIL_SOFT=0

pass() { N_PASS=$((N_PASS+1)); printf '  \033[1;32m[PASS]\033[0m %-26s %s\n' "$1" "$2"; }
note() { N_WARN=$((N_WARN+1)); printf '  \033[1;33m[WARN]\033[0m %-26s %s\n' "$1" "$2"; }
fail() { N_FAIL=$((N_FAIL+1)); printf '  \033[1;31m[FAIL]\033[0m %-26s %s\n' "$1" "$2"; }
# softfail: still reported as FAIL, but does not make doctor exit non-zero. Used
# when the problem blocks only one of the optional device stacks.
softfail() { N_FAIL_SOFT=$((N_FAIL_SOFT+1)); printf '  \033[1;31m[FAIL]\033[0m %-26s %s\n' "$1" "$2"; }
info() { printf '  \033[1;34m[INFO]\033[0m %-26s %s\n' "$1" "$2"; }

ver_ge() { # ver_ge <actual> <min>
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V 2>/dev/null | head -n1)" = "$2" ]
}

# kernel_ge <actual> <min>: dpkg version rules when available (7.0.0-38-generic
# vs 7.0.0-31-generic compares the revision numerically), sort -V otherwise
kernel_ge() {
  if have_cmd dpkg && dpkg --compare-versions "$1" ge "$2" 2>/dev/null; then
    return 0
  fi
  ver_ge "$1" "$2"
}

os_pretty_name() {
  ( . /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-unknown}" ) || uname -s
}

printf '\n\033[1mQuickstart environment check\033[0m  arch=%s  os=%s\n' "$ARCH" "$( (. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}") || uname -s)"

# ---------------------------------------------------------------- accelerator scope
# One accelerator family per host. An explicit --target scopes every check to
# that stack; a bare --doctor (which defaults to all targets) infers the scope
# from the hardware present, so an AMD host is not shown Tenstorrent items and
# vice versa. --target all is the escape hatch that checks everything.
tt_card=0; amd_card=0
have_cmd lspci && lspci 2>/dev/null | grep -qi tenstorrent && tt_card=1
if [ -e /dev/kfd ] || ls /dev/dri/renderD* >/dev/null 2>&1 \
   || { have_cmd lspci && lspci 2>/dev/null | grep -qiE 'vga.*(amd/ati|advanced micro)'; }; then
  amd_card=1
fi

TT_SCOPE=0; AMD_SCOPE=0
for t in $TARGETS; do
  case "$t" in
    tt-host|tt-stack) TT_SCOPE=1 ;;
    therock)          AMD_SCOPE=1 ;;
  esac
done
if [ "${RVOCS_TARGETS_EXPLICIT:-0}" != 1 ] && [ "$TT_SCOPE" = 1 ] && [ "$AMD_SCOPE" = 1 ]; then
  # bare run: infer from the hardware instead of checking both stacks
  TT_SCOPE="$tt_card"; AMD_SCOPE="$amd_card"
fi

if [ "${RVOCS_TARGETS_EXPLICIT:-0}" = 1 ]; then
  CHECK_TARGETS="$TARGETS"
else
  CHECK_TARGETS=""
  [ "$TT_SCOPE" = 1 ] && CHECK_TARGETS="tt-host tt-stack"
  [ "$AMD_SCOPE" = 1 ] && CHECK_TARGETS="${CHECK_TARGETS:+$CHECK_TARGETS }therock"
  [ -z "$CHECK_TARGETS" ] && CHECK_TARGETS="$TARGETS"
fi

scope_txt=""
[ "$TT_SCOPE" = 1 ] && scope_txt="${scope_txt:+$scope_txt }tenstorrent"
[ "$AMD_SCOPE" = 1 ] && scope_txt="${scope_txt:+$scope_txt }amd"
if [ "${RVOCS_TARGETS_EXPLICIT:-0}" = 1 ]; then
  info "accelerator scope" "${scope_txt:-common only} (explicit --target; --target all checks everything)"
else
  info "accelerator scope" "${scope_txt:-common only} (inferred from the hardware; --target <t> overrides, --target all checks everything)"
fi

# ---------------------------------------------------------------- 1. platform
echo
echo "[1/6] Platform and OS"
host_arch=$(uname -m)
info "host arch" "$host_arch"

case "$host_arch" in
  riscv64|x86_64) pass "arch supported" "$host_arch" ;;
  *) fail "arch supported" "untested arch $host_arch (verified: riscv64 / x86_64)" ;;
esac

if [ "$ARCH" != "$host_arch" ]; then
  note "cross build" "target is $ARCH but host is $host_arch: cross-arch builds are not supported (run on a matching host)"
else
  pass "target=host" "$ARCH"
fi

os_name=$(os_pretty_name)
kernel=$(uname -r)
info "os" "$os_name"
info "build host distro" "$(host_os_id) (package family: $(host_os_family))"
[ -n "${DISTRO:-}" ] && info "target distro" "$DISTRO (explicit override)"
[ -n "${BASELINE:-}" ] && info "target baseline" "$BASELINE"
info "kernel" "$kernel"

# amdgpu on riscv64 is broken before 7.0.0-31-generic: too old a kernel makes the
# AMD stack unusable, so this is a blocking FAIL rather than a warning.
if [ "$ARCH" = riscv64 ] && [ "$AMD_SCOPE" = 1 ]; then
  min_kernel="${RVOCS_MIN_KERNEL_RISCV64:-7.0.0-31-generic}"
  if kernel_ge "$kernel" "$min_kernel"; then
    pass "kernel (amdgpu)" "$kernel >= $min_kernel"
  else
    softfail "kernel (amdgpu)" "$kernel < $min_kernel: the amdgpu driver in older kernels is broken on riscv64 (affects --target therock only; does not block other targets)"
    cat <<EOF
       upgrade the kernel, then reboot:
         sudo apt-get update
         sudo apt-get install -y linux-generic linux-headers-generic
         sudo reboot
       after the reboot:
         uname -r && ./rvocs.sh --doctor
       (tt-kmd is rebuilt by DKMS on boot; if it is missing afterwards, re-run
        ./rvocs.sh --target tt-host --arch riscv --install)
EOF
  fi
fi

glibc=$(ldd --version 2>/dev/null | head -n1 | grep -oE '[0-9]+\.[0-9]+' | head -n1 || true)
glibc=${glibc:-0.0}
if [ "$ARCH" = riscv64 ] && [ "$TT_SCOPE" = 1 ]; then
  if ver_ge "$glibc" "2.38"; then
    pass "glibc (SFPI prebuilt)" "$glibc >= 2.38"
  else
    fail "glibc (SFPI prebuilt)" "$glibc < 2.38: the bundled sfpi_7.78.0 package is unusable, falling back to an in-container source build (+90 min)"
  fi
  if ver_ge "$glibc" "2.41"; then
    pass "glibc (tt-deps abi3)" "$glibc >= 2.41"
  else
    note "glibc (tt-deps abi3)" "$glibc < 2.41: the pyluwen abi3 wheel may be unusable, tt-host will build from source"
  fi
else
  pass "glibc" "$glibc"
fi

# ---------------------------------------------------------------- 2. toolchain
echo
echo "[2/6] Base toolchain"
for c in git curl tar; do
  if have_cmd "$c"; then pass "$c" "$($c --version 2>/dev/null | head -n1)"; else fail "$c" "missing (install: $(pkg_hint "$c"))"; fi
done

if have_cmd docker; then
  pass "docker CLI" "$(docker --version 2>/dev/null)"
  if docker info >/dev/null 2>&1; then pass "docker daemon" "reachable"; else note "docker daemon" "unreachable (add the user to the docker group, or check the rootless setup)"; fi
  if docker buildx version >/dev/null 2>&1; then pass "docker buildx" "$(docker buildx version 2>/dev/null | awk '{print $2}')"; else note "docker buildx" "missing: image builds need BuildKit/buildx"; fi
  if curl -fsSI -m 5 https://registry-1.docker.io/v2/ >/dev/null 2>&1; then
    pass "docker registry" "Docker Hub reachable"
  elif [ -f /etc/docker/daemon.json ] && grep -q '"registry-mirrors"' /etc/docker/daemon.json 2>/dev/null; then
    pass "docker registry" "Docker Hub unreachable; registry mirrors configured"
  else
    note "docker registry" "Docker Hub unreachable and no registry-mirrors in /etc/docker/daemon.json: docker pull ubuntu:... fails (run ./rvocs.sh --prepare)"
  fi
else
  note "docker" "not installed: both device-stack images need docker to build and deploy"
fi

have_cmd sudo && pass "sudo" "available" || note "sudo" "not installed: --install needs sudo"
if [ "$AMD_SCOPE" = 1 ]; then
  have_cmd git-lfs && pass "git-lfs" "available" || note "git-lfs" "not installed: some TheRock components ship large files over LFS"
fi

if [ "$ARCH" = riscv64 ]; then
  if [ "$TT_SCOPE" = 1 ]; then
    # quirk: a vendor-customized rustc host triple (e.g. riscv64a23-unknown-linux-gnu)
    # makes target-lexicon 0.12 fail, so pyluwen / maturin builds panic
    if have_cmd rustc; then
      rt=$(rustc -vV 2>/dev/null | awk '/^host:/{print $2}')
      case "$rt" in
        riscv64gc-unknown-linux-gnu|x86_64-unknown-linux-gnu) pass "rustc host" "$rt" ;;
        *) info "rustc host quirk" "vendor triple $rt: abi3 wheel builds panic (Invalid target name); put the rustup toolchain first in PATH" ;;
      esac
      have_cmd rustup && pass "rustup" "$(rustup --version 2>/dev/null | head -n1)" || info "rustup" "not installed: only the tt-host abi3 wheels need it (rustup gives the official riscv64gc toolchain)"
    else
      info "rustc" "not installed: only needed for tt-host's pyluwen/abi3 wheel builds"
    fi
  fi
  if [ "$AMD_SCOPE" = 1 ]; then
    have_cmd gfortran && pass "gfortran" "$(gfortran --version | head -n1)" || note "gfortran" "missing: needed for TheRock source builds (install: $(pkg_hint gfortran))"
    have_cmd patchelf && pass "patchelf" "$(patchelf --version 2>/dev/null)" || note "patchelf" "missing: TheRock kpack unpacking needs a patched patchelf (see docs/QUIRKS.md)"
    # Profile-selected source toolchain (query the vendor's resolved plan so this
    # check follows config/distro/<id>.sh: e.g. Fedora 45 python3.14 + gcc-15).
    if target_supports_plan therock 2>/dev/null; then
      _plan_mode="$(target_plan_field therock mode "$ARCH" 2>/dev/null || true)"
      if [ "$_plan_mode" = source ]; then
        _specs=(
          "python (profile)|$(target_plan_field therock python-bin "$ARCH" 2>/dev/null || true)"
          "python (system/CMake)|$(target_plan_field therock system-python "$ARCH" 2>/dev/null || true)"
          "amd-llvm C compiler|$(target_plan_field therock llvm-cc "$ARCH" 2>/dev/null || true)"
          "amd-llvm C++ compiler|$(target_plan_field therock llvm-cxx "$ARCH" 2>/dev/null || true)"
          "pip build C compiler|$(target_plan_field therock pip-cc "$ARCH" 2>/dev/null || true)"
          "pip build C++ compiler|$(target_plan_field therock pip-cxx "$ARCH" 2>/dev/null || true)"
        )
        for _sp in "${_specs[@]}"; do
          _lbl="${_sp%%|*}"; _bin="${_sp#*|}"
          [ -n "$_bin" ] || continue
          if [ -x "$_bin" ] || command -v "$_bin" >/dev/null 2>&1; then
            pass "$_lbl" "$_bin"
          else
            fail "$_lbl" "missing $_bin (profile-required; install: $(pkg_hint "$(basename "$_bin")"))"
          fi
        done
        if have_cmd meson; then
          pass "meson" "$(meson --version 2>/dev/null)"
        else
          note "meson" "missing: needed for TheRock sysdeps (install: $(pkg_hint meson))"
        fi
      fi
    fi
  fi
else
  pass "gfortran/patchelf" "not needed outside riscv64"
fi

# ---------------------------------------------------------------- 3. disk
echo
echo "[3/6] Disk and memory"
if [ "$AMD_SCOPE" = 1 ]; then
  case "$ARCH" in
    riscv64) need="$DISK_MIN_RISCV64" ;;
    *)       need="$DISK_MIN_X86_64" ;;
  esac
  want_txt="TheRock source builds want ~${need} GB"
else
  need=40    # Tenstorrent-only: image layers + tt-host bundle + workdir
  want_txt="Tenstorrent images/workdir want ~${need} GB"
fi
avail=$(df -Pk "$REPO_ROOT" 2>/dev/null | awk 'NR==2 {print int($4/1048576)}' || echo 0)
if [ "${avail:-0}" -ge "$need" ]; then
  pass "disk free" "${avail} GB >= watermark ${need} GB"
elif [ "${avail:-0}" -ge 32 ]; then
  # enough for pulling/building images or a tt-host bundle; only TheRock source
  # builds need the full watermark, so this is not a blocking-scenario WARN.
  info "disk free" "${avail} GB (fine for images/tt-host; ${want_txt})"
else
  note "disk free" "${avail} GB: too low for images/builds (<32 GB); ${want_txt}"
fi
mem=$(awk '/^MemTotal:/{printf "%d", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)
if [ "${mem:-0}" -ge 32 ]; then pass "memory" "${mem} GB"; else note "memory" "${mem} GB: TheRock linking uses 4-8 GB per job, lower --jobs"; fi
# ---------------------------------------------------------------- 4. sub-repos
echo
echo "[4/6] Sub-repositories"
for t in $CHECK_TARGETS; do
  [ "$t" = rvocs ] && continue
  if ! d=$(repo_dir "$t" 2>/dev/null); then
    note "$t" "not found (candidate dirs: $SIBLINGS_DIR/{$(repo_dirs_for "$t" | tr ' ' ',')}; or set $(repo_env_var "$t"))"
    continue
  fi
  if [ ! -f "$d/$(repo_entry "$t")" ]; then
    fail "$t" "missing entry point $(repo_entry "$t")"
    continue
  fi
  br=$(repo_branch "$t")
  want=$(repo_porting_branch "$t")
  if [ -z "$br" ]; then
    note "$t" "directory exists but is not a git repo (an extracted/copied snapshot?) - pins and branches cannot be tracked"
  elif [ -n "$want" ] && [ "$ARCH" = riscv64 ] && [ "$br" != "$want" ]; then
    note "$t branch" "on $br, riscv64 needs $want"
  else
    pass "$t" "$br @ $(repo_head "$t")"
  fi
  # outside a git repo (e.g. an extracted tt-host) the pipeline fails; fall back explicitly
  subs=$(git -C "$d" submodule status 2>/dev/null | wc -l | tr -d ' ') || subs=0
  miss=$(git -C "$d" submodule status 2>/dev/null | grep -c '^-') || miss=0
  if [ "${subs:-0}" -gt 0 ] && [ "${miss:-0}" -gt 0 ]; then
    # by design: sources are not in the repo, the build's fetch stage initializes
    # them, so this is informational rather than an action item.
    info "$t submodules" "${miss}/${subs} uninitialized (initialized by the build fetch stage)"
  fi
  if [ "$t" = therock ] && target_supports_plan therock; then
    _planned="$(target_plan_available therock "$ARCH" || true)"
    if [ -n "$_planned" ]; then
      info "therock plan" "$_planned"
    else
      note "therock plan" "cannot resolve a plan for arch=$ARCH host distro=$(host_os_id)${DISTRO:+ distro=$DISTRO}${BASELINE:+ baseline=$BASELINE}: no profile/combo/baseline for this host (see --list-combos / --list-baselines; pass --distro <id> as an override)"
    fi
  fi
done

# ---------------------------------------------------------------- 5. devices
echo
echo "[5/6] Accelerators and device nodes"
if [ "$TT_SCOPE" = 1 ]; then
  # Host dependency package state: the driver/tools come from the tt-deps .deb.
  # uninstall.sh keeps the dpkg registration while removing the system state, so
  # package and device nodes have to be checked separately and cross-checked.
  tt_pkg=""
  if have_cmd dpkg-query; then
    tt_pkg=$(dpkg-query -W -f='${Version}' tt-deps 2>/dev/null || true)
  elif have_cmd rpm; then
    tt_pkg=$(rpm -q --qf '%{VERSION}-%{RELEASE}' tt-deps 2>/dev/null || true)
  fi
  tt_tree=0; [ -d /opt/tt-deps ] && tt_tree=1

  tt_devs=$(ls -d /dev/tenstorrent* 2>/dev/null | tr '\n' ' ') || tt_devs=""
  if [ -n "$tt_pkg" ]; then
    pass "tt-deps package" "$tt_pkg"
  elif [ "$tt_tree" = 1 ]; then
    note "tt-deps package" "/opt/tt-deps present but the package is not registered (installed outside apt, or purged): reinstall with ./rvocs.sh --target tt-host --install"
  elif [ "$tt_card" = 1 ] || [ -n "$tt_devs" ]; then
    note "tt-deps package" "not installed but Tenstorrent hardware is present: run ./rvocs.sh --target tt-host --install"
  else
    info "tt-deps package" "not installed (no Tenstorrent card on this host)"
  fi

  if [ -n "$tt_devs" ]; then
    pass "Tenstorrent devices" "$tt_devs"
    kmd=$(modinfo tenstorrent 2>/dev/null | awk '/^version:/{print $2}' || true)
    [ -n "$kmd" ] && pass "tt-kmd version" "$kmd" || info "tt-kmd version" "cannot read it (modinfo unavailable or the tenstorrent module is not loaded)"
    [ -z "$tt_pkg" ] && note "tt-deps consistency" "device nodes exist but the tt-deps package is not registered (driver installed outside the package?)"
  elif [ -n "$tt_pkg" ]; then
    note "Tenstorrent devices" "tt-deps is installed but no /dev/tenstorrent: driver not loaded, or uninstall.sh removed the system state (re-run ./rvocs.sh --target tt-host --install)"
  elif [ "$tt_card" = 1 ]; then
    note "Tenstorrent devices" "card present but no /dev/tenstorrent: run ./rvocs.sh --target tt-host --install"
  else
    info "Tenstorrent devices" "no Tenstorrent card on this host (nothing to install)"
  fi
fi

if [ "$AMD_SCOPE" = 1 ]; then
  if [ -e /dev/kfd ] && ls /dev/dri/renderD* >/dev/null 2>&1; then
    pass "AMD devices" "/dev/kfd $(ls /dev/dri/renderD* 2>/dev/null | tr '\n' ' ')"
    # Membership lives in the group database; a shell that predates the usermod
    # keeps its old group set until re-login, so check the DB and treat a pending
    # re-login as PASS (it is configured, just not yet in this shell).
    grp_db=""; grp_live=""
    for g in render video; do
      id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$g" || grp_db="$grp_db $g"
      id -nG 2>/dev/null         | tr ' ' '\n' | grep -qx "$g" || grp_live="$grp_live $g"
    done
    if [ -z "$grp_db" ] && [ -z "$grp_live" ]; then
      pass "user groups" "render + video"
    elif [ -z "$grp_db" ]; then
      pass "user groups" "render + video (configured; re-login to apply to this shell)"
    else
      note "user groups" "missing:${grp_db} -- run ./rvocs.sh --prepare (adds them) or add the user to the groups"
    fi
  elif [ "$amd_card" = 1 ]; then
    note "AMD devices" "card present but no /dev/kfd, /dev/dri/renderD*: amdgpu/amdkfd not loaded (kernel >= 7.0.0-31-generic, then ./rvocs.sh --prepare)"
  else
    info "AMD devices" "no AMD card on this host (nothing to install)"
  fi

  # Kernel patch delivery state: rvocs-kfd-p2p-follow plus the per-ABI module
  # for the running kernel. This is what makes direct P2P links appear in KFD.
  follow=""
  if have_cmd dpkg-query; then
    follow=$(dpkg-query -W -f='${Version}' rvocs-kfd-p2p-follow 2>/dev/null || true)
  elif have_cmd rpm; then
    # `rpm -q` prints "package ... is not installed" on stdout even when it fails
    follow=$(rpm -q --qf '%{VERSION}-%{RELEASE}' rvocs-kfd-p2p-follow 2>/dev/null) || follow=""
  fi
  if [ -n "$follow" ]; then
    pass "rvocs-kernel patch" "follow $follow"
    mod_path=$(modinfo -n amdgpu 2>/dev/null || true)
    case "$mod_path" in
      */updates/*) pass "amdgpu module" "updates/ (patched module resolves for $(uname -r))" ;;
      "")          info "amdgpu module" "not loaded (modinfo unavailable or amdgpu is not loaded)" ;;
      *)           note "amdgpu module" "in-tree ($mod_path): patched module not installed for $(uname -r) -- apt install rvocs-kfd-p2p-modules-$(uname -r), then reboot" ;;
    esac
  elif [ "$amd_card" = 1 ] || [ -e /dev/kfd ]; then
    if [ "$(host_os_family)" = deb ]; then
      note "rvocs-kernel patch" "not installed: R9700 direct P2P links need it -- run ./rvocs.sh --prepare"
    else
      info "rvocs-kernel patch" "rvocs-kernel channel is Debian-family only; $(host_os_id) uses the inbox driver for now (no RPM channel published)"
    fi
  else
    info "rvocs-kernel patch" "not installed (no AMD card on this host)"
  fi
fi

if [ "$TT_SCOPE" = 1 ]; then
  hp=$(awk '/^HugePages_Total/{print $2}' /proc/meminfo 2>/dev/null || echo 0)
  if [ "${hp:-0}" -gt 0 ]; then
    pass "1G hugepages" "${hp} pages"
  elif [ "$tt_card" = 1 ]; then
    note "1G hugepages" "0 pages: Tenstorrent containers need /dev/hugepages-1G (tt-host --install sets it up)"
  else
    info "1G hugepages" "0 pages (only Tenstorrent containers need them)"
  fi
fi

# ---------------------------------------------------------------- 6. network
echo
echo "[6/6] Network and mirrors"
_gh_ok=1; curl -fsSI -m 8 https://github.com >/dev/null 2>&1 || _gh_ok=0
_pypi_ok=1; curl -fsSL -m 8 -o /dev/null https://pypi.org/simple/pip/ 2>/dev/null || _pypi_ok=0
if [ "$_gh_ok" = 1 ] && [ "$_pypi_ok" = 1 ]; then
  pass "direct access" "github.com and pypi.org reachable (--proxy direct or auto will pick direct)"
else
  # not an action item: --proxy auto already selects the mirror mode for builds
  info "direct access" "github.com=$([ "$_gh_ok" = 1 ] && echo ok || echo blocked) pypi.org=$([ "$_pypi_ok" = 1 ] && echo ok || echo blocked); --proxy auto/cn uses gh-proxy + Tsinghua mirrors"
fi

# ---------------------------------------------------------------- summary
echo
printf '============================================================\n'
printf ' PASS %d   WARN %d   FAIL %d (blocking)   FAIL %d (non-blocking)\n' \
  "$N_PASS" "$N_WARN" "$N_FAIL" "$N_FAIL_SOFT"
printf '============================================================\n'

if [ "$N_FAIL" -gt 0 ]; then
  echo "Blocking items above must be fixed first; WARN items depend on your scenario. See docs/QUIRKS.md."
  exit 1
fi

if [ "$N_FAIL_SOFT" -gt 0 ]; then
  echo "Non-blocking FAIL items above affect one device stack only (see the message); other targets stay usable."
fi

echo
a=$(arch_short "$ARCH")
echo "Next steps (pick what you need):"
n=1
item() { printf '  %d) %s\n' "$n" "$1"; n=$((n+1)); }
item "one-shot environment preconfiguration (docker + tools + kernel patch):"
echo "       ./rvocs.sh --prepare --mode deploy    # to run published images"
echo "       ./rvocs.sh --prepare --mode source    # + build toolchain, to build images"
if [ "$TT_SCOPE" = 1 ]; then
  item "host dependencies (driver/tools/hugepages):"
  echo "       ./rvocs.sh --target tt-host --arch $a --install"
fi
if [ "$TT_SCOPE" = 1 ] || [ "$AMD_SCOPE" = 1 ]; then
  item "pull a ready-made image:"
  if [ "$TT_SCOPE" = 1 ]; then echo "       ./rvocs.sh --target tt-stack --arch $a --download"; fi
  if [ "$AMD_SCOPE" = 1 ]; then echo "       ./rvocs.sh --target therock      --arch $a --download"; fi
  build_lines=()
  if [ "$TT_SCOPE" = 1 ]; then build_lines+=("       ./rvocs.sh --target tt-stack --arch $a --build"); fi
  # therock on x86_64 is publish-only: only riscv64 offers a source build
  if [ "$AMD_SCOPE" = 1 ] && [ "$ARCH" = riscv64 ]; then
    build_lines+=("       ./rvocs.sh --target therock      --arch $a --build")
  fi
  if [ "${#build_lines[@]}" -gt 0 ]; then
    item "build from source (long running; use nohup/tmux):"
    printf '%s\n' "${build_lines[@]}"
  fi
fi
item "start the service (--deploy is not exposed yet):"
echo "       see the docker run example in the rvocs-hcs-* README"
item "published artifacts / vendor repos:"
echo "       ./rvocs.sh --list-releases"
if [ "$TT_SCOPE" = 1 ]; then echo "       ./rvocs.sh --target tt-stack --clone"; fi
if [ "$AMD_SCOPE" = 1 ]; then echo "       ./rvocs.sh --target therock --clone"; fi
