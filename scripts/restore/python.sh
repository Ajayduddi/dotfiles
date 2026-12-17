#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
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
    if grep -Fxq -- "$spec" <<< "$installed"; then log_info "Already installed: $spec"; continue; fi
    name=${spec%%==*}
    local cmd=()
    if [[ $manager == uv ]]; then cmd=(uv tool install); else cmd=(pipx install); fi
    if grep -Fxq -- "$name" < <(cut -d= -f1 <<< "$installed"); then cmd+=(--force); fi
    if [[ $DRY_RUN == true ]]; then log_dry "${cmd[*]} $spec"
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
    if [[ $DRY_RUN == true ]]; then log_dry "pyenv install -s $version"
    else pyenv install -s "$version" </dev/null || warn "Cannot restore pyenv $version"; fi
  done < "$1"
}

restore_python() {
  local base="$NON_STOW_DIR/dev/python"
  local venv_specs_dir="$base/venvs"
  local req="$base/global-requirements-python3.txt"
  local has_metadata=false

  [[ -f "$req" ]] && has_metadata=true
  if [[ -f $base/venvs.json ]] || compgen -G "$venv_specs_dir/*-requirements.txt" >/dev/null; then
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
        debian)
          log_dry "sudo apt-get update && sudo apt-get install -y python3 python3-pip python3-venv"
          ;;
        fedora|rpm)
          log_dry "sudo $PACKAGE_MANAGER -y install python3 python3-pip"
          ;;
        arch)
          log_dry "sudo pacman -Sy --noconfirm python python-pip"
          ;;
        opensuse)
          log_dry "sudo zypper install -y python3 python3-pip"
          ;;
        mac)
          log_dry "brew install python"
          ;;
        *)
          log_dry "Install python3 + pip manually (unknown OS: $OS_ID)"
          ;;
      esac
      log_dry "python3 -m ensurepip --upgrade  # fallback if pip missing"
      return 0
    fi

    case "$OS_ID" in
      debian)
        sudo apt-get update || warn "apt-get update failed while preparing Python runtime"
        sudo apt-get install -y python3 python3-pip python3-venv || warn "apt install for python3/pip failed"
        ;;
      fedora|rpm)
        sudo "$PACKAGE_MANAGER" -y install python3 python3-pip || warn "dnf install for python3/pip failed"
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
    log_info "Python metadata found; attempting to auto-install python3/pip"
    ensure_python_runtime || true
  fi

  if [[ $has_metadata == true ]]; then
    local action=apply
    if [[ $DRY_RUN == true ]]; then action=preview; fi
    python3 -I "$HELPERS/python-inventory.py" "$action" "$base"
  fi
}
