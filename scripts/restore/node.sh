#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# Restore saved state/artifacts back onto the current system.
restore_node() {
  local base="$NON_STOW_DIR/dev/node"
  local versions="$base/node-installed-versions.txt"
  local npmlist="$base/npm-global-packages.txt"
  local current_version_file="$base/node-current-version.txt"

  if [[ ! -s $versions && ! -s $npmlist && ! -s $current_version_file ]]; then skip "No Node backup"; fi
  install_nvm() {
    if command -v nvm >/dev/null 2>&1; then
      log_info "nvm already installed."
      return 0
    fi

    verified_install nvm
  }

  # Source NVM scripts when available so `nvm` commands work in-process.
  source_nvm_if_present() {
    export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
    if [[ $DRY_RUN != true && -s $NVM_DIR/nvm.sh ]]; then
      # shellcheck disable=SC1091
      . "$NVM_DIR/nvm.sh" --no-use
    fi
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_node_version() { # version (optional)
    local ver="${1:-}"
    local asdf_ver=""
    [[ -n "$ver" ]] && asdf_ver="${ver#v}"

    if [[ "$DRY_RUN" == true ]]; then
      if command -v nvm >/dev/null 2>&1; then
        if [[ -n "$ver" ]]; then
          log_dry "nvm install $ver"
        else
          log_dry "nvm install --lts"
        fi
      elif command -v fnm >/dev/null 2>&1; then
        if [[ -n "$ver" ]]; then
          log_dry "fnm install $ver"
        else
          log_dry "fnm install --lts"
        fi
      elif command -v asdf >/dev/null 2>&1; then
        if [[ -n "$asdf_ver" ]]; then
          log_dry "asdf plugin add nodejs && asdf install nodejs $asdf_ver"
        else
          log_dry "asdf plugin add nodejs && asdf install nodejs latest"
        fi
      else
        log_dry "Install Node runtime (manager not currently detected; nvm/fnm/asdf)"
      fi
      return 0
    fi

    if command -v nvm >/dev/null 2>&1; then
      if [[ -n "$ver" ]]; then
        nvm install "$ver" || warn "nvm install $ver failed"
      else
        nvm install --lts || warn "nvm install --lts failed"
      fi
    elif command -v fnm >/dev/null 2>&1; then
      if [[ -n "$ver" ]]; then
        fnm install "$ver" || warn "fnm install $ver failed"
      else
        fnm install --lts || warn "fnm install --lts failed"
      fi
    elif command -v asdf >/dev/null 2>&1; then
      asdf plugin add nodejs >/dev/null 2>&1 || true
      if [[ -n "$asdf_ver" ]]; then
        asdf install nodejs "$asdf_ver" || warn "asdf install $asdf_ver failed"
      else
        asdf install nodejs latest || warn "asdf install latest failed"
      fi
    else
      warn "No Node version manager (nvm/fnm/asdf) found to install Node"
      return 1
    fi
    return 0
  }

  local wanted="" ver current installed spec
  if [[ -s $current_version_file ]]; then wanted=$(head -n 1 "$current_version_file"); fi
  current=$(node -v 2>/dev/null || true)
  if [[ -s $versions || -z $current || ( -n $wanted && ${current#v} != "${wanted#v}" ) ]]; then
    source_nvm_if_present
    if [[ -s $versions ]]; then
      while IFS= read -r ver || [[ -n $ver ]]; do
        [[ -z $ver || $ver == '#'* || ${ver#v} == "${wanted#v}" ]] && continue
        ensure_node_version "$ver"
      done < "$versions"
    fi
    if [[ -n $wanted && $(node -v 2>/dev/null || true) != "v${wanted#v}" ]]; then
      ensure_node_version "$wanted"
      if [[ $DRY_RUN == true ]]; then log_dry "Use Node $wanted for global packages"
      elif command -v nvm >/dev/null; then nvm use "$wanted"
      elif command -v fnm >/dev/null; then
        # Use fnm's environment only for this restore section.
        local fnm_env
        fnm_env=$(fnm env --shell bash)
        eval "$fnm_env"
        fnm use "$wanted"
      elif command -v asdf >/dev/null; then export ASDF_NODEJS_VERSION="${wanted#v}"; fi
    elif [[ -z $current && -z $wanted ]]; then
      ensure_node_manager
      install_node_version ""
    fi
  fi
  if [[ $DRY_RUN != true && -n $wanted && $(node -v) != "v${wanted#v}" ]]; then
    warn "Node $wanted is not active. Skipping global packages."; return 1
  fi
  [[ -s $npmlist ]] || return 0
  installed=""
  if command -v npm >/dev/null && command -v node >/dev/null; then
    installed=$(npm ls -g --depth=0 --json | node -e '
      const deps=JSON.parse(require("fs").readFileSync(0,"utf8")).dependencies || {};
      for (const [name,pkg] of Object.entries(deps)) console.log(name+"@"+pkg.version)')
  fi
  while IFS= read -r spec || [[ -n $spec ]]; do
    [[ -z $spec || $spec == '#'* ]] && continue
    if [[ ! $spec =~ ^(@[a-zA-Z0-9_.-]+/)?[a-zA-Z0-9_][a-zA-Z0-9_.-]*(@[a-zA-Z0-9.+_-]+)?$ ]]; then
      warn "Invalid npm entry $spec"; continue
    fi
    if grep -Fxq -- "$spec" <<< "$installed" ||
       grep -Fxq -- "$spec" < <(awk '{sub(/@[^@]*$/, ""); print}' <<< "$installed"); then
      log_info "Already installed: $spec"; continue
    fi
    if [[ $DRY_RUN == true ]]; then log_dry "npm install -g $spec"
    else npm install -g "$spec" </dev/null || warn "Cannot install $spec"; fi
  done < "$npmlist"
}

ensure_node_manager() {
  if ! command -v nvm >/dev/null && ! command -v fnm >/dev/null && ! command -v asdf >/dev/null; then
    install_nvm
    source_nvm_if_present
  fi
}

ensure_node_version() {
  local v=${1#v}
  [[ $v =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] || { warn "Invalid Node version $1"; return 1; }
  if [[ $(node -v 2>/dev/null || true) == "v$v" ||
        -x ${NVM_DIR:-$HOME/.nvm}/versions/node/v$v/bin/node ||
        -x ${FNM_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/fnm}/node-versions/v$v/installation/bin/node ||
        -x $HOME/.fnm/node-versions/v$v/installation/bin/node ||
        -x ${ASDF_DATA_DIR:-$HOME/.asdf}/installs/nodejs/$v/bin/node ]]; then
    log_info "Node $v already installed"
  else
    ensure_node_manager
    install_node_version "v$v"
  fi
}
