#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# A conflicting file can replace the repository copy during adoption. Preserve both.
backup_conflicts() {
  local package=$1 source rel target side path
  local root="$DOTFILES_DIR/$package"
  [[ -n $adoption_dir ]] || {
    mkdir -p "$BACKUP_DIR" || return 1
    adoption_dir=$(mktemp -d "$BACKUP_DIR/stow.XXXXXXXX") || return 1
    log_info "Stow backup: $adoption_dir"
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
      if [[ $STOW_ADOPT == true ]]; then log_dry "Back up conflicts for $p under $BACKUP_DIR"; fi
    elif [[ $STOW_ADOPT == true ]] && ! backup_conflicts "$p"; then
      warn "Backup failed. Refusing adoption for $p."
      return 1
    fi
    run_or_preview stow -d "$DOTFILES_DIR" "${opts[@]}" -R -t "$HOME" "$p" || warn "Stow failed for $p"
  done
  if (( count == 0 )); then skip "No Stow packages found"; fi
}
