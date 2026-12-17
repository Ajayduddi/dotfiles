#!/usr/bin/env bash
# Mock command bodies must expand when invoked.
# shellcheck disable=SC2016
# Integration checks use real Git and GNU Stow in an isolated home. No network.
set -euo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/restore-dotfiles.sh"
node_bin=$(node -p process.execPath)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/home" DOTFILES_DIR="$work/home/.dotfiles" XDG_STATE_HOME="$work/state"
export PATH="$work/bin:$PATH" BACKUP_DIR="$work/backups" CALLS="$work/calls"
export DRY_RUN=false STOW_ADOPT=false SKIP_RECLONE=false
mkdir -p "$work/bin" "$HOME" "$work/remote/zsh"
ln -s "$node_bin" "$work/bin/node"
: > "$CALLS"
run() { bash "$script" "$@" > "$work/log" 2>&1; }
mock() {
  printf '%s\n' '#!/usr/bin/env bash' "$2" > "$work/bin/$1"
  chmod +x "$work/bin/$1"
}
export REPO_URL="$work/remote" BRANCH=fixture
cd "$REPO_URL"
git init -q -b fixture
echo original > zsh/.zshrc
git add zsh
git -c user.email=test@example.org -c user.name=Test commit -qm fixture
cd "$work"
if run --only invalid; then exit 1; fi
run --dry-run --only stow
[[ ! -e $DOTFILES_DIR && ! -e $XDG_STATE_HOME ]]
run --only stow
[[ -L $HOME/.zshrc ]]
unlink "$HOME/.zshrc"
if run --verify --only stow; then exit 1; fi
[[ ! -e $HOME/.zshrc ]]
run --resume --only stow
[[ -L $HOME/.zshrc ]]
echo modified > "$HOME/.zshrc"
git -C "$DOTFILES_DIR" config local.example retained
mkdir "$DOTFILES_DIR/.trail" "$DOTFILES_DIR/firewall_backups"
touch "$DOTFILES_DIR/.trail/unwanted" "$DOTFILES_DIR/firewall_backups/also-unwanted"
run --only stow
[[ $(cat "$HOME/.zshrc") == modified && ! -e $HOME/unwanted && ! -e $HOME/also-unwanted ]]
[[ $(git -C "$DOTFILES_DIR" config local.example) == retained ]]
unlink "$HOME/.zshrc"
echo personal > "$HOME/.zshrc"
if run --only stow; then exit 1; fi
[[ $(cat "$HOME/.zshrc") == personal ]]
touch "$work/blocked"
if BACKUP_DIR="$work/blocked" STOW_ADOPT=true run --only stow; then exit 1; fi
[[ $(cat "$DOTFILES_DIR/zsh/.zshrc") == modified ]]
STOW_ADOPT=true run --only stow
[[ -L $HOME/.zshrc && $(cat "$HOME/.zshrc") == personal ]]
grep -qx personal "$BACKUP_DIR"/stow.*/home/zsh/.zshrc
grep -qx modified "$BACKUP_DIR"/stow.*/repo/zsh/.zshrc

root="$DOTFILES_DIR/non_stow"
mkdir -p "$root/packages" "$root/dev/"{python,node,rust,bun}
export XDG_CONFIG_HOME="$HOME/.config"
mock lerd 'case $1 in
  install) echo setup >> "$HOME/lerd-log"; mkdir -p "$HOME/.config/lerd"; echo ready > "$HOME/.config/lerd/config.yaml" ;;
  --version) echo "lerd version 1" ;;
  doctor) echo check >> "$HOME/lerd-log"; echo "{\"failures\":${FAILURES:-0},\"warnings\":2}" ;;
  *) exit 1 ;;
esac'
run --only lerd --dry-run
[[ ! -e $HOME/lerd-log ]]
run --only lerd
diff -u <(printf 'setup\ncheck\n') "$HOME/lerd-log"
# Simulate the official downloader in a PATH with no Lerd CLI.
(
  mkdir -p "$work/fresh-bin"
  for bin in bash mktemp rm mkdir grep cp dirname sed sha256sum; do ln -s "$(command -v "$bin")" "$work/fresh-bin/$bin"; done
  cp -r "$(dirname "$script")/scripts/lib" "$work/"
  cp "$(dirname "$script")"/scripts/{verified-installer,ensure-lerd}.sh "$work/"
  echo 'mkdir -p "$HOME/.local/bin" && cp "$LERD_FIXTURE" "$HOME/.local/bin/lerd"' > "$work/fixture"
  printf 'lerd bash %s https://lerd.sh/install.sh\n' "$(sha256sum < "$work/fixture" | cut -d' ' -f1)" > "$work/installer-pins.txt"
  cat > "$work/fresh-bin/curl" <<'DOWNLOAD'
#!/bin/bash
cp "$FIXTURE" "${@: -1}"
DOWNLOAD
  chmod +x "$work/fresh-bin/curl"
  fresh() {
    HOME="$work/fresh" XDG_CONFIG_HOME="$work/fresh/.config" PATH="$work/fresh-bin" FIXTURE="$1" \
      LERD_FIXTURE="$work/bin/lerd" bash "$work/ensure-lerd.sh"
  }
  echo 'echo unsafe > "$HOME/ran"' > "$work/wrong"
  mkdir "$work/fresh"
  if fresh "$work/wrong"; then exit 1; fi
  [[ ! -e $work/fresh/ran ]]
  fresh "$work/fixture"
  [[ -s $work/fresh/.config/lerd/config.yaml ]]
  diff -u <(printf 'setup\ncheck\n') "$work/fresh/lerd-log"
)
run --dry-run --only tools,lerd
grep -Fq "Execution order: lerd tools" "$work/log"
[[ $(grep -E '===== (lerd|tools) =====' "$work/log" | head -1) == *'===== lerd ====='* ]]
printf 'org.demo.A/x86_64/stable\tflathub\tuser\norg.demo.B/x86_64/stable\twork\tsystem\n' > "$root/packages/flatpak-apps.tsv"
printf 'ruff==1.0\nnewtool==2.0\n' > "$root/dev/python/uv-tools.txt"
printf 'black==2.0\n' > "$root/dev/python/pipx-tools.txt"
printf '@org/cli@2.0.0\ncli@1.0.0\n' > "$root/dev/node/npm-global-packages.txt"
mock flatpak 'if [[ $1 == list ]]; then
  printf "org.demo.A/x86_64/stable\tflathub\tuser\n"
  if [[ -e $HOME/app ]]; then printf "org.demo.B/x86_64/stable\twork\tsystem\n"; fi
else echo "flatpak $*" >> "$CALLS"; touch "$HOME/app"; fi'
mock uv 'if [[ $2 == list ]]; then
  echo "ruff v1.0"
  if [[ -e $HOME/tool ]]; then echo "newtool v$(cat "$HOME/tool")"; fi
else
  echo "uv $*" >> "$CALLS"
  [[ ! -e $HOME/fail ]] || exit 1
  echo "${!#}" | cut -d= -f3 > "$HOME/tool"
fi'
mock pipx 'if [[ $1 == list ]]; then
  if [[ -e $HOME/black ]]; then echo "{\"venvs\":{\"black\":{\"metadata\":{\"main_package\":{\"package\":\"black\",\"package_version\":\"2.0\"}}}}}"
  else echo "{\"venvs\":{}}"; fi
else echo "pipx $*" >> "$CALLS"; touch "$HOME/black"; fi'
mock npm 'if [[ $1 == ls ]]; then
  if [[ -e $HOME/cli ]]; then echo "{\"dependencies\":{\"@org/cli\":{\"version\":\"2.0.0\"},\"cli\":{\"version\":\"1.0.0\"}}}"
  else echo "{\"dependencies\":{\"@org/cli\":{\"version\":\"2.0.0\"}}}"; fi
else echo "npm $*" >> "$CALLS"; touch "$HOME/cli"; fi'
selection=("--only=flatpak,uv,pipx" "--only" "node")
if FAILURES=1 run "${selection[@]}" --resume; then exit 1; fi
grep -q 'Failed or incomplete: lerd' "$work/log"
mock sudo 'echo unexpected >> "$CALLS"; exit 1'
mock dnf5 'echo unexpected >> "$CALLS"; exit 1'
echo demo > "$root/packages/fedora-packages.txt"
if FAILURES=1 NON_STOW_DIR="$root" bash "$(dirname "$script")/restore_packages.sh" --non-strict > "$work/log" 2>&1; then exit 1; fi
grep -q 'Lerd setup failed' "$work/log"
[[ ! -s $CALLS ]]
run "${selection[@]}" -n
[[ ! -s $CALLS ]]
touch "$HOME/fail"
if run "${selection[@]}"; then exit 1; fi
grep -q 'Failed or incomplete: uv' "$work/log"
grep -q 'Succeeded: lerd flatpak pipx node' "$work/log"
diff -u <(printf '%s\n' 'flatpak install --system -y work org.demo.B/x86_64/stable' 'uv tool install newtool==2.0' 'pipx install black==2.0' 'npm install -g cli@1.0.0') "$CALLS"
unlink "$HOME/fail"
: > "$CALLS"
run "${selection[@]}" --resume
[[ $(cat "$CALLS") == 'uv tool install newtool==2.0' ]]
: > "$CALLS"
run "${selection[@]}" --resume
[[ ! -s $CALLS ]]
run --only uv --verify
unlink "$HOME/tool"
if run --only uv --verify; then exit 1; fi
[[ ! -s $CALLS ]]
run --only uv --resume
[[ $(cat "$CALLS") == 'uv tool install newtool==2.0' ]]
: > "$CALLS"
echo 'newtool==2.1' > "$root/dev/python/uv-tools.txt"
run --only uv --resume
[[ $(cat "$CALLS") == 'uv tool install --force newtool==2.1' ]]
# A command that returns zero without installing anything cannot earn a checkpoint.
mock uv 'if [[ $2 == list ]]; then echo "ruff v1.0"; fi'
if run --only uv; then exit 1; fi
grep -q "Verification failed for uv" "$work/log"
if compgen -G "$XDG_STATE_HOME/dotfiles/restore/*/uv" >/dev/null; then exit 1; fi
# Version-specific restore and already-installed checks.
: > "$CALLS"
echo 3.12.1 > "$root/dev/python/pyenv-versions.txt"
echo 1.2.3 > "$root/dev/bun/bun-version.txt"
echo "demo@1.2.3" > "$root/dev/bun/bun-global-packages.txt"
mkdir -p "$HOME/.bun/install/global/node_modules/demo"
echo '{"version":"1.2.3"}' > "$HOME/.bun/install/global/node_modules/demo/package.json"
export BUN_INSTALL="$HOME/.bun"
mock bun 'case $1 in --version|-e) echo 1.2.3;; *) echo "bun $*" >> "$CALLS";; esac'
mock pyenv 'if [[ $1 == versions ]]; then echo 3.12.1; else echo "pyenv $*" >> "$CALLS"; fi'
mock rustc 'if [[ -e $HOME/compiler ]]; then echo "rustc 1.81.0"; else echo "rustc 1.80.0"; fi'
mock rustup 'case "$*" in "toolchain list") echo stable;; "target list --installed") echo current; if [[ -e $HOME/target ]]; then echo missing; fi;;
  *) echo "rustup $*" >> "$CALLS"; if [[ $1 == target ]]; then touch "$HOME/target"; else touch "$HOME/compiler"; fi;; esac'
mock cargo 'if [[ $1 == install && $2 == --list ]]; then echo "done v1.0.0:"; if [[ -e $HOME/crate ]]; then echo "new v1.2.3:"; fi; else echo "cargo $*" >> "$CALLS"; touch "$HOME/crate"; fi'
echo 'rustc 1.81.0' > "$root/dev/rust/rustc-version.txt"
echo stable > "$root/dev/rust/rustup-toolchains.txt"
printf 'current\nmissing\n' > "$root/dev/rust/rustup-targets.txt"
printf 'done@1.0.0\nnew@1.2.3\n' > "$root/dev/rust/cargo-installed-crates.txt"
run --only python,bun,rust
diff -u <(printf '%s\n' 'pyenv install -s 3.12.1' 'rustup toolchain install 1.81.0' 'rustup target add missing' 'cargo install new --version 1.2.3') "$CALLS"
echo "Restore safety, inventories, versions and checkpoint tests passed."
