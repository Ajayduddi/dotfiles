#!/usr/bin/env bash
# Use real Stow with isolated Podman and Docker CLI fixtures.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/home" DOTFILES_DIR="$work/dotfiles" XDG_RUNTIME_DIR="$work/runtime"
export PATH="$work/bin:$PATH" CALLS="$work/calls" DRY_RUN=false BACKUP_DIR="$work/backup"
unset DOCKER_CONTEXT DOCKER_CONFIG DOCKER_HOST
mkdir -p "$work/bin" "$HOME" "$DOTFILES_DIR" "$XDG_RUNTIME_DIR/podman"
cp -a "$root/docker" "$DOTFILES_DIR/"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/podman/podman.sock"
cat > "$work/bin/podman" <<'MOCK'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$CALLS"
case $1 in
  create) [[ $3 =~ ^docker.io/library/docker@sha256:[a-f0-9]{64}$ ]] || exit 1; echo stopped ;;
  cp) case $2 in
    stopped:/usr/local/bin/docker) cp "$HOME/../bin/client" "$3" ;;
    stopped:/usr/local/libexec/docker/cli-plugins/docker-compose|stopped:/usr/local/libexec/docker/cli-plugins/docker-buildx) echo plugin > "$3" ;;
    *) exit 1 ;;
  esac ;;
  rm) : ;;
  *) exit 1 ;;
esac
MOCK
cat > "$work/bin/client" <<'MOCK'
#!/usr/bin/env bash
set -eu
case $1 in
  --version) echo 'Docker version fixture' ;;
  --context)
    shift 2
    case $2 in
      inspect) cat "$HOME/context" ;;
      create) echo "${5#host=}" > "$HOME/context" ;;
      *) exit 1 ;;
    esac ;;
  context) echo podman ;;
  version) echo 'Podman Engine' ;;
  compose|buildx) test -x "$HOME/.docker/cli-plugins/docker-$1" ;;
  *) exit 1 ;;
esac
MOCK
printf '#!/bin/sh\nexit 1\n' > "$work/bin/docker"
cp "$work/bin/docker" "$work/bin/systemctl"
chmod +x "$work/bin/"*
run() { bash "$root/scripts/docker-podman.sh" "$@"; }
DRY_RUN=true run
[[ ! -e $CALLS && ! -e $HOME/.docker ]]
run
[[ ! -L $HOME/.docker/config.json && ! -L $HOME/.docker ]]
[[ $(stat -c %a "$HOME/.docker/config.json") == 600 ]]
[[ $HOME/.config/dotfiles/docker-config.json -ef $DOTFILES_DIR/docker/.config/dotfiles/docker-config.json ]]
[[ $(cat "$HOME/context") == "unix://$XDG_RUNTIME_DIR/podman/podman.sock" ]]
[[ ! -e $HOME/.local/bin/dockerd ]]
run
run --verify
[[ $(grep -c '^create ' "$CALLS") == 1 && $(grep -c '^cp ' "$CALLS") == 3 ]]
unlink "$HOME/.docker/config.json"
echo '{"auths":{"private":{}}}' > "$HOME/.docker/config.json"
STOW_ADOPT=true run --stow-only
grep -q private "$HOME/.docker/config.json"
cmp "$root/docker/.config/dotfiles/docker-config.json" "$DOTFILES_DIR/docker/.config/dotfiles/docker-config.json"
# shellcheck source=scripts/docker-packages.sh
source "$root/scripts/docker-packages.sh"
for pkg in docker docker.io docker-ce docker-ce-cli moby-engine podman-docker docker-buildx-plugin docker-compose-plugin containerd.io; do
  docker_managed_package "$pkg"
done
for pkg in docker-sbx dockerman podman podman-compose; do
  if docker_managed_package "$pkg"; then exit 1; fi
done
echo "Docker CLI installation, socket, Stow conflict and package filter checks passed."
