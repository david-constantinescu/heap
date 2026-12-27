"""How much of the Claude and OpenCode Go plans is used, as OpenUsage on a Mac reads it. No window code here.

Each service is asked with the sign-in its own program keeps on this computer. The sign-in is only read, never
renewed or written (renewing would sign Claude Code out), and goes nowhere but to that service.
"""
import glob
import json
import os
import sqlite3
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta

CLAUDE_URL = "https://api.anthropic.com/api/oauth/usage"
OPENCODE_URL = "https://opencode.ai/zen/go/v1/usage"
CLAUDE_WINDOWS = (("five_hour", "Session"), ("seven_day", "Weekly"), ("seven_day_sonnet", "Sonnet weekly"))
OPENCODE_WINDOWS = (("rolling", "Session"), ("weekly", "Weekly"), ("monthly", "Monthly"))


class Problem(Exception):
    """Why there is no number, in words for the person."""


class _NoRedirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None  # the sign-in must not follow an answer somewhere else


def get_json(url, token, headers=None):
    request = urllib.request.Request(url, headers={"Authorization": "Bearer " + token, "Accept": "application/json",
                                                   "User-Agent": "heapos-dock", **(headers or {})})
    try:
        with urllib.request.build_opener(_NoRedirects).open(request, timeout=10) as reply:
            return json.load(reply)
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            raise Problem("The sign-in was not accepted. Open the program to sign in again.") from None
        if error.code == 429:
            raise Problem("Asked too often. It tries again later.") from None
        raise Problem("The service answered with error %d." % error.code) from None
    except (OSError, ValueError):
        raise Problem("Could not reach the service.") from None


def when(value):
    """A reset time as seconds since 1970, from a number (seconds or milliseconds) or an ISO date."""
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return value / 1000 if value > 1e11 else float(value)
    if isinstance(value, str):
        try:
            return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
        except ValueError:
            return None
    return None


def windows(body, names, used_key, reset_key):
    """[(name, percent used, reset time or None)] for the windows the answer has."""
    out = []
    for key, name in names:
        entry = body.get(key) if isinstance(body, dict) else None
        if not isinstance(entry, dict):
            continue
        used = entry.get(used_key)
        if isinstance(used, (int, float)):
            out.append((name, max(0.0, min(100.0, float(used))), when(entry.get(reset_key))))
    return out


def claude_token(home, now=None):
    """The token Claude Code holds, None if Claude Code was never signed in here."""
    try:
        with open(os.path.join(home, ".claude", ".credentials.json"), encoding="utf-8") as handle:
            oauth = json.load(handle).get("claudeAiOauth") or {}
    except (OSError, ValueError, AttributeError):
        return None
    token = oauth.get("accessToken")
    expires = when(oauth.get("expiresAt"))
    if token and expires and expires < (now or time.time()):
        raise Problem("The sign-in has run out. Use Claude Code once and it renews itself.")
    return token or None


def opencode_login(home):
    """(token, organisation or None) from OpenCode, or None when it is not signed in to OpenCode."""
    folder = os.path.join(home, ".local", "share", "opencode")
    found = {}
    try:
        with open(os.path.join(folder, "auth.json"), encoding="utf-8") as handle:
            found = {k: v for k, v in json.load(handle).items() if k.startswith("opencode")}
    except (OSError, ValueError, AttributeError):
        pass
    database = os.path.join(folder, "opencode.db")
    if os.path.exists(database):
        try:
            link = sqlite3.connect("file:%s?mode=ro" % database, uri=True, timeout=2)
            try:
                for name, value in link.execute("select integration_id, value from credential "
                                                "where integration_id like 'opencode%' order by time_updated"):
                    found[name] = json.loads(value)
            finally:
                link.close()
        except (sqlite3.Error, ValueError, TypeError):
            pass
    for name in sorted(found, key=lambda n: n != "opencode-go"):  # the Go sign-in first
        entry = found[name] if isinstance(found[name], dict) else {}
        token = entry.get("key") or entry.get("access")
        if token:
            metadata = entry.get("metadata") or {}
            return token, metadata.get("orgID") or metadata.get("orgId")
    return None


def claude(home, fetch=get_json):
    token = claude_token(home)
    if not token:
        raise Problem("Not signed in. Open Claude Code and sign in.")
    body = fetch(CLAUDE_URL, token, {"anthropic-beta": "oauth-2025-04-20"})
    out = windows(body, CLAUDE_WINDOWS, "utilization", "resets_at")
    return out + scoped_windows(body)


def scoped_windows(body):
    """Weekly limits that belong to one model (Fable and the like), which the answer lists apart."""
    out = []
    for entry in (body.get("limits") or []) if isinstance(body, dict) else []:
        try:
            if entry["kind"] == "weekly_scoped":
                name = entry["scope"]["model"]["display_name"]
                out.append((name + " weekly", max(0.0, min(100.0, float(entry["percent"]))), when(entry.get("resets_at"))))
        except (KeyError, TypeError, ValueError):
            continue
    extra = body.get("extra_usage") if isinstance(body, dict) else None
    if isinstance(extra, dict) and extra.get("is_enabled") and extra.get("monthly_limit"):
        share = 100.0 * float(extra.get("used_credits") or 0) / float(extra["monthly_limit"])
        out.append(("Extra usage", max(0.0, min(100.0, share)), None))
    return out


def claude_entries(home, since):
    """(time, tokens, dollars) of every answer in Claude Code's own session logs. It records no price."""
    seen = set()
    for path in glob.iglob(os.path.join(home, ".claude", "projects", "**", "*.jsonl"), recursive=True):
        try:
            if os.path.getmtime(path) < since:
                continue
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    if '"usage"' not in line:
                        continue
                    try:
                        entry = json.loads(line)
                        message = entry["message"]
                        used = message["usage"]
                        key = (message.get("id"), entry.get("requestId"))
                        at = when(entry["timestamp"])
                        tokens = sum(int(used.get(k) or 0) for k in (
                            "input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
                    except (ValueError, KeyError, TypeError, AttributeError):
                        continue
                    if at and at >= since and key not in seen:  # one answer is written once per part
                        seen.add(key)
                        yield at, tokens, 0.0
        except OSError:
            continue


def opencode_entries(home, since):
    """(time, tokens, dollars) of every answer in OpenCode's own history, whichever service gave it."""
    database = os.path.join(home, ".local", "share", "opencode", "opencode.db")
    if not os.path.exists(database):
        return
    try:
        link = sqlite3.connect("file:%s?mode=ro" % database, uri=True, timeout=2)
        try:
            rows = link.execute("select time_created, data from session_message "
                                "where type = 'assistant' and time_created >= ?", (int(since * 1000),)).fetchall()
        finally:
            link.close()
    except sqlite3.Error:
        return
    for created, data in rows:
        try:
            entry = json.loads(data)
            used = entry.get("tokens") or {}
            cache = used.get("cache") or {}
            tokens = sum(int(v or 0) for v in (used.get("input"), used.get("output"), used.get("reasoning"),
                                               cache.get("read"), cache.get("write")))
            yield created / 1000, tokens, float(entry.get("cost") or 0)
        except (ValueError, TypeError, AttributeError):
            continue


HISTORY = {"Claude": claude_entries, "OpenCode": opencode_entries}


def history(name, home, now=None):
    """[(label, tokens, dollars)] for today, yesterday and the last 30 days, by this computer's clock."""
    today = datetime.fromtimestamp(now or time.time()).replace(hour=0, minute=0, second=0, microsecond=0)
    yesterday = (today - timedelta(days=1)).timestamp()
    month = (today - timedelta(days=29)).timestamp()
    spans = (("Today", today.timestamp(), None), ("Yesterday", yesterday, today.timestamp()), ("Last 30 days", month, None))
    totals = [[0, 0.0] for _ in spans]
    for at, tokens, dollars in HISTORY[name](home, month):
        for total, (_label, start, end) in zip(totals, spans):
            if at >= start and (end is None or at < end):
                total[0] += tokens
                total[1] += dollars
    return [(span[0], total[0], total[1]) for span, total in zip(spans, totals)]


def amount(tokens, dollars):
    if tokens >= 1_000_000:
        text = "%.1fM tokens" % (tokens / 1_000_000)
    elif tokens >= 1000:
        text = "%dK tokens" % round(tokens / 1000)
    else:
        text = "%d tokens" % tokens
    return "$%.2f, %s" % (dollars, text) if dollars else text


def opencode(home, fetch=get_json):
    login = opencode_login(home)
    if not login:
        raise Problem("No OpenCode Go plan signed in (run “opencode auth login” for its limits).")
    token, organisation = login
    body = fetch(OPENCODE_URL, token, {"x-opencode-org-id": organisation} if organisation else {})
    return windows(body.get("usage") if isinstance(body, dict) else {}, OPENCODE_WINDOWS, "percent", "resetsAt")


SERVICES = (("Claude", claude), ("OpenCode", opencode))


def present(home):
    """Whether either program has been used here (otherwise the dock shows nothing)."""
    return (os.path.exists(os.path.join(home, ".claude", ".credentials.json"))
            or os.path.exists(os.path.join(home, ".local", "share", "opencode", "opencode.db")))


def read(home):
    """{name: (windows, problem, history)}; one service failing does not hide the other."""
    out = {}
    for name, ask in SERVICES:
        try:
            got = ask(home)
            result = (got, None if got else "The service sent no limits.")
        except Problem as problem:
            result = ([], str(problem))
        except Exception:  # an answer of a new shape must not stop the bar
            result = ([], "The answer could not be read.")
        try:
            past = history(name, home)
        except Exception:
            past = []
        out[name] = (*result, past)
    return out


def short(result):
    """What the bar says: the session's share; without a plan, what today cost; else a dash."""
    got, _problem, past = result
    if got:
        return "%d%%" % round(got[0][1])
    return "$%.2f" % past[0][2] if past and past[0][2] else "–"


def resets(at, now=None):
    if not at:
        return ""
    minutes = max(0, int((at - (now or time.time())) // 60))
    if minutes >= 48 * 60:
        return "resets in %d days" % (minutes // (24 * 60))
    if minutes >= 60:
        return "resets in %d h %d min" % (minutes // 60, minutes % 60)
    return "resets in %d min" % minutes
