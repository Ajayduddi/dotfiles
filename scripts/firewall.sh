#!/usr/bin/env bash
# Update threat-intelligence blocklists for the post-migration firewall layout.
#
# firewalld is intentionally kept for normal zone/service management. Large IP
# lists are staged as source files and applied by the native nftables builder:
#   /usr/local/sbin/pi-nft-blocklists-build
#
# Do not reintroduce firewalld ipsets or rich rules for these large lists.

set -Eeuo pipefail
umask 077

SCRIPT_NAME=$(basename "$0")
SCRIPT_VERSION="2.0.0"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/firewall-update.conf"
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.dotfiles}"
BACKUP_DIR="${BACKUP_DIR:-$DOTFILES_DIR/firewall_backups}"
CACHE_DIR="${CACHE_DIR:-$DOTFILES_DIR/.firewall_cache}"

SRC_DIR="${PI_NFT_SRC_DIR:-/var/lib/pi-nft-blocklists/src}"
BUILDER="${PI_NFT_BUILDER:-/usr/local/sbin/pi-nft-blocklists-build}"
SERVICE_NAME="${PI_NFT_SERVICE:-pi-nft-blocklists.service}"
NFT_TABLE="${PI_NFT_TABLE:-pi_blocklists}"
CONFIG_DIR="${PI_NFT_CONFIG_DIR:-/etc/pi-nft-blocklists}"
NFT_OUTPUT="${PI_NFT_OUTPUT:-$CONFIG_DIR/pi-blocklists.nft}"
LOG_FILE="${PI_NFT_LOG:-/var/lib/pi-nft-blocklists/build.log}"
SERVICE_FILE="${PI_NFT_SERVICE_FILE:-/etc/systemd/system/$SERVICE_NAME}"

DOWNLOAD_TIMEOUT="${DOWNLOAD_TIMEOUT:-45}"
DOWNLOAD_RETRIES="${DOWNLOAD_RETRIES:-3}"
CACHE_EXPIRY_HOURS="${CACHE_EXPIRY_HOURS:-6}"
MIN_IPS_THRESHOLD="${MIN_IPS_THRESHOLD:-10}"
MAX_BACKUPS_TO_KEEP="${MAX_BACKUPS_TO_KEEP:-10}"
MAX_BACKUP_AGE_DAYS="${MAX_BACKUP_AGE_DAYS:-30}"
VERIFY_TIMEOUT="${VERIFY_TIMEOUT:-12}"

DRY_RUN=false
VERBOSE=false
FORCE=false
AUTO_UPDATE=false
STRICT_EXIT="${STRICT_EXIT:-false}"
CUSTOM_SOURCES=""
ENABLE_SPECIALIZED_SOURCES=false
ENABLE_PROXY_BLOCKING=false
ENABLE_CRYPTO_MINING_BLOCKING=false
STATUS_ONLY=false
SETUP_BACKEND=false
SKIP_AUTO_SETUP=false
RESTART_SERVICE=true
CLEANUP_LEGACY_FIREWALLD=false
NO_CACHE=false
REPLACE_MANAGED_SOURCES="${REPLACE_MANAGED_SOURCES:-true}"
ALLOW_UFW_NFT_COEXISTENCE="${ALLOW_UFW_NFT_COEXISTENCE:-false}"

TMP_DIR=""
DOWNLOAD_CMD=""
SUDO_CMD="sudo"
OS_ID="unknown"
OS_NAME="unknown"
OS_FAMILY="unknown"
PACKAGE_MANAGER="unknown"
FIREWALL_MANAGER="none"
SCRIPT_ERRORS=0
CRITICAL_ERROR=false
SOURCE_PREFLIGHT_FAILED=false
SUCCESSFUL_DOWNLOADS=0
FAILED_DOWNLOADS=0
TOTAL_SOURCES_PROCESSED=0
MALWARE_COUNT=0
SUSPICIOUS_COUNT=0

MALWARE_SOURCES=(
    "https://raw.githubusercontent.com/stamparm/ipsum/master/ipsum.txt"
    "https://www.spamhaus.org/drop/drop.txt"
    "https://cinsscore.com/list/ci-badguys.txt"
    "https://rules.emergingthreats.net/blockrules/compromised-ips.txt"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/cybercrime.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_level1.netset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/feodo_badips.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/et_block.netset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/spamhaus_edrop.netset"
)

SUSPICIOUS_SOURCES=(
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_level2.netset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/tor_exits.ipset"
    "https://www.dshield.org/block.txt"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/dshield_30d.netset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/botscout.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/cleantalk_new_1d.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/greensnow.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/bruteforceblocker.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/stopforumspam.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/blocklist_de.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/php_harvesters.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/php_spammers.ipset"
)

SPECIALIZED_SOURCES=(
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/cta_cryptowall.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/sslproxies.ipset"
    "https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_level3.netset"
)

log_info() {
    printf "%b\n" "${GREEN}[OK]${NC} $*"
}

log_warn() {
    printf "%b\n" "${YELLOW}[WARN]${NC} $*"
    SCRIPT_ERRORS=$((SCRIPT_ERRORS + 1))
}

log_error() {
    printf "%b\n" "${RED}[ERROR]${NC} $*"
    SCRIPT_ERRORS=$((SCRIPT_ERRORS + 1))
}

log_critical() {
    printf "%b\n" "${RED}[CRITICAL]${NC} $*"
    CRITICAL_ERROR=true
    SCRIPT_ERRORS=$((SCRIPT_ERRORS + 1))
}

log_debug() {
    if [ "$VERBOSE" = true ]; then
        printf "%b\n" "${CYAN}[DEBUG]${NC} $*" >&2
    fi
}

log_section() {
    printf "\n%b\n" "${BLUE}== $* ==${NC}"
}

show_help() {
    cat <<EOF
$SCRIPT_NAME v$SCRIPT_VERSION

Updates large firewall blocklists using the native nftables migration layout.

Usage:
  $SCRIPT_NAME [options]

Options:
  -n, --dry-run                 Download and normalize, but do not install/apply
  -v, --verbose                 Show detailed output and verification
  -f, --force                   Continue through low-count warnings
  -a, --auto-update             Non-interactive mode for scheduled runs
  -s, --sources FILE            Use custom sources
      --status                  Show current firewalld/nftables blocklist status
      --setup-backend           Install/update native nftables backend for this distro
      --no-auto-setup           Do not auto-install missing backend pieces
      --restart-service         Restart pi-nft-blocklists.service after applying
      --no-restart-service      Apply with builder only; do not restart systemd service
      --cleanup-legacy-firewalld
                                Remove old firewalld blocklist ipsets/rich rules
      --preserve-extra-sources  Keep existing malware/suspicious source files in $SRC_DIR
      --allow-ufw-nft-coexistence
                                Allow native nftables blocklists while ufw is active
      --strict-exit             Exit non-zero on warnings/errors
      --no-cache                Always refetch remote sources
      --enable-specialized      Include extra broad/specialized feeds
      --enable-proxy-blocking   Include proxy/Tor feeds
      --enable-crypto-blocking  Include crypto/C2 feeds
      --enable-all-sources      Enable all optional feed groups
  -h, --help                    Show this help

Custom sources file:
  Empty lines and # comments are ignored.
  Supported line formats:
    malware https://example/list.txt
    suspicious https://example/list.txt
    https://example/list.txt              # defaults to suspicious

Production paths:
  Source dir: $SRC_DIR
  Builder:    $BUILDER
  Service:    $SERVICE_NAME
  NFT table:  inet $NFT_TABLE

Backend setup:
  Fedora/RHEL: installs nftables/python3/curl with dnf/dnf5 when needed.
  Ubuntu/Debian: installs nftables/python3/curl/ca-certificates with apt.
  Firewall manager detection is adaptive: firewalld, ufw, or native nftables only.
EOF
}

parse_arguments() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            -n|--dry-run) DRY_RUN=true ;;
            -v|--verbose) VERBOSE=true ;;
            -f|--force) FORCE=true ;;
            -a|--auto-update) AUTO_UPDATE=true ;;
            -s|--sources)
                if [ "$#" -lt 2 ] || [[ "${2:-}" == -* ]]; then
                    log_error "--sources requires a file path"
                    return 1
                fi
                CUSTOM_SOURCES="$2"
                shift
                ;;
            --status) STATUS_ONLY=true ;;
            --setup-backend) SETUP_BACKEND=true ;;
            --no-auto-setup) SKIP_AUTO_SETUP=true ;;
            --restart-service) RESTART_SERVICE=true ;;
            --no-restart-service) RESTART_SERVICE=false ;;
            --cleanup-legacy-firewalld) CLEANUP_LEGACY_FIREWALLD=true ;;
            --preserve-extra-sources) REPLACE_MANAGED_SOURCES=false ;;
            --allow-ufw-nft-coexistence) ALLOW_UFW_NFT_COEXISTENCE=true ;;
            --strict-exit) STRICT_EXIT=true ;;
            --no-cache) NO_CACHE=true ;;
            --enable-specialized) ENABLE_SPECIALIZED_SOURCES=true ;;
            --enable-proxy-blocking) ENABLE_PROXY_BLOCKING=true ;;
            --enable-crypto-blocking) ENABLE_CRYPTO_MINING_BLOCKING=true ;;
            --enable-all-sources)
                ENABLE_SPECIALIZED_SOURCES=true
                ENABLE_PROXY_BLOCKING=true
                ENABLE_CRYPTO_MINING_BLOCKING=true
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                show_help
                return 1
                ;;
        esac
        shift
    done
}

load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck source=/dev/null
        source "$CONFIG_FILE"
        log_debug "Loaded config: $CONFIG_FILE"
    fi
}

# shellcheck disable=SC2329 # Invoked by the EXIT trap installed in main().
cleanup() {
    local exit_code=$?
    if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
    return "$exit_code"
}

confirm_action() {
    local prompt="$1"
    if [ "$FORCE" = true ] || [ "$AUTO_UPDATE" = true ]; then
        return 0
    fi
    if [ "$DRY_RUN" = true ]; then
        log_debug "Dry run: would ask confirmation for: $prompt"
        return 1
    fi
    read -r -p "$prompt [y/N] " reply
    case "$reply" in
        y|Y|yes|YES|Yes) return 0 ;;
        *) return 1 ;;
    esac
}

run_sudo() {
    if [ "$DRY_RUN" = true ]; then
        printf "%b\n" "${YELLOW}[DRY-RUN]${NC} sudo $*"
        return 0
    fi
    if [ -n "$SUDO_CMD" ]; then
        "$SUDO_CMD" "$@"
    else
        "$@"
    fi
}

run_timeout() {
    local seconds="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$seconds" "$@"
    else
        "$@"
    fi
}

run_sudo_timeout() {
    local seconds="$1"
    shift
    if [ "$DRY_RUN" = true ]; then
        printf "%b\n" "${YELLOW}[DRY-RUN]${NC} sudo $*"
        return 0
    fi
    if command -v timeout >/dev/null 2>&1; then
        if [ -n "$SUDO_CMD" ]; then
            "$SUDO_CMD" timeout "$seconds" "$@"
        else
            timeout "$seconds" "$@"
        fi
    else
        if [ -n "$SUDO_CMD" ]; then
            "$SUDO_CMD" "$@"
        else
            "$@"
        fi
    fi
}

detect_system() {
    OS_ID="unknown"
    OS_NAME="$(uname -s)"
    OS_FAMILY="unknown"
    PACKAGE_MANAGER="unknown"
    FIREWALL_MANAGER="none"

    if [ -r /etc/os-release ]; then
        # shellcheck source=/dev/null
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_NAME="${PRETTY_NAME:-$OS_ID}"
        case " ${ID:-} ${ID_LIKE:-} " in
            *" debian "*|*" ubuntu "*) OS_FAMILY="debian" ;;
            *" fedora "*|*" rhel "*|*" centos "*) OS_FAMILY="rhel" ;;
            *" arch "*) OS_FAMILY="arch" ;;
            *) OS_FAMILY="${ID:-unknown}" ;;
        esac
    fi

    if command -v dnf5 >/dev/null 2>&1; then
        PACKAGE_MANAGER="dnf5"
    elif command -v dnf >/dev/null 2>&1; then
        PACKAGE_MANAGER="dnf"
    elif command -v apt-get >/dev/null 2>&1; then
        PACKAGE_MANAGER="apt-get"
    elif command -v pacman >/dev/null 2>&1; then
        PACKAGE_MANAGER="pacman"
    elif command -v zypper >/dev/null 2>&1; then
        PACKAGE_MANAGER="zypper"
    fi

    if command -v firewall-cmd >/dev/null 2>&1; then
        FIREWALL_MANAGER="firewalld"
    elif command -v ufw >/dev/null 2>&1; then
        FIREWALL_MANAGER="ufw"
    elif command -v nft >/dev/null 2>&1; then
        FIREWALL_MANAGER="nftables"
    fi

    log_debug "Detected system: os=$OS_NAME family=$OS_FAMILY package_manager=$PACKAGE_MANAGER firewall_manager=$FIREWALL_MANAGER"
}

setup_workspace() {
    TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/firewall-update.XXXXXX")
    mkdir -p "$BACKUP_DIR" "$CACHE_DIR"
    chmod 700 "$BACKUP_DIR" "$CACHE_DIR" "$TMP_DIR"
}

detect_download_tool() {
    if command -v curl >/dev/null 2>&1; then
        DOWNLOAD_CMD="curl"
    elif command -v wget >/dev/null 2>&1; then
        DOWNLOAD_CMD="wget"
    else
        log_critical "Neither curl nor wget is installed"
        return 1
    fi
}

check_sudo() {
    if [ "$DRY_RUN" = true ] || [ "$(id -u)" -eq 0 ]; then
        [ "$(id -u)" -eq 0 ] && SUDO_CMD=""
        return 0
    fi
    if ! sudo -n true 2>/dev/null; then
        log_info "Sudo is required to install sources and apply nftables rules"
        sudo -v
    fi
}

get_ufw_status() {
    run_sudo_timeout "$VERIFY_TIMEOUT" ufw status 2>&1
}

ufw_is_active() {
    local status_output
    status_output=$(get_ufw_status) || return 1
    printf "%s\n" "$status_output" | grep -qi '^Status:[[:space:]]*active'
}

check_ufw_nftables_policy() {
    if [ "$FIREWALL_MANAGER" != "ufw" ]; then
        return 0
    fi

    if ! ufw_is_active; then
        log_info "ufw is installed but not active; native nftables blocklist table is safe to manage"
        return 0
    fi

    if [ "$ALLOW_UFW_NFT_COEXISTENCE" = true ]; then
        log_warn "ufw is active; proceeding with separate native nftables table because --allow-ufw-nft-coexistence was set"
        return 0
    fi

    log_critical "ufw is active. Ubuntu docs warn against mixing ufw with direct native nftables rules; disable ufw or rerun with --allow-ufw-nft-coexistence after reviewing policy interactions."
    return 1
}

check_prerequisites() {
    log_section "Preflight"
    detect_system
    detect_download_tool || return 1
    check_sudo || return 1

    if ! command -v nft >/dev/null 2>&1; then
        log_critical "nft command not found. Run with --setup-backend to install nftables for this distro."
        return 1
    fi

    if [ "$DRY_RUN" = false ] && [ ! -x "$BUILDER" ]; then
        log_critical "Native nftables builder is missing or not executable: $BUILDER. Run with --setup-backend first."
        return 1
    fi

    case "$FIREWALL_MANAGER" in
        firewalld)
            if run_timeout "$VERIFY_TIMEOUT" firewall-cmd --state >/dev/null 2>&1; then
                log_info "firewalld is responsive"
            else
                log_warn "firewalld did not respond quickly; native blocklist updates can still proceed"
            fi
            ;;
        ufw)
            if get_ufw_status >/dev/null; then
                log_info "ufw is available"
            else
                log_warn "ufw status check failed; native blocklist updates can still proceed"
            fi
            check_ufw_nftables_policy || return 1
            ;;
        nftables)
            log_info "No firewalld/ufw detected; using native nftables blocklist table only"
            ;;
        *)
            log_warn "No supported firewall manager detected; native nftables blocklist updates can still proceed"
            ;;
    esac

    log_info "System: $OS_NAME ($OS_FAMILY), firewall manager: $FIREWALL_MANAGER"
    log_info "Using $DOWNLOAD_CMD for downloads"
}

install_backend_packages() {
    log_section "Install Backend Packages"

    case "$PACKAGE_MANAGER" in
        apt-get)
            run_sudo apt-get update
            run_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y nftables python3 curl ca-certificates
            ;;
        dnf5|dnf)
            run_sudo "$PACKAGE_MANAGER" install -y nftables python3 curl ca-certificates
            ;;
        pacman)
            run_sudo pacman -S --needed --noconfirm nftables python curl ca-certificates
            ;;
        zypper)
            run_sudo zypper --non-interactive install nftables python3 curl ca-certificates
            ;;
        *)
            if command -v nft >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
                log_info "Required backend commands already exist"
            else
                log_critical "Unsupported package manager: $PACKAGE_MANAGER. Install nftables, python3, curl, and ca-certificates manually."
                return 1
            fi
            ;;
    esac

    log_info "Backend package check complete"
}

write_backend_builder() {
    local builder_tmp="$TMP_DIR/pi-nft-blocklists-build"

    cat > "$builder_tmp" <<'PYEOF'
#!/usr/bin/env python3
import ipaddress
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

SRC_DIR = Path('__SRC_DIR__')
OUT = Path('__NFT_OUTPUT__')
LOG = Path('__LOG_FILE__')
TABLE = '__NFT_TABLE__'
NAMES = ['malware-blocklist', 'suspicious-blocklist']

v4 = {name: set() for name in NAMES}
v6 = {name: set() for name in NAMES}
skipped = []

def classify_name(path):
    name = path.name.lower()
    if 'suspicious' in name:
        return 'suspicious-blocklist'
    if 'malware' in name or 'data' in name:
        return 'malware-blocklist'
    return None

def add_entry(name, text, source):
    text = text.strip()
    if not text or text.startswith('#'):
        return
    text = text.split('#', 1)[0].strip()
    try:
        if '/' in text:
            parsed = ipaddress.ip_network(text, strict=False)
            item = str(parsed)
        else:
            parsed = ipaddress.ip_address(text)
            item = str(parsed)
        if parsed.version == 4:
            v4[name].add(item)
        else:
            v6[name].add(item)
    except Exception as exc:
        skipped.append(f'{source}: {text}: {exc}')

def parse_xml(path, name):
    for _event, elem in ET.iterparse(path, events=('end',)):
        if elem.tag == 'entry' and elem.text:
            add_entry(name, elem.text, str(path))
        elem.clear()

def parse_raw(path, name):
    for line in path.read_text(errors='ignore').splitlines():
        match = re.search(r'<entry>(.*?)</entry>', line)
        add_entry(name, match.group(1) if match else line, str(path))

for path in sorted(SRC_DIR.iterdir() if SRC_DIR.exists() else []):
    if not path.is_file():
        continue
    name = classify_name(path)
    if not name:
        continue
    try:
        head = path.read_text(errors='ignore')[:100].lstrip()
        if path.suffix.lower() == '.xml' or head.startswith('<?xml'):
            parse_xml(path, name)
        else:
            parse_raw(path, name)
    except Exception as exc:
        skipped.append(f'{path}: parse failed: {exc}')

OUT.parent.mkdir(parents=True, exist_ok=True)
LOG.parent.mkdir(parents=True, exist_ok=True)

def sort_key(item):
    parsed = ipaddress.ip_network(item, strict=False) if '/' in item else ipaddress.ip_address(item)
    address = parsed.network_address if hasattr(parsed, 'network_address') else parsed
    prefix = getattr(parsed, 'prefixlen', 999)
    return (parsed.version, int(address), prefix)

def write_set(handle, set_name, set_type, items):
    handle.write(f'  set {set_name} {{\n')
    handle.write(f'    type {set_type}\n')
    handle.write('    flags interval\n')
    handle.write('    auto-merge\n')
    if items:
        handle.write('    elements = {\n')
        for item in sorted(items, key=sort_key):
            handle.write(f'      {item},\n')
        handle.write('    }\n')
    handle.write('  }\n\n')

with OUT.open('w') as handle:
    handle.write('# Generated by __BUILDER__. Do not edit by hand.\n')
    handle.write(f'destroy table inet {TABLE}\n')
    handle.write(f'table inet {TABLE} {{\n')
    for name in NAMES:
        safe = name.replace('-', '_')
        write_set(handle, safe + '_v4', 'ipv4_addr', v4[name])
        write_set(handle, safe + '_v6', 'ipv6_addr', v6[name])
    handle.write('  chain input {\n')
    handle.write('    type filter hook input priority -310; policy accept;\n')
    handle.write('    ct state established,related accept\n')
    handle.write('    iifname "lo" accept\n')
    for name in NAMES:
        safe = name.replace('-', '_')
        handle.write(f'    ip saddr @{safe}_v4 counter drop\n')
        handle.write(f'    ip6 saddr @{safe}_v6 counter drop\n')
    handle.write('  }\n')
    handle.write('  chain forward {\n')
    handle.write('    type filter hook forward priority -310; policy accept;\n')
    handle.write('    ct state established,related accept\n')
    for name in NAMES:
        safe = name.replace('-', '_')
        handle.write(f'    ip saddr @{safe}_v4 counter drop\n')
        handle.write(f'    ip6 saddr @{safe}_v6 counter drop\n')
    handle.write('  }\n')
    handle.write('}\n')

with LOG.open('w') as handle:
    for name in NAMES:
        handle.write(f'{name}: ipv4={len(v4[name])} ipv6={len(v6[name])}\n')
    handle.write(f'skipped={len(skipped)}\n')
    for item in skipped[:1000]:
        handle.write(item + '\n')

print(OUT)
print(LOG.read_text())
subprocess.run(['nft', '-c', '-f', str(OUT)], check=True)
subprocess.run(['nft', '-f', str(OUT)], check=True)
PYEOF

    sed -i \
        -e "s|__SRC_DIR__|$(sed_escape_replacement "$SRC_DIR")|g" \
        -e "s|__NFT_OUTPUT__|$(sed_escape_replacement "$NFT_OUTPUT")|g" \
        -e "s|__LOG_FILE__|$(sed_escape_replacement "$LOG_FILE")|g" \
        -e "s|__NFT_TABLE__|$(sed_escape_replacement "$NFT_TABLE")|g" \
        -e "s|__BUILDER__|$(sed_escape_replacement "$BUILDER")|g" \
        "$builder_tmp"
    chmod 0755 "$builder_tmp"
    run_sudo install -m 0755 "$builder_tmp" "$BUILDER"
    if [ "$DRY_RUN" = true ]; then
        log_info "Would install builder: $BUILDER"
    else
        log_info "Installed builder: $BUILDER"
    fi
}

write_backend_service() {
    local service_tmp="$TMP_DIR/$SERVICE_NAME"

    cat > "$service_tmp" <<EOF
[Unit]
Description=Native nftables large blocklist sets
Documentation=man:nft(8)
Wants=network-online.target
After=network-online.target firewalld.service ufw.service nftables.service

[Service]
Type=oneshot
ExecStart=$BUILDER
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    run_sudo install -m 0644 "$service_tmp" "$SERVICE_FILE"
    run_sudo systemctl daemon-reload
    run_sudo systemctl enable "$SERVICE_NAME"
    if [ "$DRY_RUN" = true ]; then
        log_info "Would install and enable service: $SERVICE_NAME"
    else
        log_info "Installed and enabled service: $SERVICE_NAME"
    fi
}

setup_backend() {
    log_section "Setup Native nftables Backend"
    detect_system
    check_sudo || return 1

    log_info "System: $OS_NAME ($OS_FAMILY), package manager: $PACKAGE_MANAGER, firewall manager: $FIREWALL_MANAGER"

    install_backend_packages || return 1
    run_sudo install -d -m 0755 "$SRC_DIR"
    run_sudo install -d -m 0755 "$CONFIG_DIR"
    run_sudo install -d -m 0755 "$(dirname "$LOG_FILE")"
    write_backend_builder || return 1
    write_backend_service || return 1

    case "$FIREWALL_MANAGER" in
        firewalld)
            log_info "firewalld is responsive"
            ;;
        ufw)
            if ufw_is_active; then
                log_warn "ufw is active. Backend was installed, but live updates will require disabling ufw or passing --allow-ufw-nft-coexistence."
            else
                log_info "Ubuntu/Debian ufw detected but not active; native nftables blocklist backend is ready"
            fi
            ;;
        nftables|none)
            log_info "No zone firewall manager detected; native nftables blocklist service is ready"
            ;;
    esac

    log_info "Backend setup complete. Run: sudo bash $0 --auto-update --verbose --restart-service"
}

backend_needs_setup() {
    [ -x "$BUILDER" ] || return 0
    [ -f "$SERVICE_FILE" ] || return 0
    command -v nft >/dev/null 2>&1 || return 0
    command -v python3 >/dev/null 2>&1 || return 0
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

ensure_backend_ready() {
    detect_system
    if [ "$SKIP_AUTO_SETUP" = true ]; then
        log_debug "Auto setup disabled by --no-auto-setup"
        return 0
    fi

    if backend_needs_setup; then
        log_info "Native nftables backend is missing or incomplete; running automatic setup"
        setup_backend || return 1
        detect_system
    else
        log_debug "Native nftables backend already present"
    fi
}

sed_escape_replacement() {
    local value="$1"
    value=${value//\\/\\\\}
    value=${value//&/\\&}
    value=${value//|/\\|}
    printf "%s" "$value"
}

cache_key_for_url() {
    printf "%s" "$1" | sed 's/[^A-Za-z0-9._-]/_/g'
}

cache_is_fresh() {
    local file="$1"
    local max_age=$((CACHE_EXPIRY_HOURS * 3600))
    local now mtime

    [ "$NO_CACHE" = true ] && return 1
    [ -s "$file" ] || return 1
    now=$(date +%s)
    if mtime=$(stat -c %Y "$file" 2>/dev/null); then
        :
    elif mtime=$(stat -f %m "$file" 2>/dev/null); then
        :
    else
        return 1
    fi
    [ $((now - mtime)) -le "$max_age" ]
}

download_url() {
    local url="$1"
    local output="$2"

    case "$DOWNLOAD_CMD" in
        curl)
            curl -fsSL --connect-timeout 15 --max-time "$DOWNLOAD_TIMEOUT" "$url" -o "$output"
            ;;
        wget)
            wget -q -T "$DOWNLOAD_TIMEOUT" -t "$DOWNLOAD_RETRIES" -O "$output" "$url"
            ;;
        *)
            return 1
            ;;
    esac
}

fetch_source() {
    local category="$1"
    local url="$2"
    local index="$3"
    local output="$TMP_DIR/${category}_${index}.raw"
    local cache_file
    local attempt=1

    cache_file="$CACHE_DIR/$(cache_key_for_url "$url").cache"

    if cache_is_fresh "$cache_file"; then
        cp "$cache_file" "$output"
        log_debug "Cache hit: $url"
        printf "%s" "$output"
        return 0
    fi

    while [ "$attempt" -le "$DOWNLOAD_RETRIES" ]; do
        if download_url "$url" "$output" && [ -s "$output" ]; then
            cp "$output" "$cache_file" 2>/dev/null || true
            printf "%s" "$output"
            return 0
        fi
        attempt=$((attempt + 1))
        [ "$attempt" -le "$DOWNLOAD_RETRIES" ] && sleep 1
    done

    rm -f "$output"
    return 1
}

append_default_sources() {
    local malware_file="$1"
    local suspicious_file="$2"

    printf "%s\n" "${MALWARE_SOURCES[@]}" >> "$malware_file"
    printf "%s\n" "${SUSPICIOUS_SOURCES[@]}" >> "$suspicious_file"

    if [ "$ENABLE_SPECIALIZED_SOURCES" = true ]; then
        printf "%s\n" "${SPECIALIZED_SOURCES[@]}" >> "$suspicious_file"
    fi

    if [ "$ENABLE_PROXY_BLOCKING" = true ]; then
        cat >> "$suspicious_file" <<EOF
https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_proxies.netset
https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/tor_exits.ipset
https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/sslproxies.ipset
https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/socks_proxy.ipset
EOF
    fi

    if [ "$ENABLE_CRYPTO_MINING_BLOCKING" = true ]; then
        cat >> "$suspicious_file" <<EOF
https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/cta_cryptowall.ipset
EOF
    fi
}

load_source_lists() {
    local malware_file="$TMP_DIR/malware.sources"
    local suspicious_file="$TMP_DIR/suspicious.sources"
    local category url first rest line=""

    : > "$malware_file"
    : > "$suspicious_file"

    if [ -n "$CUSTOM_SOURCES" ]; then
        if [ ! -f "$CUSTOM_SOURCES" ]; then
            log_critical "Custom sources file not found: $CUSTOM_SOURCES"
            SOURCE_PREFLIGHT_FAILED=true
            return 1
        fi

        while IFS= read -r line || [ -n "$line" ]; do
            line=${line%%#*}
            line=$(printf "%s" "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            [ -z "$line" ] && continue

            first=${line%%[[:space:]]*}
            rest=${line#"$first"}
            rest=$(printf "%s" "$rest" | sed 's/^[[:space:]]*//')

            case "$first" in
                malware|MALWARE)
                    category="malware"
                    url="$rest"
                    ;;
                suspicious|SUSPICIOUS)
                    category="suspicious"
                    url="$rest"
                    ;;
                http://*|https://*)
                    category="suspicious"
                    url="$first"
                    ;;
                *)
                    log_error "Invalid custom source line: $line"
                    SOURCE_PREFLIGHT_FAILED=true
                    continue
                    ;;
            esac

            if [[ ! "$url" =~ ^https?://[^[:space:]]+$ ]]; then
                log_error "Invalid source URL: $url"
                SOURCE_PREFLIGHT_FAILED=true
                continue
            fi

            if [ "$category" = "malware" ]; then
                printf "%s\n" "$url" >> "$malware_file"
            else
                printf "%s\n" "$url" >> "$suspicious_file"
            fi
        done < "$CUSTOM_SOURCES"
    else
        append_default_sources "$malware_file" "$suspicious_file"
    fi

    sort -u "$malware_file" -o "$malware_file"
    sort -u "$suspicious_file" -o "$suspicious_file"

    if [ ! -s "$malware_file" ] && [ ! -s "$suspicious_file" ]; then
        log_critical "No source URLs are available"
        SOURCE_PREFLIGHT_FAILED=true
        return 1
    fi
}

extract_ip_candidates() {
    local input="$1"
    local output="$2"

    tr -d '\r' < "$input" |
        sed 's/[;,].*$//;s/#.*$//;s/^[[:space:]]*//;s/[[:space:]]*$//' |
        awk '
            NF == 0 { next }
            /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+[[:space:]]+[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+[[:space:]]+[0-9]+/ {
                split($1, a, ".")
                if (a[4] == "0") print $1 "/" $3
                next
            }
            {
                for (i = 1; i <= NF; i++) {
                    token = $i
                    gsub(/^[<({[]+|[>)}\]]+$/, "", token)
                    if (token ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/) print token
                    else if (token ~ /^[0-9A-Fa-f:]+(\/[0-9]+)?$/ && token ~ /:/) print token
                }
            }
        ' >> "$output"
}

normalize_candidates() {
    local input="$1"
    local output="$2"

    awk '
        function valid_v4(addr, cidr, parts, i) {
            split(addr, parts, ".")
            if (length(parts) != 4) return 0
            for (i = 1; i <= 4; i++) {
                if (parts[i] !~ /^[0-9]+$/ || parts[i] < 0 || parts[i] > 255) return 0
            }
            if (cidr != "" && (cidr !~ /^[0-9]+$/ || cidr < 0 || cidr > 32)) return 0
            return 1
        }
        function valid_v6(token, cidr) {
            if (token !~ /^[0-9A-Fa-f:]+$/ || token !~ /:/) return 0
            if (cidr != "" && (cidr !~ /^[0-9]+$/ || cidr < 0 || cidr > 128)) return 0
            return 1
        }
        {
            token = $1
            cidr = ""
            base = token
            if (index(token, "/") > 0) {
                split(token, p, "/")
                base = p[1]
                cidr = p[2]
            }
            if (base ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
                if (valid_v4(base, cidr)) print token
            } else if (valid_v6(base, cidr)) {
                print token
            }
        }
    ' "$input" | sort -u > "$output"
}

download_and_prepare_category() {
    local category="$1"
    local sources_file="$2"
    local candidates="$TMP_DIR/${category}.candidates"
    local output="$TMP_DIR/${category}-blocklist.txt"
    local index=0
    local raw_file url="" count

    : > "$candidates"

    while IFS= read -r url || [ -n "$url" ]; do
        [ -z "$url" ] && continue
        index=$((index + 1))
        TOTAL_SOURCES_PROCESSED=$((TOTAL_SOURCES_PROCESSED + 1))
        log_debug "Fetching $category source $index: $url"
        if raw_file=$(fetch_source "$category" "$url" "$index"); then
            extract_ip_candidates "$raw_file" "$candidates"
            SUCCESSFUL_DOWNLOADS=$((SUCCESSFUL_DOWNLOADS + 1))
        else
            log_warn "Failed to fetch $category source: $url"
            FAILED_DOWNLOADS=$((FAILED_DOWNLOADS + 1))
        fi
    done < "$sources_file"

    normalize_candidates "$candidates" "$output"
    count=$(wc -l < "$output" 2>/dev/null || printf "0")
    log_info "Prepared $count $category entries"
}

prepare_blocklists() {
    log_section "Download And Normalize"
    load_source_lists || return 1

    download_and_prepare_category "malware" "$TMP_DIR/malware.sources"
    download_and_prepare_category "suspicious" "$TMP_DIR/suspicious.sources"

    MALWARE_COUNT=$(wc -l < "$TMP_DIR/malware-blocklist.txt" 2>/dev/null || printf "0")
    SUSPICIOUS_COUNT=$(wc -l < "$TMP_DIR/suspicious-blocklist.txt" 2>/dev/null || printf "0")

    if [ "$MALWARE_COUNT" -lt "$MIN_IPS_THRESHOLD" ]; then
        log_warn "Malware list has only $MALWARE_COUNT entries"
        if [ "$FORCE" = false ] && [ "$AUTO_UPDATE" = false ]; then
            confirm_action "Continue with a low malware entry count?" || return 1
        fi
    fi

    if [ "$SUSPICIOUS_COUNT" -lt "$MIN_IPS_THRESHOLD" ]; then
        log_warn "Suspicious list has only $SUSPICIOUS_COUNT entries"
        if [ "$FORCE" = false ] && [ "$AUTO_UPDATE" = false ]; then
            confirm_action "Continue with a low suspicious entry count?" || return 1
        fi
    fi

    if [ $((MALWARE_COUNT + SUSPICIOUS_COUNT)) -eq 0 ]; then
        log_critical "No valid blocklist entries were prepared; refusing to install empty lists"
        return 1
    fi

    if [ "$SUCCESSFUL_DOWNLOADS" -eq 0 ]; then
        log_critical "No sources downloaded successfully"
        SOURCE_PREFLIGHT_FAILED=true
        return 1
    fi
}

backup_existing_sources() {
    local stamp backup_path
    stamp=$(date +%Y%m%d_%H%M%S)
    backup_path="$BACKUP_DIR/pi-nft-blocklists-src-$stamp"

    log_section "Backup"
    if [ "$DRY_RUN" = true ]; then
        log_debug "Would back up $SRC_DIR to $backup_path"
        return 0
    fi

    mkdir -p "$backup_path"
    chmod 700 "$backup_path"

    if run_sudo test -d "$SRC_DIR"; then
        run_sudo cp -a "$SRC_DIR/." "$backup_path/" 2>/dev/null || {
            log_warn "Could not copy all existing source files into $backup_path"
            return 0
        }
        log_info "Backed up existing source files to $backup_path"
    else
        log_info "No existing source directory to back up"
    fi
}

install_sources() {
    local malware_src="$TMP_DIR/malware-blocklist.txt"
    local suspicious_src="$TMP_DIR/suspicious-blocklist.txt"

    log_section "Install Sources"
    if [ "$DRY_RUN" = true ]; then
        log_info "Would install source files into $SRC_DIR"
        if [ "$REPLACE_MANAGED_SOURCES" = true ]; then
            log_info "Would replace existing malware/suspicious source files in $SRC_DIR"
        else
            log_info "Would preserve existing extra source files in $SRC_DIR"
        fi
        log_info "Malware entries: $MALWARE_COUNT"
        log_info "Suspicious entries: $SUSPICIOUS_COUNT"
        return 0
    fi

    run_sudo install -d -m 0755 "$SRC_DIR"
    run_sudo install -m 0644 "$malware_src" "$SRC_DIR/malware-blocklist.txt.new"
    run_sudo install -m 0644 "$suspicious_src" "$SRC_DIR/suspicious-blocklist.txt.new"

    if [ "$REPLACE_MANAGED_SOURCES" = true ]; then
        run_sudo find "$SRC_DIR" -maxdepth 1 -type f '(' -iname '*malware*' -o -iname '*suspicious*' ')' \
            ! -name 'malware-blocklist.txt.new' \
            ! -name 'suspicious-blocklist.txt.new' \
            -delete
    fi

    run_sudo mv "$SRC_DIR/malware-blocklist.txt.new" "$SRC_DIR/malware-blocklist.txt"
    run_sudo mv "$SRC_DIR/suspicious-blocklist.txt.new" "$SRC_DIR/suspicious-blocklist.txt"

    log_info "Installed source files under $SRC_DIR"
}

apply_native_blocklists() {
    log_section "Apply Native nftables Blocklists"

    if [ "$DRY_RUN" = true ]; then
        log_info "Would run $BUILDER"
        if [ "$RESTART_SERVICE" = true ]; then
            log_info "Would restart $SERVICE_NAME"
        else
            log_info "Would skip service restart"
        fi
        return 0
    fi

    run_sudo "$BUILDER"
    log_info "Builder completed"

    if [ "$RESTART_SERVICE" = true ]; then
        run_sudo systemctl restart "$SERVICE_NAME"
        log_info "Restarted $SERVICE_NAME"
    elif systemctl is-enabled "$SERVICE_NAME" >/dev/null 2>&1; then
        log_debug "$SERVICE_NAME is enabled for boot persistence"
    else
        log_warn "$SERVICE_NAME is not enabled. Enable it if blocklists should persist across boot."
    fi
}

backup_firewalld_legacy_state() {
    local stamp file
    stamp=$(date +%Y%m%d_%H%M%S)
    file="$BACKUP_DIR/firewalld-legacy-state-$stamp.txt"

    {
        printf "firewalld legacy state backup: %s\n\n" "$(date)"
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --get-ipsets || true
        printf "\nPermanent ipsets:\n"
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --permanent --get-ipsets || true
        printf "\nAll zones:\n"
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --list-all-zones || true
        printf "\nPermanent zones:\n"
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --permanent --list-all-zones || true
    } > "$file" 2>&1

    log_info "Backed up firewalld legacy state to $file"
}

cleanup_legacy_firewalld() {
    log_section "Cleanup Legacy firewalld Blocklists"

    if ! command -v firewall-cmd >/dev/null 2>&1; then
        log_warn "firewall-cmd not found; legacy cleanup skipped"
        return 0
    fi

    if [ "$CLEANUP_LEGACY_FIREWALLD" != true ]; then
        log_debug "Legacy cleanup not requested"
        return 0
    fi

    if ! confirm_action "Remove old firewalld malware/suspicious ipsets and rich rules?"; then
        log_warn "Legacy firewalld cleanup skipped by user"
        return 0
    fi

    backup_firewalld_legacy_state

    if [ "$DRY_RUN" = true ]; then
        log_info "Would remove old firewalld blocklist ipsets and rich rules"
        return 0
    fi

    local zone rule ipset
    while IFS= read -r zone; do
        [ -z "$zone" ] && continue
        for ipset in malware-blocklist suspicious-blocklist; do
            rule="rule source ipset=\"$ipset\" drop"
            run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --permanent --zone="$zone" --remove-rich-rule="$rule" >/dev/null 2>&1 || true
            run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --zone="$zone" --remove-rich-rule="$rule" >/dev/null 2>&1 || true
        done
    done < <(run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --get-zones 2>/dev/null | tr ' ' '\n')

    for ipset in malware-blocklist suspicious-blocklist; do
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --permanent --delete-ipset="$ipset" >/dev/null 2>&1 || true
        run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --delete-ipset="$ipset" >/dev/null 2>&1 || true
    done

    run_sudo_timeout "$VERIFY_TIMEOUT" firewall-cmd --reload >/dev/null 2>&1 || log_warn "firewalld reload failed or timed out"
    log_info "Legacy firewalld blocklist cleanup attempted"
}

verify_state() {
    log_section "Verify"
    local nft_tables_output nft_sets_output ufw_status

    if [ "$DRY_RUN" = true ]; then
        log_info "Dry-run mode: skipped live nftables, systemd, and firewalld verification"
        return 0
    fi

    if command -v nft >/dev/null 2>&1; then
        if nft_tables_output=$(run_sudo_timeout "$VERIFY_TIMEOUT" nft list tables 2>&1); then
            if printf "%s\n" "$nft_tables_output" | grep -q "table inet $NFT_TABLE"; then
                log_info "nftables table inet $NFT_TABLE is present"
            else
                log_warn "nftables table inet $NFT_TABLE was not found"
            fi
        else
            log_warn "Could not list nftables tables: $nft_tables_output"
        fi

        if [ "$VERBOSE" = true ]; then
            printf "\n%s\n" "nft sets:"
            if nft_sets_output=$(run_sudo_timeout "$VERIFY_TIMEOUT" nft --terse list sets 2>&1); then
                printf "%s\n" "$nft_sets_output"
            else
                printf "%s\n" "$nft_sets_output"
            fi
        fi
    fi

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet "$SERVICE_NAME"; then
            log_info "$SERVICE_NAME is active"
        elif systemctl is-active "$SERVICE_NAME" >/dev/null 2>&1; then
            log_info "$SERVICE_NAME state: $(systemctl is-active "$SERVICE_NAME" 2>/dev/null)"
        else
            log_warn "$SERVICE_NAME is not active"
        fi

        if [ "$VERBOSE" = true ]; then
            printf "\n%s\n" "$SERVICE_NAME status:"
            systemctl status "$SERVICE_NAME" --no-pager --full 2>/dev/null || true
        fi
    fi

    if command -v firewall-cmd >/dev/null 2>&1; then
        if run_timeout "$VERIFY_TIMEOUT" firewall-cmd --state >/dev/null 2>&1; then
            log_info "firewalld state: $(run_timeout "$VERIFY_TIMEOUT" firewall-cmd --state 2>/dev/null)"
        else
            log_warn "firewalld state check failed or timed out"
        fi

        if run_timeout "$VERIFY_TIMEOUT" firewall-cmd --check-config >/dev/null 2>&1; then
            log_info "firewalld config check: success"
        else
            log_warn "firewalld config check failed or timed out"
        fi

        if [ "$VERBOSE" = true ]; then
            printf "\n%s\n" "firewalld ipsets:"
            run_timeout "$VERIFY_TIMEOUT" firewall-cmd --get-ipsets 2>/dev/null || true
            printf "\n%s\n" "firewalld active zones:"
            run_timeout "$VERIFY_TIMEOUT" firewall-cmd --get-active-zones 2>/dev/null || true
        fi
    fi

    if [ "$FIREWALL_MANAGER" = "ufw" ] && command -v ufw >/dev/null 2>&1; then
        if ufw_status=$(run_sudo_timeout "$VERIFY_TIMEOUT" ufw status verbose 2>&1); then
            log_info "ufw status check: success"
            if [ "$VERBOSE" = true ]; then
                printf "\n%s\n%s\n" "ufw status:" "$ufw_status"
            fi
        else
            log_warn "ufw status check failed: $ufw_status"
        fi
    fi

    if command -v ps >/dev/null 2>&1; then
        printf "\n%s\n" "firewalld process:"
        ps -C firewalld -o pid,ppid,pcpu,pmem,rss,vsz,etime,args 2>/dev/null || true
    fi
}

show_status() {
    log_section "Current Status"
    detect_system
    printf "System:     %s (%s)\n" "$OS_NAME" "$OS_FAMILY"
    printf "Firewall:   %s\n" "$FIREWALL_MANAGER"
    printf "Source dir: %s\n" "$SRC_DIR"
    printf "Builder:    %s\n" "$BUILDER"
    printf "Service:    %s\n" "$SERVICE_NAME"
    printf "NFT table:  inet %s\n" "$NFT_TABLE"

    if [ -r "$SRC_DIR" ]; then
        printf "\n%s\n" "Current source files:"
        find "$SRC_DIR" -maxdepth 1 -type f -printf "%f %s bytes\n" 2>/dev/null | sort || true
    elif [ -d "$SRC_DIR" ]; then
        printf "\n%s\n" "Current source files: $SRC_DIR is not readable without sudo"
    fi

    verify_state
}

generate_report() {
    local stamp report
    stamp=$(date +%Y%m%d_%H%M%S)
    report="$BACKUP_DIR/firewall_update_report_$stamp.txt"

    if [ "$DRY_RUN" = true ]; then
        log_debug "Would generate report at $report"
        return 0
    fi

    cat > "$report" <<EOF
FIREWALL UPDATE REPORT
======================
Date: $(date)
Script: $SCRIPT_NAME
Version: $SCRIPT_VERSION

Architecture:
- firewalld remains responsible for normal zones/services.
- Large blocklists are managed by native nftables table inet $NFT_TABLE.
- firewalld ipsets/rich rules are intentionally not used for malware/suspicious lists.

Sources:
- Total source URLs processed: $TOTAL_SOURCES_PROCESSED
- Successful downloads: $SUCCESSFUL_DOWNLOADS
- Failed downloads: $FAILED_DOWNLOADS

Prepared entries:
- Malware: $MALWARE_COUNT
- Suspicious: $SUSPICIOUS_COUNT

Installed paths:
- $SRC_DIR/malware-blocklist.txt
- $SRC_DIR/suspicious-blocklist.txt

Builder:
- $BUILDER

Service:
- $SERVICE_NAME
EOF

    log_info "Report written to $report"
}

cleanup_old_data() {
    [ -d "$BACKUP_DIR" ] || return 0

    find "$BACKUP_DIR" -type f -mtime +"$MAX_BACKUP_AGE_DAYS" -delete 2>/dev/null || true

    find "$BACKUP_DIR" -name "firewall_update_report_*.txt" -type f 2>/dev/null |
        sort -r |
        tail -n +"$((MAX_BACKUPS_TO_KEEP + 1))" |
        xargs -r rm -f 2>/dev/null || true

    find "$BACKUP_DIR" -maxdepth 1 -type d -name "pi-nft-blocklists-src-*" 2>/dev/null |
        sort -r |
        tail -n +"$((MAX_BACKUPS_TO_KEEP + 1))" |
        xargs -r rm -rf 2>/dev/null || true
}

main() {
    local start end elapsed rc=0

    printf "%b\n" "${BLUE}Native nftables firewall blocklist updater v$SCRIPT_VERSION${NC}"

    trap cleanup EXIT
    load_config
    parse_arguments "$@" || return 1
    setup_workspace

    if [ "$SETUP_BACKEND" = true ]; then
        setup_backend
        return $?
    fi

    if [ "$STATUS_ONLY" = true ]; then
        show_status
        return 0
    fi

    start=$(date +%s)

    ensure_backend_ready || rc=1
    if [ "$rc" -eq 0 ]; then
        check_prerequisites || rc=1
    fi
    if [ "$rc" -eq 0 ]; then
        prepare_blocklists || rc=1
    fi
    if [ "$rc" -eq 0 ]; then
        backup_existing_sources || rc=1
        install_sources || rc=1
        apply_native_blocklists || rc=1
        cleanup_legacy_firewalld || true
        verify_state || true
        generate_report || true
        cleanup_old_data || true
    fi

    end=$(date +%s)
    elapsed=$((end - start))

    if [ "$rc" -eq 0 ] && [ "$CRITICAL_ERROR" = false ]; then
        printf "\n%b\n" "${GREEN}Firewall blocklist update completed in ${elapsed}s${NC}"
    else
        printf "\n%b\n" "${RED}Firewall blocklist update failed after ${elapsed}s${NC}"
    fi

    printf "%s\n" "Summary: malware=$MALWARE_COUNT suspicious=$SUSPICIOUS_COUNT sources_ok=$SUCCESSFUL_DOWNLOADS sources_failed=$FAILED_DOWNLOADS"
    return "$rc"
}

MAIN_RC=0
if ! main "$@"; then
    MAIN_RC=1
fi

if [ "$SOURCE_PREFLIGHT_FAILED" = true ]; then
    exit 1
fi

if [ "$STRICT_EXIT" = true ] && { [ "$MAIN_RC" -ne 0 ] || [ "$CRITICAL_ERROR" = true ] || [ "$SCRIPT_ERRORS" -gt 0 ]; }; then
    exit 1
fi

exit "$MAIN_RC"
