#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# Return computed metadata or resolved paths needed by later stages.
get_current_login_shell() {
  if command -v getent >/dev/null 2>&1; then
    getent passwd "$USER" | cut -d: -f7
    return 0
  fi
  if command -v dscl >/dev/null 2>&1; then
    dscl . -read "/Users/$USER" UserShell 2>/dev/null | awk '{print $2}'
    return 0
  fi
  printf '%s\n' "${SHELL:-}"
}

restore_shell() {
  if command -v zsh >/dev/null 2>&1; then
    CURRENT_SHELL=$(get_current_login_shell)
    ZSH_PATH=$(command -v zsh)
    if [[ "$CURRENT_SHELL" != "$ZSH_PATH" ]]; then
      if [[ "$DRY_RUN" == true ]]; then
        log_dry "chsh -s $ZSH_PATH"
        log_info "Please log out/in to activate zsh"
      else
        if chsh -s "$ZSH_PATH"; then log_info "Log out and back in to activate Zsh"; else warn "chsh failed"; fi
      fi
    fi
  else
    warn "Zsh is not installed. Skipping shell change."
  fi
}
