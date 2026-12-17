"""Read-only checks for restore checkpoints. A mismatch must never be cached."""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

stage, checkout, desktop, *packages = sys.argv[1:]
home = Path.home()
root = Path(checkout)
saved = root / "non_stow"
base = saved / "dev" / stage
helpers = Path(__file__).parent


def output(*args):
    return subprocess.check_output(args, text=True, stdin=subprocess.DEVNULL).strip()


def records(file):
    if not file.is_file():
        return []
    return [s for s in file.read_text().splitlines() if s and not s.startswith("#")]


def require(ok, label):
    if not ok:
        sys.exit(f"[ERROR] {stage} verification failed for {label}")


def contains(expected, installed, label):
    missing = set(expected) - set(installed)
    require(not missing, f"{label} ({len(missing)} missing)")


def check_node():
    wanted = records(base / "node-current-version.txt")
    versions = records(base / "node-installed-versions.txt")
    if wanted or versions:
        active = output("node", "-v").lstrip("v")
        if wanted:
            require(active == wanted[0].lstrip("v"), "active Node version")
        data = Path(os.getenv("XDG_DATA_HOME", home / ".local/share"))
        for version in versions:
            v = version.lstrip("v")
            require(re.fullmatch(r"\d+\.\d+\.\d+", v), "version format")
            paths = [Path(os.getenv("NVM_DIR", home / ".nvm")) / f"versions/node/v{v}/bin/node",
                     Path(os.getenv("ASDF_DATA_DIR", home / ".asdf")) / f"installs/nodejs/{v}/bin/node"]
            for fnm in (Path(os.getenv("FNM_DIR", data / "fnm")), home / ".fnm"):
                paths.append(fnm / f"node-versions/v{v}/installation/bin/node")
            require(v == active or any(p.is_file() and os.access(p, os.X_OK) for p in paths), version)
    specs = records(base / "npm-global-packages.txt")
    if specs:
        deps = json.loads(output("npm", "ls", "-g", "--depth=0", "--json")).get("dependencies", {})
        contains(specs, set(deps) | {f"{k}@{v['version']}" for k, v in deps.items()}, "npm packages")


def check_desktop():
    folder = saved / desktop
    if not folder.is_dir():
        return
    if desktop in ("kde", "xfce"):
        source, dest = (("plasmoids", ".local/share/plasma/plasmoids") if desktop == "kde"
                        else (".config/xfce4", ".config/xfce4"))
        if desktop == "kde":
            for name in ("kglobalshortcutsrc", "khotkeysrc"):
                source_file = folder / "config" / name
                if source_file.is_file():
                    require((home / ".config" / name).read_bytes() == source_file.read_bytes(), name)
        for file in (folder / source).rglob("*"):
            if file.is_file():
                target = home / dest / file.relative_to(folder / source)
                require(target.is_file() and target.read_bytes() == file.read_bytes(), file.name)
        return
    file = folder / f"{desktop}-settings.dconf"
    if file.exists():
        output(sys.executable, "-I", helpers / "desktop-settings.py", "verify", desktop, file)
    if desktop == "gnome" and (folder / "extensions.txt").exists():
        known = set(records(folder / "extensions.txt") + records(folder / "extensions-system.txt"))
        contains(known, output("gnome-extensions", "list").splitlines(), "extensions")
        enabled = set(output("gnome-extensions", "list", "--enabled").splitlines())
        require(known & enabled == set(records(folder / "extensions-enabled.txt")), "enabled extensions")


def check_rust():
    version = records(base / "rustc-version.txt")
    if version:
        pin = version[0].split()[1]
        if re.fullmatch(r"\d+\.\d+\.\d+", pin):
            os.environ["RUSTUP_TOOLCHAIN"] = pin
            require(output("rustc", "--version").split()[1] == pin, "compiler version")
    tools = records(base / "rustup-toolchains.txt")
    if tools:
        contains(tools, [s.split()[0] for s in output("rustup", "toolchain", "list").splitlines()], "toolchains")
    targets = records(base / "rustup-targets.txt")
    if targets:
        contains(targets, output("rustup", "target", "list", "--installed").splitlines(), "targets")
    crates = records(base / "cargo-installed-crates.txt")
    if crates:
        installed = re.findall(r"^(\S+) v([^ :]+)", output("cargo", "install", "--list"), re.M)
        contains(crates, {n for n, _ in installed} | {n + "@" + v for n, v in installed}, "crates")


def check():
    if stage == "stow":
        for pkg in packages:
            if not (root / pkg).is_dir() or (root / pkg).is_symlink():
                continue
            result = subprocess.run(["stow", "-n", "-v", "-d", root, "-t", home, "-S", pkg],
                                    capture_output=True, text=True, check=True)
            require(not re.search(r"^(LINK|MKDIR|UNLINK):", result.stderr + result.stdout, re.M), pkg)
            if pkg == "docker":
                live = home / ".docker/config.json"
                require(live.is_file() and not live.is_symlink(), "private Docker config")
    elif stage == "desktop":
        check_desktop()
    elif stage == "node":
        check_node()
    elif stage == "rust":
        check_rust()
    elif stage == "bun":
        version = records(base / "bun-version.txt")
        if version:
            require(output("bun", "--version") == version[0], "Bun version")
        modules = Path(os.getenv("BUN_INSTALL", home / ".bun")) / "install/global/node_modules"
        specs = records(base / "bun-global-packages.txt")
        if (base / "package.json").exists() and (base / "bun.lock").is_file():
            specs = output("bun", "-e", """
                const fs = require("fs");
                const lock = Bun.JSONC.parse(fs.readFileSync(process.argv[1], "utf8"));
                const deps = JSON.parse(fs.readFileSync(process.argv[2], "utf8")).dependencies || {};
                for (const [name, range] of Object.entries(deps)) {
                    const pin = lock.packages?.[name]?.[0];
                    console.log(pin?.startsWith(name+"@") ? pin : name+"@"+range);
                }
            """, base / "bun.lock", base / "package.json").splitlines()
        elif not specs and (base / "package.json").is_file():
            deps = json.loads((base / "package.json").read_text()).get("dependencies", {})
            specs = [f"{name}@{version}" for name, version in deps.items()]
        for spec in specs:
            name, _, version = spec.rpartition("@")
            file = modules / (name or spec) / "package.json"
            require(file.is_file(), "Bun package")
            if name and re.fullmatch(r"\d+\.\d+\.\d+.*", version):
                require(json.loads(file.read_text())["version"] == version, "Bun package version")
    elif stage == "python":
        output(sys.executable, "-I", helpers / "python-inventory.py", "verify", base)
        versions = set(records(base / "pyenv-versions.txt")) - {"system"}
        if versions:
            contains(versions, output("pyenv", "versions", "--bare").splitlines(), "pyenv versions")
    elif stage == "flatpak":
        apps = records(saved / "packages/flatpak-apps.tsv")
        if apps:
            contains(apps, output("flatpak", "list", "--app", "--columns=ref,origin,installation").splitlines(), "apps and origins")
    elif stage in ("uv", "pipx"):
        tools = records(saved / "dev/python" / (stage + "-tools.txt"))
        if not tools:
            return
        if stage == "uv":
            installed = re.findall(r"^(\S+) v(\S+)", output("uv", "tool", "list", "--color", "never"), re.M)
        else:
            entries = json.loads(output("pipx", "list", "--json"))["venvs"].values()
            items = [e["metadata"]["main_package"] for e in entries]
            installed = [(p["package"], p["package_version"]) for p in items]
        contains(tools, [name + "==" + version for name, version in installed], "tools")
    else:
        sys.exit("Unknown verification section")


try:
    check()
except (OSError, ValueError, KeyError, IndexError, subprocess.CalledProcessError) as exc:
    sys.exit(f"[ERROR] Cannot verify {stage} ({type(exc).__name__})")
