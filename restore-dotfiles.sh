#!/usr/bin/env bash
# Dotfiles restore script using a stow-first workflow and non_stow restore artifacts.
# Reuse local files, bootstrap missing tools, then restore selected sections.
# Safety model: supports --dry-run and defaults to warning/continue except for critical restore prerequisites.

set -euo pipefail
umask 077
HELPERS="$(cd "$(dirname "${BASH_SOURCE[0]}")/scripts" && pwd)"
# shellcheck source=scripts/lib/logging.sh
source "$HELPERS/lib/logging.sh" || exit 1
# shellcheck source=scripts/lib/platform.sh
source "$HELPERS/lib/platform.sh" || exit 1
# shellcheck source=scripts/operation-lock.sh
source "$HELPERS/operation-lock.sh" || exit 1
RESTORE_ENTRY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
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
VERIFY_ONLY=false
SELECTED=""

SECTIONS="lerd tools docker stow shell flatpak python uv pipx node bun rust desktop"
STOW_PACKAGES="bash config fonts git icons nano ranger starship themes tmux zsh"
if [[ $(uname -s) == Linux ]]; then STOW_PACKAGES+=" docker"; fi
STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/restore"

show_help() {
  cat <<EOF
Usage: bash restore-dotfiles.sh [--dry-run|-n] [--only LIST] [--resume] [--verify] [--skip-reclone]
Existing checkouts are always reused. A missing or empty target is cloned.
  --only LIST     Comma-separated or repeated, defaults to all sections
                  $SECTIONS
  --verify        Check installed state without cloning, installing or writing checkpoints
  --resume        Skip only unchanged sections that still pass verification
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
      --verify) VERIFY_ONLY=true; SKIP_RECLONE=true ;;
      --only|--only=*)
        if [[ $1 == --only ]]; then shift; list=${1:-}; else list=${1#*=}; fi
        [[ $list =~ ^[a-z]+(,[a-z]+)*$ ]] || { log_error "Expected --only SECTION[,SECTION...]"; exit 2; }
        for name in ${list//,/ }; do
          [[ " $SECTIONS " == *" $name "* ]] || { log_error "Unknown section $name. Choose from $SECTIONS"; exit 2; }
          SELECTED+=" $name"
        done ;;
      --help|-h) show_help; exit 0 ;;
      *) log_error "Unknown option: $1"; exit 2 ;;
    esac
    shift
  done
}

verified_install() {
  DRY_RUN="$DRY_RUN" bash "$HELPERS/verified-installer.sh" "$@"
}

restore_lerd() {
  DRY_RUN="$DRY_RUN" bash "$HELPERS/ensure-lerd.sh"
}

restore_docker() {
  [[ $(uname -s) == Linux ]] || skip "Podman Docker setup is Linux-only"
  local helper
  helper="$HELPERS/docker-podman.sh"
  DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" BACKUP_DIR="$BACKUP_DIR" bash "$helper" "$@"
}
# Modules define functions only. Keep the load order explicit and hash the same files.
RESTORE_FILES=("$RESTORE_ENTRY")
for module in tools stow shell inventory python node bun rust desktop runner; do
  file="$HELPERS/restore/$module.sh"
  RESTORE_FILES+=("$file")
  # shellcheck disable=SC1090
  source "$file"
done

parse_args "$@"

if [[ $VERIFY_ONLY == true ]]; then
  if [[ $DRY_RUN == true || $RESUME == true ]]; then log_error "--verify cannot be combined with --resume or --dry-run"; exit 2; fi
else
  acquire_dotfiles_lock || exit $?
fi

PACKAGE_MANAGER=$(detect_package_manager)
OS_ID=$(detect_os "$PACKAGE_MANAGER")
DE_ID=$(detect_de)
section "Startup"
log_info "os: $OS_ID"
log_info "desktop: $DE_ID"
report_mode
log_info "skip-reclone: $SKIP_RECLONE"

# Never replace an existing checkout, index or working tree.
if [[ -d $DOTFILES_DIR && -n $(ls -A "$DOTFILES_DIR") ]]; then
  log_info "Using existing files in $DOTFILES_DIR"
elif [[ $SKIP_RECLONE == true ]]; then
  log_error "Local dotfiles unavailable at $DOTFILES_DIR"
  exit 1
elif [[ $DRY_RUN == true ]]; then
  log_dry "Clone $REPO_URL branch $DEFAULT_BRANCH to $DOTFILES_DIR. Preview again after cloning."
  exit 0
else
  git clone --branch "$DEFAULT_BRANCH" -- "$REPO_URL" "$DOTFILES_DIR"
fi
# Bootstrap tools installed for this user are also visible in later sections.
export PATH="$PATH:$HOME/.local/bin:$HOME/.bun/bin:$HOME/.cargo/bin"
if [[ $OS_ID == mac ]]; then export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"; fi

# Checkpoints belong to this user, checkout and section. Changed inputs invalidate them.
state_key=$(printf '%s\n' "$DOTFILES_DIR" "$HOME" | cksum | awk '{print $1}')
state_dir="$STATE_ROOT/$state_key"

success="" failed="" skipped="" planned=""

# Setup is a live prerequisite, never a cached success. Stow-only runs stay local.
if [[ $VERIFY_ONLY != true && " $SELECTED " =~ [[:space:]](flatpak|python|uv|pipx|node|bun|rust)[[:space:]] ]]; then
  if [[ " $SELECTED " != *" lerd "* ]]; then
    SELECTED+=" lerd"
    if [[ $DRY_RUN == true ]]; then log_dry "Added Lerd before package restoration"; fi
  fi
fi
if [[ $DRY_RUN == true ]]; then
  order=""
  for stage in $SECTIONS; do
    if [[ -z $SELECTED || " $SELECTED " == *" $stage "* ]]; then order+=" $stage"; fi
  done
  log_dry "Execution order:$order"
fi
for stage in $SECTIONS; do
  [[ -z $SELECTED || " $SELECTED " == *" $stage "* ]] || continue
  if [[ $VERIFY_ONLY != true && " $failed " == *" lerd "* ]]; then skipped+=" $stage"; continue; fi
  run_section "$stage" "$state_dir"
  if [[ $stage == lerd ]]; then export PATH="$PATH:$HOME/.local/share/lerd/bin"; fi
done
section "Summary"
if [[ $VERIFY_ONLY == true ]]; then log_info "Verified:${success:- none}"
elif [[ $DRY_RUN == true ]]; then log_info "Previewed:${planned:- none}"
else log_info "Succeeded:${success:- none}"; fi
log_info "Skipped:${skipped:- none}"
log_info "Failed or incomplete:${failed:- none}"
if [[ -n $failed ]]; then
  if [[ $VERIFY_ONLY == true ]]; then log_error "Resolve the differences or restore the failed sections."
  else log_error "Resolve the warnings and retry the same selection with --resume."; fi
  exit 1
fi
