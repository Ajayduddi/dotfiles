#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# --- Install required tools (stow + zsh) ---
install_tools() {
  case "$PACKAGE_MANAGER" in
    apt-get)
      run_or_preview sudo apt-get update
      run_or_preview sudo apt-get install -y stow zsh ;;
    dnf5|dnf|yum) run_or_preview sudo "$PACKAGE_MANAGER" -y install stow zsh ;;
    pacman) run_or_preview sudo pacman -Sy --noconfirm stow zsh ;;
    zypper) run_or_preview sudo zypper install -y stow zsh ;;
    brew) run_or_preview brew install stow zsh ;;
    *) warn "Manual install of stow and zsh required on $OS_ID" ;;
  esac
}

# Ensure required runtime/tooling is available; warn/continue when allowed.
ensure_homebrew_runtime() {
  # Refresh PATH for common Homebrew install locations in the current shell.
  refresh_homebrew_path() {
    [[ "$DRY_RUN" == true ]] && return 0
    local hb_path
    for hb_path in /opt/homebrew/bin /usr/local/bin; do
      [[ -d "$hb_path" ]] || continue
      case ":$PATH:" in
        *":$hb_path:"*) ;;
        *) export PATH="$hb_path:$PATH" ;;
      esac
    done
  }

  [[ "$OS_ID" == "mac" ]] || return 0

  if command -v brew >/dev/null 2>&1; then
    log_ok "homebrew already installed"
    return 0
  fi

  log_info "homebrew not found; attempting bootstrap install"
  NONINTERACTIVE=1 verified_install homebrew || return 1
  [[ $DRY_RUN != true ]] || return 0

  refresh_homebrew_path

  if command -v brew >/dev/null 2>&1; then
    log_ok "homebrew installed"
  else
    warn "homebrew still unavailable; continuing without brew bootstrap"
  fi
}

# Ensure required runtime/tooling is available; warn/continue when allowed.
ensure_starship_runtime() {
  # Refresh PATH so freshly installed starship is discoverable in this shell.
  refresh_starship_path() {
    [[ "$DRY_RUN" == true ]] && return 0
    case ":$PATH:" in
      *":$HOME/.local/bin:"*) ;;
      *) export PATH="$HOME/.local/bin:$PATH" ;;
    esac
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_starship_pkg() {
    if [[ "$DRY_RUN" == true ]]; then
      case "$OS_ID" in
        debian) log_dry "sudo apt-get update && sudo apt-get install -y starship" ;;
        fedora|rpm)             log_dry "sudo $PACKAGE_MANAGER -y install starship" ;;
        arch)               log_dry "sudo pacman -Sy --noconfirm starship" ;;
        opensuse)           log_dry "sudo zypper install -y starship" ;;
        mac)                log_dry "brew install starship" ;;
        *)                  log_dry "Install starship via package manager (unsupported OS '$OS_ID')" ;;
      esac
      return 0
    fi

    case "$OS_ID" in
      debian)
        sudo apt-get update || warn "apt-get update failed while installing starship"
        sudo apt-get install -y starship || warn "apt-get install starship failed"
        ;;
      fedora|rpm)
        sudo "$PACKAGE_MANAGER" -y install starship || warn "dnf install starship failed"
        ;;
      arch)
        sudo pacman -Sy --noconfirm starship || warn "pacman install starship failed"
        ;;
      opensuse)
        sudo zypper install -y starship || warn "zypper install starship failed"
        ;;
      mac)
        brew install starship || warn "brew install starship failed"
        ;;
      *)
        warn "Unknown OS; cannot install starship via package manager"
        ;;
    esac
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_starship_fallback() {
    if [[ $DRY_RUN != true ]]; then mkdir -p "$HOME/.local/bin" || return 1; fi
    verified_install starship -y -b "$HOME/.local/bin" || return 1
    refresh_starship_path
    return 0
  }

  if command -v starship >/dev/null 2>&1; then
    log_ok "starship already installed"
    return 0
  fi

  log_info "starship not found; attempting package-manager install"
  install_starship_pkg
  if [[ $DRY_RUN == true ]]; then
    log_dry "If unavailable, verify and run the pinned Starship installer"
    return 0
  fi
  refresh_starship_path

  if command -v starship >/dev/null 2>&1; then
    log_ok "starship installed"
    return 0
  fi

  log_info "starship package install unavailable/failed; attempting official installer fallback"
  install_starship_fallback || true
  refresh_starship_path

  if command -v starship >/dev/null 2>&1; then
    log_ok "starship installed"
  else
    warn "starship not installed; continuing without starship binary"
  fi
}

restore_tools() {
  ensure_homebrew_runtime
  if ! command -v stow >/dev/null 2>&1 || ! command -v zsh >/dev/null 2>&1; then
    install_tools
    if [[ "$DRY_RUN" != true ]]; then
      if ! command -v stow >/dev/null 2>&1; then
        log_error "stow not installed; please install manually"
        exit 1
      fi
      if ! command -v zsh >/dev/null 2>&1; then
        warn "zsh not installed; some features may not work"
      fi
    fi
  fi
  ensure_starship_runtime
}
