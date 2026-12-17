#!/usr/bin/env bash
# Shared by all three entry points, including restores before cloning.
acquire_dotfiles_lock() {
  local dir="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
  [[ $DRY_RUN != true ]] || return 0
  (umask 077; mkdir -p "$dir") || return 1
  exec 9>>"$dir/operation.lock" || return 1
  if command -v flock >/dev/null; then
    flock -n 9 && return 0
  else
    # BSD/macOS may lack the flock CLI. The open file description stays in Bash.
    python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)' && return 0
  fi
  echo "[ERROR] Cannot acquire dotfiles lock. Another backup or restore may be running." >&2
  return 75
}
