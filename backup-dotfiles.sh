#!/usr/bin/env bash
# Dotfiles backup script for package lists, desktop settings, and dev environment metadata.
# Primary stages: detect OS/DE, export packages, back up Python/Node/Bun/Rust, back up desktop config.
# Safety model: supports --dry-run and keeps compatibility-first behavior with independent sections and nonzero status on export failure.

set -euo pipefail
umask 077
SOFT_WARNINGS=0
HELPERS="$(cd "$(dirname "${BASH_SOURCE[0]}")/scripts" && pwd)"
# shellcheck source=scripts/lib/logging.sh
source "$HELPERS/lib/logging.sh" || exit 1
# shellcheck source=scripts/lib/platform.sh
source "$HELPERS/lib/platform.sh" || exit 1
# shellcheck source=scripts/operation-lock.sh
source "$HELPERS/operation-lock.sh" || exit 1
# Finish independent sections and report a failed export at the end.
soft_warn() {
  SOFT_WARNINGS=$((SOFT_WARNINGS + 1))
  log_warn "$*"
}

# Select one or more sections. Parse everything before creating any directories.
DRY_RUN=${DRY_RUN:-false}
sections="packages flatpak python uv pipx node bun rust desktop"
selected=""
while (($#)); do
  case "$1" in
  --dry-run|-n) DRY_RUN=true ;;
  --only|--only=*)
    if [[ $1 == --only ]]; then
      shift
      list=${1:-}
    else
      list=${1#*=}
    fi
    if [[ ! $list =~ ^[a-z]+(,[a-z]+)*$ ]]; then
      echo "Expected --only SECTION[,SECTION...]" >&2
      exit 2
    fi
    for name in ${list//,/ }; do
      if [[ " $sections " != *" $name "* ]]; then
        echo "Unknown section '$name'. Choose from $sections" >&2
        exit 2
      fi
      selected+=" $name"
    done
    ;;
  --help|-h)
    cat <<'USAGE'
🔧 DOTFILES BACKUP
Create a reproducible user backup under: $HOME/.dotfiles/non_stow

WHAT THIS BACKS UP:
  - Package inventory:
      non_stow/packages/<os>-packages.txt
      non_stow/packages/flatpak-apps.tsv (ref, origin, installation)
      non_stow/dev/python/{uv,pipx}-tools.txt (name==version)
      non_stow/packages/.generated/universal-candidate.txt
  - Desktop settings:
      GNOME/Cinnamon/MATE/COSMIC via dconf dump, plus GNOME extension UUIDs
      KDE plasmoids + selected KDE config files
      Xfce config tree
  - Developer environments:
      Python (global + venv requirements, pyenv versions)
      Node (current version, installed versions, global npm packages)
      Bun (version, global package.json/bun.lock, derived globals list)
      Rust (rustup/rustc/cargo versions, toolchains, targets, cargo installs)

BEHAVIOR:
  - Missing tools/paths are skipped with warnings.
  - Script stays permissive and finishes with a soft-warning summary.
  - Use --dry-run to preview without writing files.

USAGE:
  backup-dotfiles.sh [--dry-run|-n] [--only SECTION[,SECTION...]] [--help|-h]

OPTIONS:
  --only LIST    Select packages,flatpak,python,uv,pipx,node,bun,rust,desktop
                 Repeatable. Defaults to all sections.
  --dry-run, -n  Show what would be done without making changes
  --help,   -h   Show this help message and exit

ENVIRONMENT VARIABLES:
  DOTFILES_DIR  Target dotfiles directory (default: $HOME/.dotfiles)
  NO_EMOJI      true/false (true = hide emoji icons, default: true)
  DRY_RUN       true/false to force dry-run (default: false)

EXAMPLES:
  # Selected sections
  bash backup-dotfiles.sh --only flatpak,uv,pipx,node

  # Normal backup
  bash backup-dotfiles.sh

  # Preview only
  bash backup-dotfiles.sh --dry-run

USAGE
    exit 0
    ;;
  *) echo "Unknown option: $1. Use --help." >&2; exit 2 ;;
  esac
  shift
done

acquire_dotfiles_lock || exit $?

# An optional manager can be absent in a full run. Explicit requests must succeed.
missing_inventory() {
  if [[ -n $selected && $DRY_RUN != true ]]; then soft_warn "$*"
  else log_warn "$*"; fi
}

# --- Paths ---
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.dotfiles}"
NON_STOW_DIR="$DOTFILES_DIR/non_stow"

if [[ ! -d "$DOTFILES_DIR" ]]; then
  log_error "'$DOTFILES_DIR' not found. Create it first (git clone or mkdir)."
  exit 1
fi

# Stage next to the destination so publication is a same-filesystem rename.
# Empty inventories are valid. Versions and settings must contain data.
write_snapshot() (
  local dest=$1 policy=$2 tmp
  shift 2
  mkdir -p "$(dirname "$dest")" || exit 1
  tmp=$(mktemp "$dest.XXXXXXXX") || exit 1
  trap 'rm -f -- "$tmp"' EXIT
  "$@" > "$tmp" || exit 1
  if [[ $policy == optional && ! -s $tmp ]]; then
    rm -f -- "$dest"
    exit $?
  fi
  [[ $policy != required || -s $tmp ]] || exit 1
  [[ ! -d $dest ]] && mv -f -- "$tmp" "$dest"
)

save() {
  local dest=$1 action
  if [[ $DRY_RUN == true ]]; then
    case $3 in
      emit_node_versions) action="Discover Node versions in NVM, FNM and asdf" ;;
      emit_npm) action="List global npm packages and versions" ;;
      emit_flatpak) action="List Flatpak apps, origins and installations" ;;
      emit_uv|emit_pipx) action="List ${3#emit_} tools and versions" ;;
      emit_bun_globals) action="Read global Bun dependencies" ;;
      emit_cargo_installed_crates) action="List installed Cargo crates" ;;
      emit_toolchains|emit_targets) action="List Rust ${3#emit_}" ;;
      *) action=$(render_cmd "${@:3}") ;;
    esac
    log_dry "$action -> $(format_path "$dest")"
  elif write_snapshot "$@"; then
    if [[ -f $dest ]]; then log_ok "saved: $(format_path "$dest")"
    else log_info "empty inventory: $(format_path "$dest")"; fi
  else
    soft_warn "Failed to export $(format_path "$dest"). Keeping previous backup."
  fi
}

copy_file() {
  if [[ -f $1 ]]; then
    save "$2" list cat "$1"
  else
    log_warn "skip missing source: $(format_path "$1")"
  fi
}

# Copy a complete tree before replacing the existing one.
publish_tree() (
  local src=$1 dest=$2 stage
  mkdir -p "$(dirname "$dest")" || exit 1
  stage=$(mktemp -d "$dest.XXXXXXXX") || exit 1
  trap 'rm -rf -- "$stage"' EXIT
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --chmod=Du=rwx,Dg=rx,Do= --chmod=Fu=rw,Fg=r,Fo= \
      --exclude='*.pem' --exclude='*.key' --exclude='*.p12' \
      --exclude='*Login Data*' --exclude='*Cookies*' --exclude='*Web Data*' \
      --exclude='*History*' --exclude='*Bookmarks*' "$src/" "$stage/" || exit 1
  else
    echo "rsync required for filtered backup of $dest" >&2
    exit 1
  fi
  if [[ -e $dest ]]; then
    mv --exchange --no-copy -T "$stage" "$dest"
  else
    mv "$stage" "$dest"
  fi
)

copy_tree() {
  if [[ $DRY_RUN == true ]]; then
    log_dry "copy: $(format_path "$1") -> $(format_path "$2")"
  elif publish_tree "$1" "$2"; then
    log_ok "saved: $(format_path "$2")"
  else
    soft_warn "Cannot atomically replace $(format_path "$2"). Keeping previous tree."
  fi
}

PACKAGE_MANAGER=$(detect_package_manager)
OS_ID=$(detect_os "$PACKAGE_MANAGER")
DE_ID=$(detect_de)
section "Startup"
log_info "os: $OS_ID"
log_info "desktop: $DE_ID"
report_mode
# --- Export package list (user-installed only when possible) ---
export_packages() {
  # shellcheck source=scripts/docker-packages.sh
  source "$HELPERS/docker-packages.sh"
  local outfile
  outfile=$(get_package_file)
  if [[ -z $outfile ]]; then missing_inventory "No package inventory for $OS_ID"; return 0; fi
  local universal="$NON_STOW_DIR/packages/universal-packages.txt"
  # Keep partial output from failed fallback attempts out of the inventory.
  rpm_inventory() {
    local result
    if result=$("$PACKAGE_MANAGER" repoquery --userinstalled --qf '%{name}\n') ||
       result=$(repoquery --userinstalled -q --qf '%{name}\n'); then
      [[ -n $result ]] || return 1
      printf '%s\n' "$result"
    else
      rpm -qa --qf '%{NAME}\n'
    fi
  }
  run_export_for_os() {
    case "$OS_ID" in
      fedora)
        # Prefer dnf repoquery (userinstalled); fallback to rpm -qa
        rpm_inventory | sort -u
        ;;
      rpm)
        if command -v zypper >/dev/null 2>&1; then
          zypper search -i --type package --details | awk -F'|' '/^i\+/{gsub(/^ +| +$/,"",$2); print $2}' | sort -u
        else
          rpm -qa --qf '%{NAME}\n' | sort -u
        fi
        ;;
      opensuse)
        zypper search -i --type package --details | awk -F'|' '/^i\+/{gsub(/^ +| +$/,"",$2); print $2}' | sort -u
        ;;
      debian)
        # Manual (user-requested) packages intersected with currently installed
        local manual installed
        manual=$(apt-mark showmanual | sort -u) || return 1
        installed=$(dpkg-query -W -f='${binary:Package}\n' | sort -u) || return 1
        comm -12 <(printf '%s\n' "$manual") <(printf '%s\n' "$installed")
        ;;
      arch)
        # Explicitly installed (includes both native and AUR)
        pacman -Qqe | sort -u
        ;;
      mac)
        # Prefer leaves (top-level), fallback to full list
        if brew help leaves >/dev/null 2>&1; then
          brew leaves
        else
          brew list --formula
        fi
        ;;
      *)
        return 1
        ;;
    esac
  }

  emit_system_inventory() {
    local pkg
    run_export_for_os | while IFS= read -r pkg; do
      if [[ $OS_ID != mac ]] && docker_managed_package "$pkg"; then continue; fi
      printf '%s\n' "$pkg"
    done
  }
  if [[ "$DRY_RUN" == true ]]; then
    case "$OS_ID" in
      fedora)
        log_dry "export packages: dnf/repoquery/rpm fallback -> $(format_path "$outfile")"
        ;;
      rpm)
        log_dry "export packages: rpm fallback chain -> $(format_path "$outfile")"
        ;;
      opensuse)
        log_dry "export packages: zypper installed list -> $(format_path "$outfile")"
        ;;
      debian)
        log_dry "export packages: apt-mark/dpkg intersect -> $(format_path "$outfile")"
        ;;
      arch)
        log_dry "export packages: pacman explicit list -> $(format_path "$outfile")"
        ;;
      mac)
        log_dry "export packages: brew leaves/list -> $(format_path "$outfile")"
        ;;
      *)
        log_warn "skip package export: unknown OS '$OS_ID'"
        return 0
        ;;
    esac
    log_dry "ensure excludes template: $(format_path "$NON_STOW_DIR/packages/universal-excludes.txt")"
    log_dry "build universal candidate: $(format_path "$NON_STOW_DIR/packages/.generated/universal-candidate.txt")"
  else
    if ! write_snapshot "$outfile" required emit_system_inventory; then
      soft_warn "Package export failed for $OS_ID. Keeping previous inventories."
      return 0
    fi
    log_ok "saved: $(format_path "$outfile")"

    # Prepare paths
    local excludes="$NON_STOW_DIR/packages/universal-excludes.txt"
    local canddir="$NON_STOW_DIR/packages/.generated"
    local candidate="$canddir/universal-candidate.txt"
    mkdir -p "$canddir"

    # Create excludes template if missing (one-time)
    if [[ ! -f "$excludes" ]]; then
      save "$excludes" required cat <<'EXCL'
# Regex patterns (one per line) to EXCLUDE from universal candidates
# Tweak to your preference. Examples below aim to drop OS/base/system bits.
^(kernel|grub2|systemd|glibc|linux-firmware|microcode_ctl|dracut.*|anaconda.*)$
^(NetworkManager(.*)?|firewalld|selinux-.*)$
^(filesystem|setup|shadow-utils)$
^(dnf5?|rpm|rpmfusion-.*-release|fedora-.*)$
^(mesa-.*|xorg-.*)$
^(gnome-.*|kde-.*|plasma-.*)$
^(cups.*|plymouth.*)$
.*firmware$
# Add more lines to exclude additional packages
EXCL
      [[ -f $excludes ]] || return 0
    fi

    emit_candidate() {
      {
        grep -Ev -f "$excludes" "$outfile" || [[ $? == 1 ]] || return 1
        if [[ -s $universal ]]; then cat "$universal"; fi
      } | sort -u
    }
    save "$candidate" list emit_candidate
  fi
}

# --- dconf generic backup helper ---
backup_dconf() { # out_file
  local out_file="$1"
  if ! command -v dconf >/dev/null 2>&1; then soft_warn "skip dconf backup: tool not found"; return 0; fi
  save "$out_file" required python3 -I "$HELPERS/desktop-settings.py" backup "$DE_ID"
}

# --- Backup per DE ---
backup_gnome() {
  local helper
  helper="$HELPERS/gnome-extensions.sh"
  if DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" backup; then
    backup_dconf "$NON_STOW_DIR/gnome/gnome-settings.dconf"
  else
    soft_warn "GNOME inventory unavailable. Keeping previous GNOME backup."
  fi
}
# Back up current system or configuration state into snapshot files.
backup_cinnamon(){ backup_dconf "$NON_STOW_DIR/cinnamon/cinnamon-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_mate()    { backup_dconf "$NON_STOW_DIR/mate/mate-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_cosmic()  { backup_dconf "$NON_STOW_DIR/cosmic/cosmic-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_xfce() {
  local src="$HOME/.config/xfce4"
  local outdir="$NON_STOW_DIR/xfce/.config/xfce4"
  if [[ ! -d "$src" ]]; then log_warn "skip Xfce backup: source not found"; return 0; fi
  copy_tree "$src" "$outdir"
}
# Back up current system or configuration state into snapshot files.
backup_kde() {
  local plasmoids_src="$HOME/.local/share/plasma/plasmoids"
  local plasmoids_out="$NON_STOW_DIR/kde/plasmoids"
  if [[ -d "$plasmoids_src" ]]; then
    copy_tree "$plasmoids_src" "$plasmoids_out"
  else
    log_warn "skip KDE plasmoids backup: source not found"
  fi
  copy_file "$HOME/.config/kglobalshortcutsrc" "$NON_STOW_DIR/kde/config/kglobalshortcutsrc"
  copy_file "$HOME/.config/khotkeysrc" "$NON_STOW_DIR/kde/config/khotkeysrc"
}

# --- Dev backups: Python ---
backup_python() {
  local base="$NON_STOW_DIR/dev/python"
  if command -v python3 >/dev/null && python3 -m pip --version >/dev/null 2>&1; then
    save "$base/global-requirements-python3.txt" list python3 -I "$HELPERS/python-inventory.py" user
  else
    missing_inventory "skip python global backup: python3/pip not found"
  fi
  if command -v pyenv >/dev/null; then
    save "$base/pyenv-versions.txt" list pyenv versions --bare
  fi
  if command -v python3 >/dev/null; then
    save "$base/venvs.json" required python3 -I "$HELPERS/python-inventory.py" snapshot
  fi
}

emit_flatpak() {
  flatpak list --app --columns=ref,origin,installation |
    awk -F '\t' 'NF != 3 || !$1 || !$3 {exit 1} {print}' | LC_ALL=C sort -u
}

emit_uv() {
  uv tool list --color never | awk '
    /^- / || /^  / || /^$/ {next}
    $2 ~ /^v[0-9]/ {print $1 "==" substr($2,2); next}
    {exit 1}' | LC_ALL=C sort -u
}

emit_pipx() {
  pipx list --json | python3 -c '
import json, sys
tools = json.load(sys.stdin)["venvs"]
for key in sorted(tools):
    pkg = tools[key]["metadata"]["main_package"]
    name, version = pkg["package"], pkg["package_version"]
    if not name or not version:
        raise ValueError("Missing pipx package or version")
    print(f"{name}=={version}")'
}

backup_inventory() {
  local tool=$1 file=$2
  if command -v "$tool" >/dev/null; then
    save "$NON_STOW_DIR/$file" list "emit_$tool"
  else
    missing_inventory "skip $tool inventory: tool not found"
  fi
}

emit_npm() {
  npm ls -g --depth=0 --json | node -e '
    const data = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const deps = data.dependencies || {};
    if (data.error || Array.isArray(deps) || typeof deps !== "object")
      throw Error("Invalid npm inventory");
    for (const name of Object.keys(deps).sort()) {
      const version = deps[name].version;
      if (!version || !/^(@[\w.-]+\/)?[\w.-]+$/.test(name) || !/^[\w.+-]+$/.test(version))
        throw Error("Invalid npm package or version: " + name);
      console.log(name + "@" + version);
    }'
}

emit_node_versions() {
  local root dir version
  for root in "${NVM_DIR:-$HOME/.nvm}/versions/node" \
              "${FNM_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/fnm}/node-versions" \
              "$HOME/.fnm/node-versions" "${ASDF_DATA_DIR:-$HOME/.asdf}/installs/nodejs"; do
    [[ -d $root ]] || continue
    [[ -r $root && -x $root ]] || return 1
    for dir in "$root"/*; do
      [[ -d $dir ]] || continue
      version=${dir##*/}
      [[ $version =~ ^v?[0-9]+[.][0-9]+[.][0-9]+$ ]] || continue
      [[ -x $dir/bin/node || -x $dir/installation/bin/node ]] || continue
      printf 'v%s\n' "${version#v}"
    done
  done | LC_ALL=C sort -u
}

backup_node() {
  local base="$NON_STOW_DIR/dev/node"
  if command -v node >/dev/null; then
    save "$base/node-current-version.txt" required node -v
  fi
  save "$base/node-installed-versions.txt" optional emit_node_versions
  if command -v npm >/dev/null; then
    save "$base/npm-global-packages.txt" list emit_npm
  else
    missing_inventory "skip npm globals backup: npm not found"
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

# Parse `cargo install --list` output into "crate@version" lines.
emit_cargo_installed_crates() {
  cargo install --list 2>/dev/null | awk '/^[^[:space:]][^:]* v[^[:space:]]+:$/ {name=$1; ver=$2; sub(/^v/,"",ver); sub(/:$/,"",ver); print name "@" ver}'
}

emit_bun_globals() { emit_package_json_dependencies "$1" | sort -u; }

# --- Dev backups: Bun ---
backup_bun() {
  local base="$NON_STOW_DIR/dev/bun" src="$HOME/.bun/install/global"
  if command -v bun >/dev/null; then
    save "$base/bun-version.txt" required bun --version
  else
    missing_inventory "skip Bun version: bun not found"
  fi
  if [[ -f $src/package.json ]]; then
    local before=$SOFT_WARNINGS
    save "$base/bun-global-packages.txt" list emit_bun_globals "$src/package.json"
    if (( SOFT_WARNINGS == before )); then
      copy_file "$src/package.json" "$base/package.json"
      copy_file "$src/bun.lock" "$base/bun.lock"
    fi
  else
    log_warn "skip Bun globals: package.json not found"
  fi
}

emit_toolchains() { rustup toolchain list | awk '{print $1}' | sort -u; }
emit_targets() { rustup target list --installed | sort -u; }

backup_rust() {
  local base="$NON_STOW_DIR/dev/rust" tool
  for tool in rustup rustc cargo; do
    if command -v "$tool" >/dev/null; then
      save "$base/$tool-version.txt" required "$tool" --version
    else
      missing_inventory "skip $tool: tool not found"
    fi
  done
  if command -v rustup >/dev/null; then
    save "$base/rustup-toolchains.txt" list emit_toolchains
    save "$base/rustup-targets.txt" list emit_targets
  fi
  if command -v cargo >/dev/null; then
    save "$base/cargo-installed-crates.txt" list emit_cargo_installed_crates
  fi
}

# --- Run tasks ---
backup_desktop() {
  case "$DE_ID" in
    gnome)    backup_gnome ;;
    cinnamon) backup_cinnamon ;;
    mate)     backup_mate ;;
    cosmic)   backup_cosmic ;;
    xfce)     backup_xfce ;;
    kde)      backup_kde ;;
    *)        missing_inventory "skip desktop backup: '$DE_ID' not specifically supported" ;;
  esac
}

for name in $sections; do
  [[ -z $selected || " $selected " == *" $name "* ]] || continue
  section "$name"
  case "$name" in
    packages) export_packages ;;
    flatpak) backup_inventory flatpak packages/flatpak-apps.tsv ;;
    uv|pipx) backup_inventory "$name" "dev/python/$name-tools.txt" ;;
    *) "backup_$name" ;;
  esac
done

section "Summary"
if [[ $DRY_RUN == true ]]; then
  log_dry "Previewed ${selected:-$sections}. No backups written."
elif [[ "$SOFT_WARNINGS" -gt 0 ]]; then
  log_warn "backup completed with $SOFT_WARNINGS warning(s)"
  log_info "output: $(format_path "$NON_STOW_DIR")"
  exit 1
else
  log_ok "backup completed successfully"
  log_ok "output: $(format_path "$NON_STOW_DIR")"
fi
