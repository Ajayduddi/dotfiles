"""Export, filter and verify selected dconf paths, including legacy root dumps."""
import re
import subprocess
import sys
from pathlib import Path

SCOPES = {
    "gnome": ("org/gnome/desktop", "org/gnome/mutter", "org/gnome/settings-daemon",
              "org/gnome/shell", "org/gnome/nautilus/preferences", "org/gtk/settings"),
    "cinnamon": ("org/cinnamon", "org/nemo/preferences"),
    "mate": ("org/mate",),
    "cosmic": ("com/system76/cosmic", "org/gnome/desktop/interface"),
}


def clean_shell_value(section, key, value):
    # Drop only the retired launcher, keeping the other application positions.
    if section == "org/gnome/desktop/notifications" and key == "application-children":
        item = r"'docker-desktop'"
    elif section == "org/gnome/shell" and key == "app-picker-layout":
        item = r"'docker-desktop[.]desktop': <\{'position': <[0-9]+>\}>"
    elif section == "org/gnome/shell" and key == "favorite-apps":
        item = r"'docker-desktop[.]desktop'"
    else:
        return value
    return re.sub(item + r", *|(?:, *)?" + item, "", value)


def parse(text, prefix=""):
    section = None
    for line in text.splitlines():
        if not line or line.startswith(("#", ";")):
            continue
        if line.startswith("[") and line.endswith("]"):
            group = line[1:-1]
            section = prefix + ("/" if prefix and group != "/" else "") + group.strip("/")
            if not re.fullmatch(r"[\w.:-]+(?:/[\w.:-]+)*", section):
                raise ValueError("Invalid dconf group")
        else:
            key, sep, value = line.partition("=")
            if section is None or not sep or not re.fullmatch(r"[\w-]+", key):
                raise ValueError("Invalid dconf entry")
            if section == "org/gnome/desktop/notifications/application/docker-desktop":
                continue
            if key in {"command-history", "looking-glass-history", "last-folder-path", "recent-files"}:
                continue
            if any(section == p or section.startswith(p + "/") for p in scopes):
                yield (section, key), clean_shell_value(section, key, value)


def live():
    settings = {}
    for prefix in scopes:
        data = subprocess.check_output(["dconf", "dump", "/" + prefix + "/"], text=True)
        settings.update(parse(data, prefix))
    return settings


def render(settings):
    group = None
    for (section, key), value in sorted(settings.items()):
        if group != section:
            print(f"[{section}]")
            group = section
        print(f"{key}={value}")


action, desktop = sys.argv[1:3]
scopes = SCOPES[desktop]
if action == "backup":
    render(live())
else:
    expected = dict(parse(Path(sys.argv[3]).read_text()))
    if not expected:
        sys.exit("No supported desktop settings in snapshot")
    if action == "filter":
        render(expected)
    elif action == "verify":
        current = live()
        missing = sum(current.get(key) != value for key, value in expected.items())
        if missing:
            sys.exit(f"{missing} desktop settings differ from the backup")
    else:
        sys.exit(2)
