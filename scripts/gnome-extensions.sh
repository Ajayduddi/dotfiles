#!/usr/bin/env bash
# Run as the desktop user. Keep the extension inventory separate from Stow.
set -euo pipefail
# shellcheck source=scripts/lib/logging.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/logging.sh"
dir="${DOTFILES_DIR:-$HOME/.dotfiles}/non_stow/gnome"
dry=${DRY_RUN:-false}
user_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions"

incomplete=false
warn() { incomplete=true; log_warn "$*"; }

backup() {
  if [[ $dry == true ]]; then
    log_dry "Export user, system and enabled extension UUIDs to $dir"
    return
  fi
  mkdir -p "$dir"
  tmp=$(mktemp -d "$dir/.extensions.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  # Stage all queries before replacing any list. A missing Shell bus is common over SSH.
  gnome-extensions list --user | LC_ALL=C sort -u > "$tmp/extensions.txt"
  gnome-extensions list --system | LC_ALL=C sort -u > "$tmp/extensions-system.txt"
  gnome-extensions list --enabled | LC_ALL=C sort -u > "$tmp/extensions-enabled.txt"
  for metadata in "$user_dir"/*/metadata.json; do
    [[ -f $metadata ]] || continue
    uuid=${metadata%/*}
    if ! grep -Fxq -- "${uuid##*/}" "$tmp/extensions.txt"; then
      warn "Shell has not registered ${uuid##*/}. Log out and back in before backing up."
      exit 1
    fi
  done
  mv "$tmp"/*.txt "$dir/"
  log_ok "Saved GNOME extension lists in $dir"
}

ensure_gext() {
  export PATH="$HOME/.local/bin:$PATH"
  command -v gext >/dev/null && return 0
  if command -v uv >/dev/null; then
    uv tool install gnome-extensions-cli || return 1
  elif command -v pipx >/dev/null; then
    pipx install gnome-extensions-cli || return 1
  else
    return 1
  fi
  command -v gext >/dev/null
}

restore() {
  local phase=$1 uuid action installed enabled file
  [[ -f $dir/extensions.txt ]] || return 0
  for file in extensions.txt extensions-system.txt extensions-enabled.txt; do
    if [[ ! -r $dir/$file ]] || grep -Evq '^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*@[a-zA-Z0-9_.+-]+$' "$dir/$file"; then
      warn "Missing or invalid $file. Skipping extension changes."
      return 1
    fi
  done
  installed=$(gnome-extensions list)
  if [[ $phase == install ]]; then
    while IFS= read -r uuid; do
      grep -Fxq -- "$uuid" <<< "$installed" ||
        warn "Missing system extension $uuid. Install it with your distribution's package manager."
    done < "$dir/extensions-system.txt"
    while IFS= read -r uuid; do
      if grep -Fxq -- "$uuid" <<< "$installed" || [[ -f $user_dir/$uuid/metadata.json ]]; then
        continue
      fi
      # gext's filesystem backend uses this fixed path and can replace a target directory.
      if [[ $user_dir != "$HOME/.local/share/gnome-shell/extensions" || -e $user_dir/$uuid || -L $user_dir/$uuid ]]; then
        warn "Check the extension path for $uuid manually. Skipping installation."
        continue
      fi
      if [[ $dry == true ]]; then
        log_dry "Ensure gext is installed and run gext -F install $uuid"
      elif ! ensure_gext; then
        warn "Install uv or pipx, or install gnome-extensions-cli manually."
        return 1
      # Isolate gext's automatic enable and Shell restart. State is applied separately.
      elif ! GSETTINGS_BACKEND=memory DBUS_SESSION_BUS_ADDRESS=disabled: gext -F install "$uuid" ||
           [[ ! -f $user_dir/$uuid/metadata.json ]]; then
        warn "Could not install $uuid. Check compatibility and network access."
      fi
    done < "$dir/extensions.txt"
    return 0
  fi

  enabled=$(gnome-extensions list --enabled)
  while IFS= read -r uuid; do
    if ! grep -Fxq -- "$uuid" <<< "$installed"; then
      warn "Shell does not see $uuid yet. After installation, log back in and rerun the state step."
      continue
    fi
    if grep -Fxq -- "$uuid" "$dir/extensions-enabled.txt"; then
      grep -Fxq -- "$uuid" <<< "$enabled" && continue
      action=enable
    else
      grep -Fxq -- "$uuid" <<< "$enabled" || continue
      action=disable
    fi
    if [[ $dry == true ]]; then
      log_dry "gnome-extensions $action $uuid"
    else
      gnome-extensions "$action" "$uuid" || warn "Could not $action $uuid"
    fi
  done < <(cat "$dir/extensions.txt" "$dir/extensions-system.txt")
}

case ${1:-} in
  backup) backup ;;
  install|state) restore "$1" ;;
  *) echo "Usage: $0 backup|install|state" >&2; exit 2 ;;
esac

# An incomplete restore must remain eligible for --resume after login.
[[ $incomplete == false || $dry == true ]]
