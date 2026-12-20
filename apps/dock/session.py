"""What was open, kept up to date, and opened again at the next login. No gi imports.

The dock drives it: it writes the list shortly after windows change (so it survives a power cut too), stops
writing once the computer starts to shut down, and after the next login starts the apps again.
"""
import json
import os
import tempfile

# these bring back all their own windows and tabs: starting them once is enough
RESTORE_THEMSELVES = ("firefox", "org.mozilla.firefox", "code", "codium", "org.gnome.Ptyxis")
# never brought back: first-run guides and the installer
NEVER = ("org.heapos.Welcome", "org.heapos.Installer", "heap-installer")
MOST = 8  # windows of one app


def restores_itself(app_id):
    return any(app_id == name or app_id.startswith(name + "-") for name in RESTORE_THEMSELVES)


def path(env):
    home = env.get("HOME") or os.path.expanduser("~")
    return os.path.join(env.get("XDG_STATE_HOME") or os.path.join(home, ".local/state"), "heap", "session.json")


def _pair(value):
    if isinstance(value, list) and len(value) == 2 and all(isinstance(n, int) for n in value):
        return value
    return None


def snapshot(groups, installed):
    """One entry per window of an installed app, the window used last at the end (so it opens on top)."""
    found = []
    for app_id, windows in groups.items():
        if app_id in NEVER or not installed(app_id):
            continue
        for window in windows:
            if window.get("modal"):
                continue
            entry = {"app": app_id}
            workspace = (window.get("workspace") or {}).get("id")
            if isinstance(workspace, int) and workspace > 0:
                entry["workspace"] = workspace
            for key in ("at", "size"):
                if _pair(window.get(key)):
                    entry[key] = window[key]
            recent = window.get("focusHistoryID", -1)
            found.append((recent if recent >= 0 else 1 << 30, len(found), entry))
    return [entry for _, _, entry in sorted(found, key=lambda item: (-item[0], item[1]))]


def load(file):
    try:
        with open(file, encoding="utf-8") as handle:
            saved = json.load(handle)
    except (OSError, ValueError):
        return []
    if not isinstance(saved, list):
        return []
    return [e for e in saved if isinstance(e, dict) and isinstance(e.get("app"), str)]


def save(file, entries):
    """Replaced whole, so a power cut leaves the old list and never half of one."""
    if entries == load(file) and os.path.exists(file):
        return
    os.makedirs(os.path.dirname(file), exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=os.path.dirname(file))
    with os.fdopen(handle, "w", encoding="utf-8") as out:
        json.dump(entries, out)
        out.flush()
        os.fsync(out.fileno())
    os.replace(temporary, file)


def launches(entries, installed):
    """The apps to start, in order."""
    started, counts = [], {}
    for entry in entries:
        app_id = entry["app"]
        if app_id in NEVER or not installed(app_id):
            continue
        counts[app_id] = counts.get(app_id, 0) + 1
        if counts[app_id] > (1 if restores_itself(app_id) else MOST):
            continue
        started.append(app_id)
    return started


def first_start(env):
    """True once per login: the dock restarting later must not open everything again."""
    marker = os.path.join(env.get("XDG_RUNTIME_DIR") or tempfile.gettempdir(), "heap-session")
    login = env.get("HYPRLAND_INSTANCE_SIGNATURE") or env.get("WAYLAND_DISPLAY") or "-"
    try:
        with open(marker, encoding="utf-8") as handle:
            if handle.read() == login:
                return False
    except OSError:
        pass
    with open(marker, "w", encoding="utf-8") as handle:
        handle.write(login)
    return True


class Placing:
    """Matches the windows that appear after a login to where they were."""

    def __init__(self, entries):
        self.waiting = list(entries)
        self.done = set()

    def match(self, groups):
        """(address, entry) for each window not placed before."""
        found = []
        for app_id, windows in groups.items():
            for window in windows:
                address = window.get("address")
                if not address or address in self.done or window.get("modal"):
                    continue
                for entry in self.waiting:
                    if entry["app"] == app_id:
                        self.waiting.remove(entry)
                        self.done.add(address)
                        found.append((address, entry))
                        break
        return found
