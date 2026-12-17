#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# Bootstrap only managers with a nonempty inventory in a selected section.
ensure_inventory_manager() {
  local manager=$1 cmd=()
  command -v "$manager" >/dev/null && return 0
  case "$OS_ID" in
    fedora|rpm) cmd=(sudo "$PACKAGE_MANAGER" install -y) ;;
    debian) cmd=(sudo apt-get install -y) ;;
    arch) cmd=(sudo pacman -S --needed --noconfirm) ;;
    opensuse) cmd=(sudo zypper install -y) ;;
    mac) if [[ $manager != flatpak ]]; then cmd=(brew install); fi ;;
  esac
  if (( ${#cmd[@]} == 0 )); then
    warn "Install $manager before restoring this inventory"
    return 1
  fi
  if [[ $DRY_RUN == true ]]; then
    log_dry "${cmd[*]} $manager"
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
    installed=$(flatpak list --app --columns=ref,origin,installation)
  fi
  while IFS=$'\t' read -r ref origin scope extra || [[ -n $ref ]]; do
    [[ -z $ref || $ref == '#'* ]] && continue
    if [[ ! $ref =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]+/[a-zA-Z0-9_]+/[a-zA-Z0-9_.-]+$ ||
          ! $origin =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ || ! $scope =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ || -n $extra ]]; then
      warn "Invalid Flatpak record for $ref"; continue
    fi
    if grep -Fxq -- "$ref"$'\t'"$origin"$'\t'"$scope" <<< "$installed"; then
      log_info "Already installed: $ref ($scope)"; continue
    fi
    case $scope in
      user|system) flag="--$scope" ;;
      *) flag="--installation=$scope" ;;
    esac
    if [[ $DRY_RUN == true ]]; then log_dry "flatpak install $flag -y $origin $ref"
    else flatpak install "$flag" -y "$origin" "$ref" </dev/null || warn "Cannot install $ref. Check remote $origin ($scope)."; fi
  done < "$file"
}
