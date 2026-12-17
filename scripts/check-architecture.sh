#!/usr/bin/env bash
# Copy just the runtime dependencies to exercise relocation and module loading.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/home" DOTFILES_DIR="$work/clean checkout" XDG_STATE_HOME="$work/state"
export DRY_RUN=false STOW_ADOPT=false
mkdir -p "$HOME" "$DOTFILES_DIR/zsh"
cp -R "$root/scripts" "$root/restore-dotfiles.sh" "$root/backup-dotfiles.sh" "$root/restore_packages.sh" "$DOTFILES_DIR/"
echo fixture > "$DOTFILES_DIR/zsh/.zshrc"
cd "$work"
# shellcheck source=scripts/lib/platform.sh
source "$DOTFILES_DIR/scripts/lib/platform.sh"
# shellcheck source=scripts/lib/logging.sh
source "$DOTFILES_DIR/scripts/lib/logging.sh"
for pair in dnf5:fedora dnf:fedora yum:rpm apt-get:debian zypper:opensuse pacman:arch brew:mac; do
  [[ $(detect_os "${pair%:*}") == "${pair#*:}" ]]
done
[[ $(XDG_CURRENT_DESKTOP=ubuntu:GNOME detect_de) == gnome ]]
# shellcheck disable=SC2088  # The output must contain a literal tilde.
[[ $(NO_EMOJI=true format_message "✅$HOME/file") == '~/file' ]]
[[ $(NO_EMOJI=false format_message "✅$HOME/file") == '✅~/file' ]]
log_warn warning >stdout 2>stderr
[[ ! -s stdout && $(cat stderr) == '[WARN] warning' ]]
for cmd in backup-dotfiles restore-dotfiles restore_packages; do
  bash "$DOTFILES_DIR/$cmd.sh" --help >/dev/null
done
run() { bash "$DOTFILES_DIR/restore-dotfiles.sh" --only stow "$@" >log; }
run --dry-run
grep -q 'stow -d ' log
[[ ! -e $HOME/.zshrc && ! -e $XDG_STATE_HOME ]]
run
run --resume
grep -q 'Skipping completed section stow' log
echo '# module update' >> "$DOTFILES_DIR/scripts/restore/stow.sh"
run --resume
grep -q 'Succeeded: stow' log
# A fresh export or a restore of an old dump must drop obsolete launcher metadata.
cat > legacy <<'DATA'
[org/gnome/desktop/notifications]
application-children=['before', 'docker-desktop', 'after']
[org/gnome/desktop/notifications/application/docker-desktop]
application-id='docker-desktop.desktop'
[org/gnome/shell]
app-picker-layout=[{'docker-desktop.desktop': <{'position': <13>}>, 'keep.desktop': <{'position': <14>}>}]
favorite-apps=['keep.desktop', 'docker-desktop.desktop']
DATA
python3 -I "$DOTFILES_DIR/scripts/desktop-settings.py" filter gnome legacy > filtered
if grep -q docker-desktop filtered; then exit 1; fi
grep -Fq "['before', 'after']" filtered
grep -Fq "app-picker-layout=[{'keep.desktop': <{'position': <14>}>}]" filtered
grep -Fq "favorite-apps=['keep.desktop']" filtered
echo "Platform, logging, relocation, checkpoint and desktop cleanup checks passed."
