#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
trap 'echo "Installation failed at line $LINENO. Existing data has not been removed." >&2' ERR

INSTALL_DIR=${INSTALL_DIR:-/opt/openvas}
PROJECT=greenbone-community-edition
COMPOSE_URL=https://greenbone.github.io/docs/latest/_static/compose.yaml
info(){ printf '\n[INFO] %s\n' "$*"; }
warn(){ printf '[WARN] %s\n' "$*" >&2; }
die(){ printf '[ERROR] %s\n' "$*" >&2; exit 1; }
if [[ ${1:-} == --help ]]; then
  echo 'Usage: sudo bash install-openvas.sh'
  echo 'Optional environment: INSTALL_DIR, DOCKER_DISTRO (debian|ubuntu), DOCKER_CODENAME'
  exit 0
fi
[[ $EUID == 0 ]] || die 'Run with sudo or as root.'
[[ -r /etc/os-release ]] || die 'Cannot identify operating system.'
. /etc/os-release
command -v apt-get >/dev/null || die 'An APT-based Linux distribution is required.'
[[ " ${ID:-} ${ID_LIKE:-} " =~ (debian|ubuntu|kali) || -f /etc/debian_version ]] || die 'Unsupported distribution.'
[[ $(dpkg --print-architecture) == amd64 ]] || die 'This installer targets amd64; other architectures require upstream image compatibility verification.'
[[ $(ps -p 1 -o comm=) == systemd ]] || die 'A systemd host or VM is required.'
info "Detected ${PRETTY_NAME:-Linux}"
ram=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
(( ram >= 3500000 )) || warn 'Less than approximately 4 GB RAM available.'
(( $(nproc) >= 2 )) || warn 'At least two CPU cores recommended.'
install -d -m 0750 "$INSTALL_DIR"
free_kb=$(df -Pk "$INSTALL_DIR" | awk 'END {print $4}')
(( free_kb >= 20971520 )) || warn 'Less than 20 GiB free in installation filesystem; also check Docker data filesystem.'
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl python3

if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  if command -v docker >/dev/null; then
    info 'Existing Docker detected; installing Compose without replacing Docker.'
    if apt-cache show docker-compose-v2 >/dev/null 2>&1; then
      apt-get install -y docker-compose-v2
    elif apt-cache show docker-compose-plugin >/dev/null 2>&1; then
      apt-get install -y docker-compose-plugin
    else
      die 'Install Docker Compose v2 for your existing Docker installation and rerun.'
    fi
  else
    distro=${DOCKER_DISTRO:-}
    suite=${DOCKER_CODENAME:-}
    if [[ -z $distro ]]; then
      if [[ ${ID:-} == ubuntu || -n ${UBUNTU_CODENAME:-} || " ${ID_LIKE:-} " == *' ubuntu '* ]]; then distro=ubuntu; else distro=debian; fi
    fi
    if [[ -z $suite ]]; then
      if [[ $distro == ubuntu ]]; then
        suite=${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}
      elif [[ ${ID:-} == debian ]]; then
        suite=${VERSION_CODENAME:-}
      else
        case $(cat /etc/debian_version 2>/dev/null || true) in
          11|11.*|bullseye*) suite=bullseye;;
          12|12.*|bookworm*) suite=bookworm;;
          13|13.*|trixie*) suite=trixie;;
          *) die 'Unknown Debian base. Set DOCKER_DISTRO and DOCKER_CODENAME explicitly.';;
        esac
      fi
    fi
    [[ $distro == debian || $distro == ubuntu ]] || die 'Invalid Docker distribution.'
    [[ $suite =~ ^[a-z][a-z0-9-]*$ ]] || die 'Invalid or unknown Docker codename.'
    base="https://download.docker.com/linux/$distro"
    curl -fsSL --retry 3 "$base/dists/$suite/Release" -o /dev/null || die "Docker repository unavailable for $distro/$suite. Specify a compatible base."
    for pkg in docker.io docker-compose docker-compose-v2 podman-docker containerd runc; do
      if [[ $(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true) == 'install ok installed' ]]; then
        die "Conflicting package $pkg is installed. Review it manually; no packages will be removed automatically."
      fi
    done
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL --retry 3 "$base/gpg" -o /etc/apt/keyrings/docker-openvas.asc
    chmod 0644 /etc/apt/keyrings/docker-openvas.asc
    if grep -Rqs 'download.docker.com/linux/' /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
      info 'Existing Docker APT repository detected; preserving it.'
    else
      printf 'deb [arch=amd64 signed-by=/etc/apt/keyrings/docker-openvas.asc] %s %s stable\n' "$base" "$suite" > /etc/apt/sources.list.d/docker-openvas.list
    fi
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
fi
systemctl enable --now docker
docker info >/dev/null
docker compose version
compose(){ docker compose --project-name "$PROJECT" --project-directory "$INSTALL_DIR" -f "$INSTALL_DIR/compose.yaml" "$@"; }
if [[ ! -f $INSTALL_DIR/compose.yaml ]]; then
  tmp=$(mktemp "$INSTALL_DIR/.compose.XXXXXX")
  curl -fsSL --retry 3 "$COMPOSE_URL" -o "$tmp"
  docker compose -f "$tmp" config --quiet
  mv "$tmp" "$INSTALL_DIR/compose.yaml"
else
  info 'Existing Compose configuration preserved.'
fi
compose config --quiet
# Reject published ports on non-loopback interfaces before starting services.
compose config --format json | python3 -c 'import json,sys; c=json.load(sys.stdin); bad=[(n,p) for n,s in c["services"].items() for p in s.get("ports",[]) if p.get("host_ip") not in ("127.0.0.1","::1")]; sys.exit("Non-loopback published ports detected: "+str(bad) if bad else 0)'
if [[ ! -f $INSTALL_DIR/.admin-configured ]]; then
  [[ -t 0 ]] || die 'Interactive terminal required for initial administrator password.'
  while true; do
    read -rsp 'New admin password (minimum 16 characters): ' password; echo
    read -rsp 'Confirm admin password: ' confirm; echo
    [[ ${#password} -ge 16 && $password == "$confirm" ]] && break
    warn 'Passwords must match and contain at least 16 characters.'
  done
  unset confirm
fi
info 'Pulling official Greenbone images.'
compose pull
info 'Starting services and initializing feeds.'
compose up -d
if [[ ! -f $INSTALL_DIR/.admin-configured ]]; then
  info 'Waiting for Greenbone manager to accept the password change.'
  ready=0
  for ((i=0; i<180; i++)); do
    if compose exec -T -u gvmd gvmd gvmd --user=admin --new-password="$password" >/dev/null 2>&1; then ready=1; break; fi
    sleep 10
  done
  unset password
  (( ready == 1 )) || die 'Password setup timed out. Inspect gvmd logs and rerun; do not expose the UI.'
  touch "$INSTALL_DIR/.admin-configured"
fi
compose ps -a
info 'Containers started. Feed import may still be running.'
compose config --format json | python3 -c 'import json,sys; c=json.load(sys.stdin); print("Published ports:"); [print(n, p.get("host_ip"), p.get("published"), "->", p.get("target")) for n,s in c["services"].items() for p in s.get("ports",[])]'
printf '\nOpen https://127.0.0.1 (or the published UI port shown above).\nUsername: admin\nCheck Administration > Feed Status before scanning.\nManage: sudo docker compose -p %s -f %q ps\n' "$PROJECT" "$INSTALL_DIR/compose.yaml"
