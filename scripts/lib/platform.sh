#!/usr/bin/env bash
# Classify by the package manager that will actually read and write inventories.
detect_package_manager() {
  local tool
  if [[ $(uname -s) == Darwin ]]; then printf 'brew\n'; return; fi
  for tool in dnf5 dnf apt-get pacman zypper yum apk rpm; do
    if command -v "$tool" >/dev/null; then printf '%s\n' "$tool"; return; fi
  done
  printf 'unknown\n'
}

detect_os() {
  case ${1:-$(detect_package_manager)} in
    dnf5|dnf) echo fedora ;;
    yum|rpm) echo rpm ;;
    apt-get) echo debian ;;
    pacman) echo arch ;;
    zypper) echo opensuse ;;
    brew) echo mac ;;
    apk) echo alpine ;;
    *) echo unknown ;;
  esac
}

get_package_file() {
  case "$OS_ID" in
    debian|fedora|rpm|arch|opensuse|mac) printf '%s/packages/%s-packages.txt\n' "$NON_STOW_DIR" "$OS_ID" ;;
    *) printf '\n' ;;
  esac
}

detect_de() {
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

# Firewall policy also needs the exact distribution name and OS family.
# The caller reads OS_ID, OS_NAME and OS_FAMILY after detection.
# shellcheck disable=SC2034
detect_distribution() {
    OS_ID="unknown"
    OS_NAME="$(uname -s)"
    OS_FAMILY="unknown"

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
}
