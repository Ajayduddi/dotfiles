#!/usr/bin/env bash
# Dotfiles restore script using a stow-first workflow and non_stow restore artifacts.
# Reuse local files, bootstrap missing tools, then restore selected sections.
# Safety model: supports --dry-run and defaults to warning/continue except for critical restore prerequisites.

set -euo pipefail
umask 077

# Minimal emoji output (set NO_EMOJI=true to strip icons)
NO_EMOJI=${NO_EMOJI:-true}
# Strip emoji characters from log text when NO_EMOJI mode is enabled.
strip_emojis() { sed -E 's/(✅|🔍|⚠️|❌|🟡|📝|🔧|💾|📦|🖥️|🚀|🌐|🗄️|🔒|🔗|🔄|➡️|🐱|☕|🛠️|📁|🔌|🛡️|🧪|🔎|📊|🧹|🟢|🟠|🔵)//g'; }
# Wrap builtin echo to support emoji filtering and -n/-e flag handling.
echo() {
  local newline=true; local enable_escape=false; local args=()
  while [[ $# -gt 0 ]]; do case "$1" in -n) newline=false;; -e) enable_escape=true;; *) args+=("$1");; esac; shift; done
  local msg="${args[*]}"
  if [[ "$NO_EMOJI" = "true" ]]; then msg=$(printf "%s" "$msg" | strip_emojis); fi
  if $enable_escape; then if $newline; then builtin echo -e "$msg"; else builtin echo -ne "$msg"; fi
  elif $newline; then builtin echo "$msg"; else builtin echo -n "$msg"; fi
}

# --- Defaults / Config (can override with env) ---
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.dotfiles}"
REPO_URL="${REPO_URL:-https://github.com/Ajayduddi/dotfiles.git}"
DEFAULT_BRANCH="${BRANCH:-linux_stow}"
NON_STOW_DIR="$DOTFILES_DIR/non_stow"
DRY_RUN=${DRY_RUN:-false}
STOW_ADOPT=${STOW_ADOPT:-false}
BACKUP_DIR="${BACKUP_DIR:-$HOME/.dotfiles_backup}"
SKIP_RECLONE=${SKIP_RECLONE:-false}
RESUME=false
SELECTED=""
verified_install() {
  DRY_RUN="$DRY_RUN" bash "$(dirname "${BASH_SOURCE[0]}")/scripts/verified-installer.sh" "$@"
}
SECTIONS="lerd tools docker stow shell flatpak python uv pipx node bun rust desktop"
STOW_PACKAGES="bash config fonts git icons nano ranger starship themes tmux zsh"
if [[ $(uname -s) == Linux ]]; then STOW_PACKAGES+=" docker"; fi
STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/restore"
WARNED=false

show_help() {
  cat <<EOF
Usage: bash restore-dotfiles.sh [--dry-run|-n] [--only LIST] [--resume] [--skip-reclone]
Existing checkouts are always reused. A missing or empty target is cloned.
  --only LIST     Comma-separated or repeated, defaults to all sections
                  $SECTIONS
  --resume        Skip previously successful sections with unchanged inputs
  --skip-reclone  Require an existing local directory, never clone
  --dry-run, -n   Preview without applying changes or writing checkpoints
  --help, -h      Show this help

DOTFILES_DIR defaults to ~/.dotfiles. REPO_URL and BRANCH select the initial clone.
STOW_ADOPT=true backs up conflicts under BACKUP_DIR (default ~/.dotfiles_backup)
before adoption. DRY_RUN=true and SKIP_RECLONE=true mirror their flags.
Flatpak and developer restores check Lerd first, even with --resume.
Linux: --only docker sets up Docker CLI, Compose and Buildx over rootless Podman.
System package lists are handled separately by restore_packages.sh.
EOF
}

parse_args() {
  local list name
  while (($#)); do
    case "$1" in
      --dry-run|-n) DRY_RUN=true ;;
      --skip-reclone) SKIP_RECLONE=true ;;
      --resume) RESUME=true ;;
      --only|--only=*)
        if [[ $1 == --only ]]; then shift; list=${1:-}; else list=${1#*=}; fi
        [[ $list =~ ^[a-z]+(,[a-z]+)*$ ]] || { err "Expected --only SECTION[,SECTION...]"; exit 2; }
        for name in ${list//,/ }; do
          [[ " $SECTIONS " == *" $name "* ]] || { err "Unknown section $name. Choose from $SECTIONS"; exit 2; }
          SELECTED+=" $name"
        done ;;
      --help|-h) show_help; exit 0 ;;
      *) err "Unknown option: $1"; exit 2 ;;
    esac
    shift
  done
}

# --- Logging helpers ---
format_path() { # path
  local p="${1:-}"
  local df="${DOTFILES_DIR:-$HOME/.dotfiles}"
  # shellcheck disable=SC2088
  local home_prefix='~/'
  [[ -z "$p" ]] && { printf '%s\n' "$p"; return 0; }
  case "$p" in
    "$df"/*) p="${p#"$df"/}" ;;
    "$HOME"/*) p="${home_prefix}${p#"$HOME"/}" ;;
    "$HOME") p="~" ;;
  esac
  printf '%s\n' "$p"
}

# Normalize a log message and shorten embedded filesystem paths.
format_message() { # message
  local msg="$*"
  local df="${DOTFILES_DIR:-$HOME/.dotfiles}"
  # shellcheck disable=SC2088
  local home_token='~'
  # shellcheck disable=SC2088
  local home_slash_token='~/'
  msg="${msg//"$df/"/}"
  msg="${msg//"$HOME/"/$home_slash_token}"
  msg="${msg//"$HOME"/$home_token}"
  printf '%s\n' "$msg"
}

# Emit a formatted log line for status, warnings, errors, or dry-run output.
log()     { echo "[INFO] $(format_message "$*")"; }
# Emit a structured log line for this severity level.
log_ok()  { echo "[OK] $(format_message "$*")"; }
# Emit a formatted log line for status, warnings, errors, or dry-run output.
warn() { WARNED=true; echo "[WARN] $(format_message "$*")" >&2; }
skip() { log "Skipped: $*"; exit 20; }
# Emit a formatted log line for status, warnings, errors, or dry-run output.
err()     { echo "[ERROR] $*"; }
# Emit a formatted log line for status, warnings, errors, or dry-run output.
would()   { echo "[DRY] $(format_message "$*")"; }
# Print a section header to group output by execution stage.
section() { echo "[INFO] ===== $* ====="; }

parse_args "$@"

# Detect OS and DE
_detect_os() {
  if [[ "$(uname -s 2>/dev/null || true)" == "Darwin" ]]; then echo mac; return; fi
  if command -v dnf5 >/dev/null 2>&1; then echo fedora; return; fi
  if command -v dnf >/dev/null 2>&1; then echo fedora; return; fi
  if command -v apt-get >/dev/null 2>&1; then
    if [[ -r /etc/os-release ]]; then
      # shellcheck disable=SC1091
      . /etc/os-release
      case "${ID:-}" in
        kali) echo kali; return ;;
        ubuntu) echo ubuntu; return ;;
        debian) echo debian; return ;;
      esac
      case "${ID_LIKE:-}" in
        *debian*) echo debian; return ;;
      esac
    fi
    echo debian; return
  fi
  if command -v pacman >/dev/null 2>&1; then echo arch; return; fi
  if command -v zypper >/dev/null 2>&1; then echo opensuse; return; fi
  if command -v brew >/dev/null 2>&1; then echo mac; return; fi
  echo unknown
}
# Detect the current desktop environment to select DE-specific restore steps.
_detect_de() {
  local de="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-${GDMSESSION:-unknown}}}"
  de=$(printf '%s' "$de" | tr '[:upper:]' '[:lower:]')
  case "$de" in
    *gnome*) echo gnome ;;
    *plasma*|*kde*) echo kde ;;
    *xfce*) echo xfce ;;
    *mate*) echo mate ;;
    *cinnamon*) echo cinnamon ;;
    *cosmic*) echo cosmic ;;
    *) echo unknown ;;
  esac
}
OS_ID=$(_detect_os)
# trim whitespace (safety: some environments concat IDs or include extra chars)
OS_ID=${OS_ID//[[:space:]]/}
DE_ID=$(_detect_de)
section "Startup"
log "os: $OS_ID"
log "desktop: $DE_ID"
log "mode: $([[ "$DRY_RUN" == true ]] && echo dry-run || echo apply)"
log "skip-reclone: $SKIP_RECLONE"

# Never replace an existing checkout, index or working tree.
if [[ -d $DOTFILES_DIR && -n $(ls -A "$DOTFILES_DIR") ]]; then
  log "Using existing files in $DOTFILES_DIR"
elif [[ $SKIP_RECLONE == true ]]; then
  err "Local dotfiles unavailable at $DOTFILES_DIR"
  exit 1
elif [[ $DRY_RUN == true ]]; then
  would "Clone $REPO_URL branch $DEFAULT_BRANCH to $DOTFILES_DIR. Preview again after cloning."
  exit 0
else
  git clone --branch "$DEFAULT_BRANCH" -- "$REPO_URL" "$DOTFILES_DIR"
fi
# Bootstrap tools installed for this user are also visible in later sections.
export PATH="$PATH:$HOME/.local/bin:$HOME/.bun/bin:$HOME/.cargo/bin"
if [[ $OS_ID == mac ]]; then export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"; fi

# --- Install required tools (stow + zsh) ---
install_tools() {
  log "Installing stow and zsh on $OS_ID"
  case "$OS_ID" in
    debian|ubuntu|kali)
      sudo apt-get update
      sudo apt-get install -y stow zsh
      ;;
    fedora)
      sudo dnf -y install stow zsh
      ;;
    arch)
      sudo pacman -Sy --noconfirm stow zsh
      ;;
    opensuse)
      sudo zypper install -y stow zsh
      ;;
    mac)
      brew install stow zsh || true
      ;;
    *)
      warn "Unknown OS; manual install of stow and zsh required"
      ;;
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

  log "homebrew not found; attempting bootstrap install"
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
        debian|ubuntu|kali) would "sudo apt-get update && sudo apt-get install -y starship" ;;
        fedora)             would "sudo dnf -y install starship" ;;
        arch)               would "sudo pacman -Sy --noconfirm starship" ;;
        opensuse)           would "sudo zypper install -y starship" ;;
        mac)                would "brew install starship" ;;
        *)                  would "Install starship via package manager (unsupported OS '$OS_ID')" ;;
      esac
      return 0
    fi

    case "$OS_ID" in
      debian|ubuntu|kali)
        sudo apt-get update || warn "apt-get update failed while installing starship"
        sudo apt-get install -y starship || warn "apt-get install starship failed"
        ;;
      fedora)
        sudo dnf -y install starship || warn "dnf install starship failed"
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

  log "starship not found; attempting package-manager install"
  install_starship_pkg
  refresh_starship_path

  if command -v starship >/dev/null 2>&1; then
    log_ok "starship installed"
    return 0
  fi

  log "starship package install unavailable/failed; attempting official installer fallback"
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
    if [[ "$DRY_RUN" == true ]]; then
      would "Install stow and zsh"
    else
      install_tools
      if ! command -v stow >/dev/null 2>&1; then
        err "stow not installed; please install manually"
        exit 1
      fi
      if ! command -v zsh >/dev/null 2>&1; then
        warn "zsh not installed; some features may not work"
      fi
    fi
  fi
  ensure_starship_runtime
}

# A conflicting file can replace the repository copy during adoption. Preserve both.
backup_conflicts() {
  local package=$1 source rel target side path
  local root="$DOTFILES_DIR/$package"
  [[ -n $adoption_dir ]] || {
    mkdir -p "$BACKUP_DIR" || return 1
    adoption_dir=$(mktemp -d "$BACKUP_DIR/stow.XXXXXXXX") || return 1
    log "Stow backup: $adoption_dir"
  }
  find "$root" -mindepth 1 -print0 > "$adoption_dir/paths" || return 1
  while IFS= read -r -d '' source; do
    rel=${source#"$root/"}
    target="$HOME/$rel"
    [[ -e $target || -L $target ]] || continue
    [[ -L $target && $target -ef $source ]] && continue
    if [[ -d $source && ! -L $source ]]; then
      if [[ -d $target && ! -L $target ]]; then continue; fi
      warn "Unexpected directory conflict at $target"
      return 1
    fi
    if [[ -d $target || -L $target || ! -f $target ]]; then
      warn "Refusing to adopt non-regular target $target"
      return 1
    fi
    [[ $target -ef $source ]] && continue
    for side in home repo; do
      path="$adoption_dir/$side/$package/$rel"
      mkdir -p "$(dirname "$path")" || return 1
      if [[ $side == home ]]; then
        cp -a "$target" "$path" || return 1
      else
        cp -a "$source" "$path" || return 1
      fi
    done
  done < "$adoption_dir/paths"
  rm -f "$adoption_dir/paths"
}

restore_stow() {
  local p adoption_dir="" count=0
  local opts=()
  if [[ $STOW_ADOPT == true ]]; then opts+=(--adopt); fi
  for p in $STOW_PACKAGES; do
    [[ -d "$DOTFILES_DIR/$p" && ! -L "$DOTFILES_DIR/$p" ]] || continue
    count=$((count + 1))
    # Never adopt registry credentials or fold the whole Docker directory.
    if [[ $p == docker ]]; then
      if [[ " $SELECTED " == *" stow "* && " $SELECTED " != *" docker "* ]]; then
        restore_docker --stow-only
      fi
      continue
    fi
    if [[ $DRY_RUN == true ]]; then
      if [[ $STOW_ADOPT == true ]]; then would "Back up conflicts for $p under $BACKUP_DIR"; fi
      would "stow -d $DOTFILES_DIR ${opts[*]:+--adopt }-R -t $HOME $p"
      continue
    fi
    if [[ $STOW_ADOPT == true ]] && ! backup_conflicts "$p"; then
      warn "Backup failed. Refusing adoption for $p."
      return 1
    fi
    stow -d "$DOTFILES_DIR" "${opts[@]}" -R -t "$HOME" "$p" || warn "Stow failed for $p"
  done
  if (( count == 0 )); then skip "No Stow packages found"; fi
}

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

# Sync a source tree to destination with rsync first, then cp -a fallback.
sync_tree_with_fallback() { # src dst label
  local src="$1" dst="$2" label="$3"
  if [[ "$DRY_RUN" == true ]]; then
    would "rsync -a '$src/' '$dst/'  # $label"
    would "cp -a '$src/.' '$dst/'    # fallback if rsync missing"
    return 0
  fi
  mkdir -p "$dst"
  if command -v rsync >/dev/null 2>&1; then
    if ! rsync -a "$src/" "$dst/"; then
      warn "$label: rsync failed; trying cp -a fallback"
      cp -a "$src/." "$dst/" || warn "$label: cp fallback failed"
    fi
  else
    cp -a "$src/." "$dst/" || warn "$label: cp fallback failed"
  fi
}

restore_shell() {
  if command -v zsh >/dev/null 2>&1; then
    CURRENT_SHELL=$(get_current_login_shell)
    ZSH_PATH=$(command -v zsh)
    if [[ "$CURRENT_SHELL" != "$ZSH_PATH" ]]; then
      if [[ "$DRY_RUN" == true ]]; then
        would "chsh -s $ZSH_PATH"
        log "Please log out/in to activate zsh"
      else
        if chsh -s "$ZSH_PATH"; then log "Log out and back in to activate Zsh"; else warn "chsh failed"; fi
      fi
    fi
  else
    warn "Zsh is not installed. Skipping shell change."
  fi
}

restore_lerd() {
  DRY_RUN="$DRY_RUN" bash "$(dirname "${BASH_SOURCE[0]}")/scripts/ensure-lerd.sh"
}

restore_docker() {
  [[ $(uname -s) == Linux ]] || skip "Podman Docker setup is Linux-only"
  local helper
  helper="$(dirname "${BASH_SOURCE[0]}")/scripts/docker-podman.sh"
  DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" BACKUP_DIR="$BACKUP_DIR" bash "$helper" "$@"
}

# Bootstrap only managers with a nonempty inventory in a selected section.
ensure_inventory_manager() {
  local manager=$1 cmd=()
  command -v "$manager" >/dev/null && return 0
  case "$OS_ID" in
    fedora) cmd=(sudo dnf install -y) ;;
    debian|ubuntu|kali) cmd=(sudo apt-get install -y) ;;
    arch) cmd=(sudo pacman -S --needed --noconfirm) ;;
    opensuse) cmd=(sudo zypper install -y) ;;
    mac) if [[ $manager != flatpak ]]; then cmd=(brew install); fi ;;
  esac
  if (( ${#cmd[@]} == 0 )); then
    warn "Install $manager before restoring this inventory"
    return 1
  fi
  if [[ $DRY_RUN == true ]]; then
    would "${cmd[*]} $manager"
  elif ! "${cmd[@]}" "$manager" || ! command -v "$manager" >/dev/null; then
    warn "Cannot bootstrap $manager. Install it manually and retry with --resume."
    return 1
  fi
}

restore_flatpak() {
  local file="$NON_STOW_DIR/packages/flatpak-apps.tsv" ref origin scope extra flag installed
  [[ -s $file ]] || skip "No Flatpak apps"
  ensure_inventory_manager flatpak
  installed=""
  if command -v flatpak >/dev/null; then
    installed=$(flatpak list --app --columns=ref,installation)
  fi
  while IFS=$'\t' read -r ref origin scope extra || [[ -n $ref ]]; do
    [[ -z $ref || $ref == '#'* ]] && continue
    if [[ ! $ref =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]+/[a-zA-Z0-9_]+/[a-zA-Z0-9_.-]+$ ||
          ! $origin =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ || ! $scope =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ || -n $extra ]]; then
      warn "Invalid Flatpak record for $ref"; continue
    fi
    if grep -Fxq -- "$ref"$'\t'"$scope" <<< "$installed"; then
      log "Already installed: $ref ($scope)"; continue
    fi
    case $scope in
      user|system) flag="--$scope" ;;
      *) flag="--installation=$scope" ;;
    esac
    if [[ $DRY_RUN == true ]]; then would "flatpak install $flag -y $origin $ref"
    else flatpak install "$flag" -y "$origin" "$ref" </dev/null || warn "Cannot install $ref. Check remote $origin ($scope)."; fi
  done < "$file"
}

restore_python_tools() {
  local manager=$1 file="$NON_STOW_DIR/dev/python/$1-tools.txt" installed spec name
  [[ -s $file ]] || skip "No $manager tools"
  ensure_inventory_manager "$manager"
  if ! command -v "$manager" >/dev/null; then
    installed=""
  elif [[ $manager == uv ]]; then
    installed=$(uv tool list --color never | awk '$2 ~ /^v[0-9]/ {print $1 "==" substr($2,2)}')
  else
    installed=$(pipx list --json | python3 -c '
import json, sys
for item in json.load(sys.stdin)["venvs"].values():
    pkg = item["metadata"]["main_package"]
    print(pkg["package"] + "==" + pkg["package_version"])')
  fi
  while IFS= read -r spec || [[ -n $spec ]]; do
    [[ -z $spec || $spec == '#'* ]] && continue
    if [[ ! $spec =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*==[a-zA-Z0-9_.+-]+$ ]]; then
      warn "Invalid $manager tool specification: $spec"; continue
    fi
    if grep -Fxq -- "$spec" <<< "$installed"; then log "Already installed: $spec"; continue; fi
    name=${spec%%==*}
    local cmd=()
    if [[ $manager == uv ]]; then cmd=(uv tool install); else cmd=(pipx install); fi
    if grep -Fxq -- "$name" < <(cut -d= -f1 <<< "$installed"); then cmd+=(--force); fi
    if [[ $DRY_RUN == true ]]; then would "${cmd[*]} $spec"
    else "${cmd[@]}" "$spec" </dev/null || warn "Failed to restore $manager tool $spec"; fi
  done < "$file"
}
restore_uv() { restore_python_tools uv; }
restore_pipx() { restore_python_tools pipx; }

# pip already skips satisfied requirements. Avoid invoking it for empty lists.
restore_pyenv() {
  local version
  while IFS= read -r version || [[ -n $version ]]; do
    [[ -z $version || $version == system || $version == '#'* ]] && continue
    if [[ ! $version =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]; then warn "Invalid pyenv version $version"; continue; fi
    if [[ $DRY_RUN == true ]]; then would "pyenv install -s $version"
    else pyenv install -s "$version" </dev/null || warn "Cannot restore pyenv $version"; fi
  done < "$1"
}

restore_python() {
  local base="$NON_STOW_DIR/dev/python"
  local venv_specs_dir="$base/venvs"
  local req="$base/global-requirements-python3.txt"
  local has_metadata=false

  [[ -f "$req" ]] && has_metadata=true
  if [[ -d "$venv_specs_dir" ]] && compgen -G "$venv_specs_dir/*-requirements.txt" >/dev/null; then
    has_metadata=true
  fi
  if [[ -s $base/pyenv-versions.txt ]]; then
    if command -v pyenv >/dev/null; then restore_pyenv "$base/pyenv-versions.txt"
    else warn "pyenv is needed to restore saved Python versions"; fi
  elif [[ $has_metadata != true ]]; then skip "No Python backup"; fi

  # Ensure required runtime/tooling is available; warn/continue when allowed.
  ensure_python_runtime() {
    if command -v python3 >/dev/null 2>&1 && python3 -m pip --version >/dev/null 2>&1; then
      return 0
    fi

    if [[ "$DRY_RUN" == true ]]; then
      case "$OS_ID" in
        debian|ubuntu|kali)
          would "sudo apt-get update && sudo apt-get install -y python3 python3-pip python3-venv"
          ;;
        fedora)
          would "sudo dnf -y install python3 python3-pip"
          ;;
        arch)
          would "sudo pacman -Sy --noconfirm python python-pip"
          ;;
        opensuse)
          would "sudo zypper install -y python3 python3-pip"
          ;;
        mac)
          would "brew install python"
          ;;
        *)
          would "Install python3 + pip manually (unknown OS: $OS_ID)"
          ;;
      esac
      would "python3 -m ensurepip --upgrade  # fallback if pip missing"
      return 0
    fi

    case "$OS_ID" in
      debian|ubuntu|kali)
        sudo apt-get update || warn "apt-get update failed while preparing Python runtime"
        sudo apt-get install -y python3 python3-pip python3-venv || warn "apt install for python3/pip failed"
        ;;
      fedora)
        sudo dnf -y install python3 python3-pip || warn "dnf install for python3/pip failed"
        ;;
      arch)
        sudo pacman -Sy --noconfirm python python-pip || warn "pacman install for python/pip failed"
        ;;
      opensuse)
        sudo zypper install -y python3 python3-pip || warn "zypper install for python3/pip failed"
        ;;
      mac)
        brew install python || warn "brew install python failed"
        ;;
      *)
        warn "Unknown OS; cannot auto-install python3/pip"
        ;;
    esac

    if command -v python3 >/dev/null 2>&1 && ! python3 -m pip --version >/dev/null 2>&1; then
      python3 -m ensurepip --upgrade >/dev/null 2>&1 || warn "ensurepip failed; pip may still be unavailable"
    fi
  }

  if [[ "$has_metadata" == true ]] && { ! command -v python3 >/dev/null 2>&1 || ! python3 -m pip --version >/dev/null 2>&1; }; then
    log "Python metadata found; attempting to auto-install python3/pip"
    ensure_python_runtime || true
  fi

  # Restore global Python packages (user site)
  if [[ -s "$req" ]]; then
    if command -v python3 >/dev/null 2>&1 && python3 -m pip --version >/dev/null 2>&1; then
      if [[ "$DRY_RUN" == true ]]; then
        would "python3 -m pip install --user -r '$req'"
      else
        log "Restoring Python3 user site packages from $req"
        python3 -m pip install --user -r "$req" || warn "Some Python user packages failed"
      fi
    else
      warn "python3/pip not found; cannot restore Python global packages"
    fi
  fi

  # Restore virtualenvs (create if missing)
  if [[ -d "$venv_specs_dir" ]]; then
    if ! command -v python3 >/dev/null 2>&1; then
      warn "python3 not found; cannot restore virtualenvs"
      return 0
    fi
    shopt -s nullglob
    for f in "$venv_specs_dir"/*-requirements.txt; do
      local bn; bn=$(basename "$f")
      local name; name="${bn%-requirements.txt}"
      local venv_path=""
      local roots=("$HOME/.virtualenvs" "$HOME/.venvs" "$HOME/venvs")
      for r in "${roots[@]}"; do
        if [[ -d "$r/$name" ]]; then venv_path="$r/$name"; break; fi
      done
      [[ -n "$venv_path" ]] || venv_path="$HOME/.venvs/$name"

      if [[ "$DRY_RUN" == true ]]; then
        if [[ ! -d "$venv_path" ]]; then would "python3 -m venv '$venv_path'"; fi
        would "'$venv_path/bin/pip' install -r '$f'"
      else
        if [[ ! -d "$venv_path" ]]; then
          log "Creating venv: $venv_path"
          python3 -m venv "$venv_path" || { warn "Failed to create venv $venv_path"; continue; }
        fi
        if [[ -x "$venv_path/bin/pip" ]]; then
          log "Installing venv packages for '$name'"
          "$venv_path/bin/pip" install -r "$f" || warn "Some packages failed for venv '$name'"
        else
          warn "pip not found in $venv_path"
        fi
      fi
    done
    shopt -u nullglob
  fi
}

# Restore saved state/artifacts back onto the current system.
restore_node() {
  local base="$NON_STOW_DIR/dev/node"
  local versions="$base/node-installed-versions.txt"
  local npmlist="$base/npm-global-packages.txt"
  local current_version_file="$base/node-current-version.txt"

  if [[ ! -s $versions && ! -s $npmlist && ! -s $current_version_file ]]; then skip "No Node backup"; fi
  install_nvm() {
    if command -v nvm >/dev/null 2>&1; then
      log "nvm already installed."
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
          would "nvm install $ver"
        else
          would "nvm install --lts"
        fi
      elif command -v fnm >/dev/null 2>&1; then
        if [[ -n "$ver" ]]; then
          would "fnm install $ver"
        else
          would "fnm install --lts"
        fi
      elif command -v asdf >/dev/null 2>&1; then
        if [[ -n "$asdf_ver" ]]; then
          would "asdf plugin add nodejs && asdf install nodejs $asdf_ver"
        else
          would "asdf plugin add nodejs && asdf install nodejs latest"
        fi
      else
        would "Install Node runtime (manager not currently detected; nvm/fnm/asdf)"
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
      if [[ $DRY_RUN == true ]]; then would "Use Node $wanted for global packages"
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
      log "Already installed: $spec"; continue
    fi
    if [[ $DRY_RUN == true ]]; then would "npm install -g $spec"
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
        -x $HOME/.nvm/versions/node/v$v/bin/node ||
        -x ${FNM_DIR:-$HOME/.local/share/fnm}/node-versions/v$v/installation/bin/node ||
        -x $HOME/.asdf/installs/nodejs/$v/bin/node ]]; then
    log "Node $v already installed"
  else
    ensure_node_manager
    install_node_version "v$v"
  fi
}

# Emit "name@version" for top-level dependencies in a package.json.
emit_package_json_dependencies() { # package_json
  local package_json="$1"
  local js_parser
  js_parser='const fs=require("fs"); const p=process.argv[1]; const j=JSON.parse(fs.readFileSync(p,"utf8")); const d=(j&&j.dependencies&&typeof j.dependencies==="object")?j.dependencies:{}; for (const [k,v] of Object.entries(d)) { console.log(k+"@"+v); }'
  [[ -f "$package_json" ]] || return 1

  if command -v jq >/dev/null 2>&1; then
    jq -r '.dependencies // {} | to_entries[]? | "\(.key)@\(.value)"' "$package_json" 2>/dev/null && return 0
  fi
  if command -v bun >/dev/null 2>&1; then
    bun -e "$js_parser" "$package_json" 2>/dev/null && return 0
  fi
  if command -v node >/dev/null 2>&1; then
    node -e "$js_parser" "$package_json" 2>/dev/null && return 0
  fi
  return 1
}

# Restore saved state/artifacts back onto the current system.
restore_bun() {
  local base="$NON_STOW_DIR/dev/bun"
  local bun_ver_file="$base/bun-version.txt"
  local bun_pkgs_file="$base/bun-global-packages.txt"
  local bun_pkg_json="$base/package.json"
  local has_metadata=false

  [[ -f "$bun_ver_file" ]] && has_metadata=true
  [[ -f "$bun_pkgs_file" ]] && has_metadata=true
  [[ -f "$bun_pkg_json" ]] && has_metadata=true
  [[ "$has_metadata" == true ]] || skip "No Bun backup"
  local saved_ver="" tag=""
  if [[ -s $bun_ver_file ]]; then
    saved_ver=$(head -n 1 "$bun_ver_file")
    [[ $saved_ver =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] || { warn "Invalid Bun version"; return 1; }
    tag="bun-v$saved_ver"
  fi

  # Ensure required runtime/tooling is available; warn/continue when allowed.
  ensure_bun_path() {
    local bun_install="${BUN_INSTALL:-$HOME/.bun}"
    export BUN_INSTALL="$bun_install"
    case ":$PATH:" in
      *":$bun_install/bin:"*) ;;
      *) export PATH="$bun_install/bin:$PATH" ;;
    esac
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_bun_runtime() {
    verified_install bun ${tag:+"$tag"}
  }

  ensure_bun_path
  if ! command -v bun >/dev/null || [[ -n $saved_ver && $(bun --version) != "$saved_ver" ]]; then
    install_bun_runtime || return 1
    if [[ $DRY_RUN != true && -n $saved_ver && $(bun --version) != "$saved_ver" ]]; then
      warn "Bun $saved_ver is not active"; return 1
    fi
  fi
  local specs="" spec name current
  if [[ -s $base/bun.lock && -s $bun_pkg_json ]] && command -v bun >/dev/null; then
    specs=$(bun -e '
      const fs = require("fs");
      const lock = Bun.JSONC.parse(fs.readFileSync(process.argv[1], "utf8"));
      const deps = JSON.parse(fs.readFileSync(process.argv[2], "utf8")).dependencies || {};
      for (const [name,range] of Object.entries(deps)) {
        const entry = lock.packages?.[name]?.[0];
        console.log(entry?.startsWith(name+"@") ? entry : name+"@"+range);
      }' "$base/bun.lock" "$bun_pkg_json")
  elif [[ -s $bun_pkgs_file ]]; then specs=$(cat "$bun_pkgs_file")
  elif [[ -f $bun_pkg_json ]]; then specs=$(emit_package_json_dependencies "$bun_pkg_json"); fi
  while IFS= read -r spec || [[ -n $spec ]]; do
    [[ -z $spec || $spec == '#'* ]] && continue
    if [[ ! $spec =~ ^(@[a-zA-Z0-9_.-]+/)?[a-zA-Z0-9_][a-zA-Z0-9_.-]*(@[a-zA-Z0-9.^~+_-]+)?$ ]]; then
      warn "Invalid Bun entry $spec"; continue
    fi
    name=${spec%@*}
    current="$BUN_INSTALL/install/global/node_modules/$name/package.json"
    if [[ -f $current ]] && command -v bun >/dev/null &&
       [[ $spec == "$name@$(bun -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).version)' "$current")" ]]; then
      log "Already installed: $spec"; continue
    fi
    if [[ $DRY_RUN == true ]]; then would "bun add -g $spec"
    else bun add -g "$spec" </dev/null || warn "Cannot install $spec"; fi
  done <<< "$specs"
}

# Restore saved state/artifacts back onto the current system.
restore_rust() {
  local base="$NON_STOW_DIR/dev/rust"
  local rustup_toolchains="$base/rustup-toolchains.txt"
  local rustup_targets="$base/rustup-targets.txt"
  local cargo_crates="$base/cargo-installed-crates.txt"
  local has_metadata=false

  [[ -f "$rustup_toolchains" ]] && has_metadata=true
  [[ -f "$rustup_targets" ]] && has_metadata=true
  [[ -f "$cargo_crates" ]] && has_metadata=true
  [[ "$has_metadata" == true || -s $base/rustc-version.txt ]] || skip "No Rust backup"
  # Ensure required runtime/tooling is available; warn/continue when allowed.
  ensure_cargo_path() {
    case ":$PATH:" in
      *":$HOME/.cargo/bin:"*) ;;
      *) export PATH="$HOME/.cargo/bin:$PATH" ;;
    esac
    if [[ -f "$HOME/.cargo/env" ]]; then
      # shellcheck disable=SC1090,SC1091
      . "$HOME/.cargo/env" 2>/dev/null || true
    fi
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_rustup_runtime() {
    if command -v rustup >/dev/null 2>&1; then
      return 0
    fi
    verified_install rustup -y --no-modify-path
  }

  ensure_cargo_path
  if ! command -v rustup >/dev/null 2>&1; then
    log "Rust metadata found; attempting to auto-install rustup"
    install_rustup_runtime || true
    ensure_cargo_path
  fi
  local installed="" targets="" crates="" toolchain target spec crate version pin=""
  if command -v rustup >/dev/null; then
    installed=$(rustup toolchain list | awk '{print $1}')
  fi
  if [[ -s $base/rustc-version.txt ]]; then
    pin=$(awk 'NR==1 && $1=="rustc" {print $2}' "$base/rustc-version.txt")
    if [[ $pin =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] && ! rustc --version 2>/dev/null | grep -Fq "rustc $pin "; then
      if ! grep -Eq "^${pin//./[.]}(-|$)" <<< "$installed"; then
        if [[ $DRY_RUN == true ]]; then would "rustup toolchain install $pin"
        else rustup toolchain install "$pin"; fi
      fi
      # Scope the exact compiler to this restore, leaving the user's default alone.
      if [[ $DRY_RUN != true ]]; then export RUSTUP_TOOLCHAIN="$pin"; fi
    fi
  fi
  if [[ -s $rustup_toolchains ]]; then
    while IFS= read -r toolchain || [[ -n $toolchain ]]; do
      [[ -z $toolchain || $toolchain == '#'* ]] && continue
      grep -Fxq -- "$toolchain" <<< "$installed" && continue
      if [[ $DRY_RUN == true ]]; then would "rustup toolchain install $toolchain"
      else rustup toolchain install "$toolchain" </dev/null || warn "Cannot install $toolchain"; fi
    done < "$rustup_toolchains"
  fi
  if [[ -s $rustup_targets ]]; then
    if command -v rustup >/dev/null; then targets=$(rustup target list --installed); fi
    while IFS= read -r target || [[ -n $target ]]; do
      [[ -z $target || $target == '#'* ]] && continue
      grep -Fxq -- "$target" <<< "$targets" && continue
      if [[ $DRY_RUN == true ]]; then would "rustup target add $target"
      else rustup target add "$target" </dev/null || warn "Cannot install $target"; fi
    done < "$rustup_targets"
  fi
  if [[ -s $cargo_crates ]]; then
    if command -v cargo >/dev/null; then crates=$(cargo install --list | awk '/^[^ ]+ v/ {sub(/:$/, "", $2); print $1 "@" substr($2,2)}'); fi
    while IFS= read -r spec || [[ -n $spec ]]; do
      [[ -z $spec || $spec == '#'* ]] && continue
      grep -Fxq -- "$spec" <<< "$crates" && continue
      crate=${spec%@*}
      version=""
      if [[ $spec == *@* ]]; then version=${spec##*@}; fi
      if [[ $DRY_RUN == true ]]; then would "cargo install $spec"
      else cargo install "$crate" ${version:+--version "$version"} </dev/null || warn "Cannot install $spec"; fi
    done < "$cargo_crates"
  fi
}

# Restore saved state/artifacts back onto the current system.
restore_dconf() { # file label
  local file="$1" label="$2"
  if [[ -f "$file" ]]; then
    if command -v dconf >/dev/null 2>&1; then
      if [[ "$DRY_RUN" == true ]]; then
        would "dconf load / < '$file'  # $label"
      else
        log "Restoring $label settings from $file"
        if ! dconf load / < "$file" 2>/dev/null; then warn "$label: some settings failed to import"; fi
      fi
    else
      warn "$label: dconf not available; cannot restore"
    fi
  fi
}
# Restore saved state/artifacts back onto the current system.
restore_xfce() {
  local src="$NON_STOW_DIR/xfce/.config/xfce4"
  local dst="$HOME/.config/xfce4"
  if [[ -d "$src" ]]; then
    log "Restoring Xfce -> $dst"
    sync_tree_with_fallback "$src" "$dst" "Xfce"
  fi
}
# Restore saved state/artifacts back onto the current system.
restore_kde() {
  local src="$NON_STOW_DIR/kde/plasmoids"
  local dst="$HOME/.local/share/plasma/plasmoids"
  if [[ -d "$src" ]]; then
    log "Restoring KDE plasmoids -> $dst"
    sync_tree_with_fallback "$src" "$dst" "KDE plasmoids"
  fi
}

restore_desktop() {
  local helper="$DOTFILES_DIR/scripts/gnome-extensions.sh"
  [[ -d $NON_STOW_DIR/$DE_ID ]] || skip "No desktop backup for $DE_ID"
  case "$DE_ID" in
    gnome)
      # gext can enable newly installed extensions. Apply saved preferences and states afterwards.
      DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" install ||
        warn "GNOME extension installation incomplete. Retry in a GNOME session."
      restore_dconf "$NON_STOW_DIR/gnome/gnome-settings.dconf" GNOME
      DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" state ||
        warn "Could not reconcile GNOME extension states. Retry after login."
      ;;
    cinnamon) restore_dconf "$NON_STOW_DIR/cinnamon/cinnamon-settings.dconf" Cinnamon ;;
    mate)     restore_dconf "$NON_STOW_DIR/mate/mate-settings.dconf" MATE ;;
    cosmic)   restore_dconf "$NON_STOW_DIR/cosmic/cosmic-settings.dconf" COSMIC ;;
    xfce)     restore_xfce ;;
    kde)      restore_kde ;;
    *) skip "Unsupported desktop $DE_ID" ;;
  esac
}

# Checkpoints belong to this user, checkout and section. Changed inputs invalidate them.
state_key=$(printf '%s\n' "$DOTFILES_DIR" "$HOME" | cksum | awk '{print $1}')
state_dir="$STATE_ROOT/$state_key"
checkpoint_key() {
  local stage=$1 file
  printf '%s\n' "$stage" "$OS_ID" "$DE_ID" "$STOW_ADOPT" "$DOTFILES_DIR"
  cksum "${BASH_SOURCE[0]}"
  case $stage in
    flatpak) file="$NON_STOW_DIR/packages/flatpak-apps.tsv" ;;
    uv|pipx) file="$NON_STOW_DIR/dev/python/$stage-tools.txt" ;;
    python|node|bun|rust) file="$NON_STOW_DIR/dev/$stage" ;;
    desktop)
      file="$NON_STOW_DIR/$DE_ID"
      if [[ $DE_ID == gnome && -f $DOTFILES_DIR/scripts/gnome-extensions.sh ]]; then
        cksum "$DOTFILES_DIR/scripts/gnome-extensions.sh"
      fi ;;
    stow)
      for file in $STOW_PACKAGES; do
        [[ -d $DOTFILES_DIR/$file ]] || continue
        find "$DOTFILES_DIR/$file" -type l -exec ls -ld {} +
        find "$DOTFILES_DIR/$file" -type f -exec cksum {} +
      done
      return 0 ;;
    *) return 0 ;;
  esac
  if [[ -e $file ]]; then find "$file" -type f -exec cksum {} +; fi
}

success="" failed="" skipped="" planned=""
run_section() {
  local stage=$1 mark="$state_dir/$1" key="" rc tmp
  section "$stage"
  if [[ $stage != lerd && $stage != docker && ( $DRY_RUN != true || $RESUME == true ) ]]; then
    key=$(checkpoint_key "$stage" | LC_ALL=C sort | cksum)
    if [[ $RESUME == true && -f $mark && $(cat "$mark") == "$key" ]]; then
      log "Skipping completed section $stage"
      skipped+=" $stage"
      return 0
    fi
  fi
  if [[ $stage != lerd && $stage != docker && $DRY_RUN != true ]]; then
    mkdir -p "$state_dir"
    rm -f -- "$mark"
  fi
  # Isolate runtime PATH changes and capture failures without disabling errexit inside a stage.
  set +e
  (
    set -e
    WARNED=false
    "restore_$stage"
    if [[ $WARNED == true ]]; then exit 1; fi
    exit 0
  )
  rc=$?
  set -e
  if (( rc == 130 || rc == 143 )); then
    err "Interrupted during $stage. Retry with --resume."
    exit "$rc"
  fi
  if [[ $stage == lerd && $rc != 0 ]]; then
    failed+=" lerd"
    err "Lerd is not ready. Package restoration stopped."
  elif (( rc == 20 )); then skipped+=" $stage"
  elif (( rc != 0 )); then failed+=" $stage"; err "$stage incomplete (exit $rc)"
  elif [[ $DRY_RUN == true ]]; then planned+=" $stage"
  elif [[ $stage == lerd || $stage == docker ]]; then success+=" $stage"
  else
    # Adoption changes the package contents, so checkpoint the adopted state.
    if [[ $stage == stow && $STOW_ADOPT == true ]]; then
      key=$(checkpoint_key "$stage" | LC_ALL=C sort | cksum)
    fi
    tmp=$(mktemp "$mark.XXXXXXXX")
    printf '%s\n' "$key" > "$tmp"
    mv -f "$tmp" "$mark"
    success+=" $stage"
  fi
}

# Setup is a live prerequisite, never a cached success. Stow-only runs stay local.
if [[ " $SELECTED " =~ [[:space:]](flatpak|python|uv|pipx|node|bun|rust)[[:space:]] ]]; then
  SELECTED+=" lerd"
fi
for stage in $SECTIONS; do
  [[ -z $SELECTED || " $SELECTED " == *" $stage "* ]] || continue
  if [[ " $failed " == *" lerd "* ]]; then skipped+=" $stage"; continue; fi
  run_section "$stage"
  if [[ $stage == lerd ]]; then export PATH="$PATH:$HOME/.local/share/lerd/bin"; fi
done
section "Summary"
if [[ $DRY_RUN == true ]]; then log "Previewed:${planned:- none}"
else log "Succeeded:${success:- none}"; fi
log "Skipped:${skipped:- none}"
log "Failed or incomplete:${failed:- none}"
if [[ -n $failed ]]; then
  err "Resolve the warnings and retry the same selection with --resume."
  exit 1
fi
