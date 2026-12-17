"""Portable user-site pins and home-relative virtual environment snapshots."""
import json
import re
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
ROOTS = (".virtualenvs", ".venvs", "venvs")
SINGLE = (".venv", "venv")
PIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*==[0-9A-Za-z][A-Za-z0-9_.!+-]*")


def pins(lines):
    result = []
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if PIN.fullmatch(line):
            result.append(line)
        elif line.startswith(("-e ", "--editable ")) or " @ " in line:
            print("[WARN] Omitted a nonportable direct or editable requirement", file=sys.stderr)
        else:
            raise ValueError("Unsupported Python requirement. Expected name==version")
    return sorted(set(result))


def freeze(pip, user):
    cmd = pip + ["freeze", "--user" if user else "--local"]
    return pins(subprocess.check_output(cmd, text=True).splitlines())


def environments():
    for root in ROOTS:
        parent = HOME / root
        if parent.is_dir() and not parent.is_symlink():
            yield from sorted(parent.iterdir())
    for name in SINGLE:
        yield HOME / name


def snapshot():
    envs = {}
    for path in environments():
        if path.is_symlink() or not path.is_dir():
            continue
        pip = path / "bin/pip"
        if pip.is_file():
            envs[str(path.relative_to(HOME))] = freeze([str(pip)], False)
        elif (path / "pyvenv.cfg").exists():
            raise ValueError(f"Cannot snapshot {path} without pip")
    print(json.dumps(envs, indent=2, sort_keys=True))


def load(base):
    manifest = base / "venvs.json"
    if manifest.exists():
        records = json.loads(manifest.read_text())
    else:
        records = {}
        for file in sorted((base / "venvs").glob("*-requirements.txt")):
            name = file.name[:-len("-requirements.txt")]
            matches = [f"{r}/{name}" for r in ROOTS if (HOME / r / name).is_dir()]
            if name in SINGLE and (HOME / name).is_dir():
                matches.append(name)
            if len(matches) > 1:
                raise ValueError(f"Ambiguous legacy environment {name}. Back up again.")
            records[matches[0] if matches else ".venvs/" + name] = file.read_text().splitlines()
    result = {}
    for key, specs in records.items():
        parts = key.split("/")
        if key not in SINGLE and not (len(parts) == 2 and parts[0] in ROOTS
                                     and parts[1] not in ("", ".", "..")):
            raise ValueError("Invalid relative environment path")
        target = HOME / key
        if target.is_symlink() or target.parent.is_symlink() or not isinstance(specs, list):
            raise ValueError("Unsafe environment path or invalid requirements")
        result[target] = pins(specs)
    return result


def normalized(spec):
    name, version = spec.split("==")
    return re.sub(r"[-_.]+", "-", name.lower()) + "==" + version


def restore(base, mode):
    records = load(base)
    user = base / "global-requirements-python3.txt"
    if user.exists():
        records[None] = pins(user.read_text().splitlines())
    for path, specs in records.items():
        label = path or "Python user site"
        if mode == "preview":
            print(f"[DRY] {label} ({len(specs)} pins)")
            continue
        if path and not path.exists() and mode == "apply":
            subprocess.run([sys.executable, "-m", "venv", str(path)], check=True)
        pip = [str(path / "bin/pip")] if path else [sys.executable, "-m", "pip"]
        if path and not Path(pip[0]).is_file():
            raise ValueError(f"Missing pip in {path}")
        if not path and specs and sys.prefix != sys.base_prefix:
            raise ValueError("Deactivate the active virtual environment before restoring user packages")
        if not specs:
            continue
        def missing():
            installed = {normalized(item) for item in freeze(pip, path is None)}
            return [item for item in specs if normalized(item) not in installed]
        pending = missing()
        if pending and mode == "apply":
            subprocess.run(pip + ["install"] + ([] if path else ["--user"]) + pending, check=True)
            pending = missing()
        if pending:
            raise ValueError(f"{label} is missing {len(pending)} saved pins")


if __name__ == "__main__":
    action = sys.argv[1]
    if action == "user":
        if sys.prefix != sys.base_prefix:
            sys.exit("Deactivate the active virtual environment before backing up user packages")
        for pin in freeze([sys.executable, "-m", "pip"], True):
            print(pin)
    elif action == "snapshot":
        snapshot()
    elif action in ("apply", "preview", "verify"):
        restore(Path(sys.argv[2]), action)
    else:
        sys.exit(2)
