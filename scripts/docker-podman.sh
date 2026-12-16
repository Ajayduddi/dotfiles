#!/usr/bin/env bash
# Use the Docker client with the current user's Podman API. Never start dockerd.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 0
root=${DOTFILES_DIR:-$(cd "$(dirname "$0")/.." && pwd)}
dry=${DRY_RUN:-false}
live="$HOME/.docker/config.json"
saved="$root/docker/.config/dotfiles/docker-config.json"
export PATH="$HOME/.local/bin:$PATH"
fail() { printf '[ERROR] Docker/Podman: %s\n' "$*" >&2; exit 1; }
plan() { printf '[DRY] %s\n' "$*"; }

ensure_packages() {
  local missing=() cmd=() tool
  for tool in "$@"; do
    if ! command -v "$tool" >/dev/null; then missing+=("$tool"); fi
  done
  (( ${#missing[@]} )) || return 0
  if [[ $dry == true ]]; then plan "Install ${missing[*]}"; return; fi
  if command -v dnf >/dev/null; then cmd=(sudo dnf install -y)
  elif command -v dnf5 >/dev/null; then cmd=(sudo dnf5 install -y)
  elif command -v apt-get >/dev/null; then
    cmd=(sudo apt-get install -y)
    if ! command -v newuidmap >/dev/null; then missing+=(uidmap); fi
  elif command -v pacman >/dev/null; then cmd=(sudo pacman -S --needed --noconfirm)
  elif command -v zypper >/dev/null; then cmd=(sudo zypper --non-interactive install)
  elif command -v yum >/dev/null; then cmd=(sudo yum install -y)
  elif command -v apk >/dev/null; then cmd=(sudo apk add)
  else fail "Install ${missing[*]} and retry."; fi
  "${cmd[@]}" "${missing[@]}"
}

stow_config() {
  [[ -f $saved && ! -L $saved && ! -e $root/docker/.docker && ! -L $root/docker/.docker ]] ||
    fail "Expected only the safe Docker template. Move any legacy .docker directory outside the repository."
  python3 "$(dirname "$0")/check-docker-config.py" < "$saved" || fail "Unsafe Docker template"
  if [[ -L $HOME/.docker || -L $live || ( -e $live && ! -f $live ) ]]; then
    fail "Refusing a linked or non-regular Docker config. Preserve it privately before restoring."
  fi
  if [[ $dry == true ]]; then plan "Stow Docker defaults and initialize missing private config"; return; fi
  stow --no-folding -d "$root" -t "$HOME" -S docker
  if [[ ! -e $live ]]; then
    (umask 077; mkdir -p "$HOME/.docker"; set -C; cat "$saved" > "$live")
  fi
}

# The official multi-architecture CLI image contains static binaries. Copy only
# missing clients out of a stopped container. No Docker daemon or repository.
install_clients() (
  local component src dest id tmp
  tmp=$(mktemp -d)
  id=""
  trap 'if [[ -n $id ]]; then podman rm "$id" >/dev/null; fi; rm -rf -- "$tmp"' EXIT
  id=$(podman create --pull=missing docker.io/library/docker:29-cli)
  for component in "$@"; do
    if [[ $component == docker ]]; then
      src=/usr/local/bin/docker
      dest="$HOME/.local/bin/docker"
    else
      src="/usr/local/libexec/docker/cli-plugins/docker-$component"
      dest="$HOME/.docker/cli-plugins/docker-$component"
    fi
    if [[ -e $dest ]]; then fail "Existing $dest is unusable. Inspect it before retrying."; fi
    podman cp "$id:$src" "$tmp/$component"
    mkdir -p "$(dirname "$dest")"
    # Replace a dangling plugin link without writing through it.
    install -m 755 "$tmp/$component" "$tmp/$component.bin"
    mv -fT "$tmp/$component.bin" "$dest"
  done
)

ensure_socket() {
  if command -v systemctl >/dev/null && systemctl --user show-environment >/dev/null 2>&1; then
    if ! systemctl --user is-enabled --quiet podman.socket || ! systemctl --user is-active --quiet podman.socket; then
      systemctl --user enable --now podman.socket
    fi
  elif [[ ! -S $socket ]]; then
    # Session-only fallback for hosts without a per-user systemd manager.
    (umask 077; mkdir -p "$(dirname "$socket")")
    nohup podman system service --time=0 "unix://$socket" </dev/null >/dev/null 2>&1 &
    for ((i=0; i<50; i++)); do [[ -S $socket ]] && break; sleep 0.1; done
  fi
  [[ -S $socket && -O $socket ]] || fail "No user-owned Podman socket at $socket"
}

if [[ ${1:-} == --stow-only ]]; then
  stow_config
  exit 0
fi
[[ $EUID != 0 ]] || fail "Run as the desktop user, without sudo."
socket="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
[[ ${DOCKER_CONFIG:-$HOME/.docker} == "$HOME/.docker" ]] || fail "DOCKER_CONFIG overrides ~/.docker"
[[ ${DOCKER_CONTEXT:-podman} == podman && ${DOCKER_HOST:-unix://$socket} == "unix://$socket" ]] ||
  fail "DOCKER_CONTEXT or DOCKER_HOST overrides the rootless Podman endpoint"
ensure_packages podman stow
missing=()
if ! docker --version 2>/dev/null | grep -q '^Docker version '; then
  missing+=(docker compose buildx)
else
  for plugin in compose buildx; do
    if ! docker "$plugin" version >/dev/null 2>&1; then missing+=("$plugin"); fi
  done
fi
if [[ $dry == true ]]; then
  if (( ${#missing[@]} )); then plan "Extract ${missing[*]} from docker.io/library/docker:29-cli"; fi
  plan "Enable the user Podman socket and verify context podman at unix://$socket"
  stow_config
  exit 0
fi
if (( ${#missing[@]} )); then install_clients "${missing[@]}"; hash -r; fi
docker --version
docker compose version
docker buildx version
ensure_socket
endpoint=$(docker --context default context inspect podman --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)
if [[ -z $endpoint ]]; then
  docker --context default context create podman --docker "host=unix://$socket"
elif [[ $endpoint != "unix://$socket" ]]; then
  fail "The existing podman context points elsewhere. Refusing to overwrite it."
fi
stow_config
[[ $(docker context show) == podman ]] || fail "Expected currentContext podman in $live"
docker version --format '{{range .Server.Components}}{{println .Name}}{{end}}' |
  grep -Fx 'Podman Engine' || fail "The Docker API did not identify itself as Podman"
docker compose ls -q >/dev/null
docker buildx inspect podman >/dev/null
echo "[OK] Docker CLI, Compose and Buildx configured for $socket"
