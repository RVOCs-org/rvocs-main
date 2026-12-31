#!/usr/bin/env bash
# provision layer: container — docker engine + daemon + user access.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SELF/../lib/common.sh"
# shellcheck source=lib/prereqs.sh
source "$SELF/lib/prereqs.sh"

log "layer container: docker engine"

if have_cmd docker; then
  if docker info >/dev/null 2>&1; then
    ok "docker engine already reachable"
  else
    ok "docker CLI present ($(docker --version 2>/dev/null | head -1)); daemon not reachable yet (service/group; re-login after group change)"
  fi
else
  log "installing docker"
  if is_debian; then
    if ! prun pkg_install docker.io; then
      warn "docker.io unavailable; falling back to the official convenience script"
      prun bash -c 'curl -fsSL https://get.docker.com | sh'
    fi
  elif is_rhel; then
    # Fedora ships docker-cli + moby-engine in its own repos; docker-ce needs
    # Docker's third-party repo (not needed when distro packages exist).
    if is_fedora; then
      prun pkg_install moby-engine docker-cli \
        || prun pkg_install docker-ce docker-ce-cli containerd.io \
        || prun pkg_install docker
    else
      prun pkg_install docker-ce docker-ce-cli containerd.io || prun pkg_install docker
    fi
  else
    die "unsupported OS for docker install (ID=$OS_ID)"
  fi
fi

# BuildKit/buildx is a separate plugin: Ubuntu's docker.io ships the CLI without
# it, so it must be ensured even when the engine was already present. Image
# builds (docker build) need it.
if have_cmd docker && ! docker buildx version >/dev/null 2>&1; then
  log "installing the docker buildx plugin"
  if is_debian; then
    prun pkg_install docker-buildx || warn "docker-buildx unavailable; image builds need the buildx plugin"
  elif is_rhel; then
    prun pkg_install docker-buildx-plugin || prun pkg_install docker-buildx || warn "docker buildx missing; install the buildx plugin for image builds"
  else
    warn "docker buildx missing; install the buildx plugin for image builds"
  fi
fi
have_cmd docker && docker buildx version >/dev/null 2>&1 && ok "docker buildx present"

# enable + start the daemon when systemd is present (no-op when already active).
# Not verified as a WARN when the daemon already answers: a non-tty sudo or a
# rootless setup can fail the enable while docker keeps working.
if have_cmd systemctl && have_cmd docker; then
  if ! prun sudo_ systemctl enable --now docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then
      ok "docker daemon running (service enable not verified)"
    else
      warn "docker daemon not reachable for $USER yet (check systemd / sudo; if the docker group was just added, re-login and run 'docker info')"
    fi
  fi
fi

# Docker Hub is frequently unreachable on CN networks and image builds pull
# ubuntu:<ver> base images (tt-host wheelhouse, tt-stack image). When the hub
# cannot be reached, configure registry mirrors in /etc/docker/daemon.json
# (unless the user already configured some).
if have_cmd docker; then
  if curl -fsSI -m 6 https://registry-1.docker.io/v2/ >/dev/null 2>&1; then
    ok "docker hub reachable"
  elif [ -f /etc/docker/daemon.json ] && grep -q '"registry-mirrors"' /etc/docker/daemon.json 2>/dev/null; then
    ok "docker registry mirrors already configured"
  elif [ -n "${RVOCS_DOCKER_MIRRORS:-}" ]; then
    log "Docker Hub unreachable; configuring docker registry mirrors"
    prun sudo_ mkdir -p /etc/docker
    if prun sudo_ python3 -c 'import json,os,sys; p="/etc/docker/daemon.json"; d=json.load(open(p)) if os.path.exists(p) else {}; d["registry-mirrors"]=[m for m in sys.argv[1].replace(","," ").split() if m]; json.dump(d,open(p,"w"),indent=2)' "$RVOCS_DOCKER_MIRRORS"; then
      prun sudo_ systemctl restart docker || warn "docker restart failed; mirrors take effect after the next restart"
      ok "docker registry mirrors configured (RVOCS_DOCKER_MIRRORS)"
    else
      warn "could not update /etc/docker/daemon.json; docker pull from docker.io will fail"
    fi
  else
    warn "Docker Hub unreachable and RVOCS_DOCKER_MIRRORS is empty; docker pull from docker.io will fail"
  fi
fi

# add the invoking user to the docker group so `docker` works without sudo
local_u="${SUDO_USER:-$USER}"
if [ "$IS_ROOT" != 1 ] && getent group docker >/dev/null 2>&1; then
  if user_in_group docker "$local_u"; then
    ok "user $local_u already in docker group"
  else
    log "adding $local_u to docker group"
    prun sudo_ usermod -aG docker "$local_u"
    warn "docker group changed: log out/in (or newgrp docker) before running docker without sudo"
  fi
fi
ok "container layer done"
