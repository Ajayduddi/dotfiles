#!/usr/bin/env bash
# Exercise inventories and failure handling without touching the real backup.
set -euo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/backup-dotfiles.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
node_bin=$(node -p process.execPath)
export HOME="$work" DOTFILES_DIR="$work" PATH="$work/bin:$PATH" DRY_RUN=false
mkdir "$work/bin"
ln -s "$node_bin" "$work/bin/node"
cd "$work"
mock() {
  printf '%s\n' '#!/usr/bin/env bash' "$2" > "bin/$1"
  chmod +x "bin/$1"
}
mock flatpak 'printf "org.demo.Test/x86_64/stable\tflathub\tuser\n"'
mock uv 'printf "ruff v0.1.2\n- ruff\n"'
mock pipx "echo '{\"venvs\":{\"black\":{\"metadata\":{\"main_package\":{\"package\":\"black\",\"package_version\":\"24.1\"}}}}}'"
mock npm "echo '{\"dependencies\":{\"@angular/cli\":{\"version\":\"19.0.1\"},\"cli\":{\"version\":\"2.0.0\"}}}'"
mock rpm 'exit 1'
mock repoquery 'exit 1'
mock dnf5 'printf "git\nvim\npodman\ndocker-ce\ndocker-ce-cli\ncontainerd.io\npodman-docker\n"'
run() { bash "$script" "$@" > "$work/output" 2>&1; }
run --only uv,pipx --dry-run
grep -Fq "No backups written" output
if grep -q "backup completed successfully" output; then exit 1; fi
if run --only unknown 2>/dev/null; then exit 1; fi
[[ ! -e non_stow ]]
run --only=flatpak,node --only uv,pipx
[[ ! -e non_stow/dev/rust && ! -e non_stow/packages/fedora-packages.txt ]]
diff -u <(printf '@angular/cli@19.0.1\ncli@2.0.0\n') non_stow/dev/node/npm-global-packages.txt
grep -Fxq 'black==24.1' non_stow/dev/python/pipx-tools.txt
grep -Fxq 'ruff==0.1.2' non_stow/dev/python/uv-tools.txt
grep -Fxq $'org.demo.Test/x86_64/stable\tflathub\tuser' non_stow/packages/flatpak-apps.tsv
run --only packages
grep -Fxq git non_stow/packages/fedora-packages.txt
grep -Fxq podman non_stow/packages/fedora-packages.txt
if grep -Eq 'docker|containerd.io' non_stow/packages/fedora-packages.txt; then exit 1; fi
cp -a non_stow previous
for tool in flatpak dnf5 uv; do mock "$tool" 'echo "partial v1.0"; exit 1'; done
mock npm "echo '{\"dependencies\":{}}'; exit 1"
mock pipx 'echo invalid'
if run --only flatpak,node,uv,pipx,packages 2>/dev/null; then exit 1; fi
grep -q '5 warning(s)' output
diff -r previous non_stow
mock flatpak 'exit 0'
run --only flatpak
[[ -f non_stow/packages/flatpak-apps.tsv && ! -s non_stow/packages/flatpak-apps.tsv ]]
echo "Backup inventory and failure tests passed."
