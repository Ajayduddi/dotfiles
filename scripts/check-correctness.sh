#!/usr/bin/env bash
# Offline tests, temporary homes only.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
node_bin=$(node -p process.execPath)
export HOME="$work/home" DOTFILES_DIR="$work/dotfiles" XDG_STATE_HOME="$work/state"
export XDG_DATA_HOME="$HOME/custom" PATH="$work/bin:$PATH" DRY_RUN=false
export NON_STOW_DIR="$DOTFILES_DIR/non_stow"
unset FNM_DIR NVM_DIR ASDF_DATA_DIR
mkdir -p "$HOME" "$DOTFILES_DIR" "$work/bin" "$XDG_STATE_HOME/dotfiles"
ln -s "$node_bin" "$work/bin/node"
backup() { bash "$root/backup-dotfiles.sh" "$@" > "$work/log"; }
restore() { bash "$root/restore-dotfiles.sh" "$@" > "$work/log"; }
packages() { bash "$root/restore_packages.sh" "$@" > "$work/log"; }
# One shared lock. Apply runs fail promptly. Previews never contend for it.
(
  flock -n 8
  for entry in backup restore packages; do
    rc=0
    "$entry" 2>"$work/err" || rc=$?
    [[ $rc == 75 ]]
  done
  backup -n --only node
) 8>"$XDG_STATE_HOME/dotfiles/operation.lock"
mkdir -p "$XDG_DATA_HOME/fnm/node-versions/v21.2.3/installation/bin" "$HOME/.fnm/node-versions/v12.0.1/installation/bin"
ln -s "$(command -v node)" "$XDG_DATA_HOME/fnm/node-versions/v21.2.3/installation/bin/node"
ln -s "$(command -v node)" "$HOME/.fnm/node-versions/v12.0.1/installation/bin/node"
printf '#!/bin/sh\necho "{}"\n' > "$work/bin/npm"
chmod +x "$work/bin/npm"
backup --only node
diff -u <(printf 'v12.0.1\nv21.2.3\n') "$NON_STOW_DIR/dev/node/node-installed-versions.txt"
restore --verify --only node
export FNM_DIR="$HOME/alternate"
mkdir -p "$FNM_DIR/node-versions/v22.1.2/installation/bin"
ln -s "$node_bin" "$FNM_DIR/node-versions/v22.1.2/installation/bin/node"
backup --only node
grep -Fxq v22.1.2 "$NON_STOW_DIR/dev/node/node-installed-versions.txt"
restore --verify --only node
# No environment can overwrite another with the same name.
for parent in .venvs venvs; do
  dir="$HOME/$parent/same/bin"
  mkdir -p "$dir"
  cat > "$dir/pip" <<'MOCK'
#!/bin/sh
test "$1" = freeze || exit 1
case "$0" in */.venvs/*) echo one==1.0;; *) echo two==2.0;; esac
echo 'local @ file:///other/machine'
MOCK
  chmod +x "$dir/pip"
done
backup --only python
base="$NON_STOW_DIR/dev/python"
python3 - "$base/venvs.json" <<'PY'
import json, sys
assert json.load(open(sys.argv[1])) == {".venvs/same":["one==1.0"],"venvs/same":["two==2.0"]}
PY
echo 'local @ file:///missing' > "$base/global-requirements-python3.txt"
restore --verify --only python
echo '{"../outside":[]}' > "$base/venvs.json"
if restore --verify --only python 2>/dev/null; then exit 1; fi
[[ ! -e $work/outside ]]
export XDG_CURRENT_DESKTOP=MATE
cat > "$work/bin/dconf" <<'MOCK'
#!/bin/bash
case "$1 $2" in
  'dump /org/mate/') printf '[/]\ntheme=1\n[desktop]\nfont=2\n' ;;
  'load /') cat > "$HOME/loaded" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$work/bin/dconf"
backup --only desktop
printf '\n[other/private]\ndata=1\n' >> "$NON_STOW_DIR/mate/mate-settings.dconf"
restore --only desktop
grep -Fxq '[org/mate/desktop]' "$HOME/loaded"
if grep -q private "$HOME/loaded"; then exit 1; fi
restore --only desktop --verify
# Package verification must return real failure codes even in non-strict mode.
printf '#!/bin/sh\nexit 1\n' > "$work/bin/dnf5"
printf '#!/bin/sh\ntest "$2" = present\n' > "$work/bin/rpm"
chmod +x "$work/bin/"{rpm,dnf5}
if packages --non-strict; then exit 1; fi
mkdir -p "$NON_STOW_DIR/packages"
echo missing > "$NON_STOW_DIR/packages/fedora-packages.txt"
if packages --verify; then exit 1; fi
echo present > "$NON_STOW_DIR/packages/fedora-packages.txt"
packages --verify
[[ ! -e $NON_STOW_DIR/packages/.generated ]]
# A package preview should never count requests as completed installs.
cp -a "$root/docker" "$DOTFILES_DIR/"
unset DOCKER_CONFIG DOCKER_HOST DOCKER_CONTEXT
printf '#!/bin/sh\nexit 1\n' > "$work/bin/docker"
chmod +x "$work/bin/docker"
packages --dry-run
grep -q 'Planned 1 package requests' "$work/log"
if grep -Eq 'installed/ok|preflight complete|verify complete|batch 1: complete' "$work/log"; then exit 1; fi
[[ ! -e $HOME/.docker ]]
echo "Locking, FNM, portable Python, selective dconf and verification checks passed."
