#!/usr/bin/env python3
"""Play a journey through the real TUI on two catalogs and compare what it shows.

  BONE_BIN=/path/to/bone python3 tests/ab.py [--probe FILE:LINE]... OLD NEW JOURNEY...

OLD and NEW are catalog checkouts; a journey is tests/journeys/<name>.py, read
from NEW. Each journey is played on OLD, NEW and OLD again, every time in a
fresh home with the same path (a headless bone, its TUI in a private tmux
server, a scripted model). The screens it captures are compared after masking
clocks, timers, spinners and ids. It says, per journey:

  same      NEW showed what OLD showed
  differs   NEW showed something else (a diff follows)
  unstable  OLD differed from itself: the journey needs a firmer wait or a mask
  error     a Lua error on a screen or in the core's stderr

--probe FILE:LINE (repeatable) plays NEW once more with error("garden-probe")
put before that line, and expects it to fail or differ: proof the journey
reaches the line. It must be a line a statement can go before.

A journey module may set:
  PACKAGES  catalog packages to install (plugins/<n> into plugins/, tuis/<n>
            into libraries/)
  LIBRARY   a TUI library to use (one of PACKAGES)
  SIZE      (columns, rows), default (120, 40)
  SETTINGS  merged into settings.json
  MODEL     Lua: the body of the scripted model's complete(req); returns
            { content = ..., tool_calls = { { id, name, arguments } } }
  CORE      more Lua for core.lua
  FILES     {relative path: text} written into the work folder (~/work)
  MASKS     [(regex, replacement)] applied to every screen
and must define play(u). u has: type(text, enter=True), keys(*names) (tmux
key names: "Enter", "Escape", "C-o", "Down"), wait(text), wait_gone(text),
wait_for(predicate, label), screen(), snap(label) (waits for the screen to
settle, then records it), and call(method, params) (the core's RPC).
"""
from __future__ import annotations

import argparse
import difflib
import importlib.util
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

BONE = os.environ.get("BONE_BIN") or shutil.which("bone")
ROOT = Path(tempfile.gettempdir()) / "catalog-ab"
DEFAULT_MODEL = 'return { content = "ok" }'
MASKS = [
    (r"[\u2800-\u28ff\u25d0-\u25d3\u25dc-\u25e5|/\\-](?= ?(Working|Thinking|Waiting|running|Running))", "*"),
    (r"[\u2800-\u28ff]", "*"),
    (r"\b\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2})?(\.\d+)?Z?)?", "<date>"),
    (r"\b\d{1,2}:\d{2}(:\d{2})?( ?[AaPp][Mm])?\b", "<clock>"),
    (r"\b\d+(\.\d+)? ?(ms|s|sec|secs|m|min|mins|h)\b", "<t>"),
    (r"\b\d+m ?\d+s\b", "<t>"),
    (r"\b(just now|\d+ ?(second|minute|hour|day|sec|min|hr)s? ago)\b", "<ago>"),
    (r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b", "<id>"),
    (r"\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{8,}\b", "<id>"),
]
ERRORS = re.compile(r"Lua error|stack traceback|garden-probe|attempt to (call|index|compare|perform)")


class Failed(Exception):
    pass


class User:
    def __init__(self, journey, catalog: Path, home: Path):
        self.journey, self.catalog, self.home = journey, catalog, home
        self.config = home / ".bone"
        self.work = home / "work"
        self.sock = str(home / "bone.sock")
        self.tmux_name = "catalog-ab-%d" % os.getpid()
        self.snaps: list[tuple[str, str]] = []
        self.masks = MASKS + list(getattr(journey, "MASKS", []))
        self.server = None
        self.client = None
        self.serial = 0

    def tmux(self, *args):
        return subprocess.check_output(["tmux", "-L", self.tmux_name, "-f", "/dev/null", *args], text=True)

    def setup(self):
        if self.home.exists():
            shutil.rmtree(self.home)
        (self.config / "plugins").mkdir(parents=True)
        (self.config / "libraries").mkdir()
        self.work.mkdir()
        for name in getattr(self.journey, "PACKAGES", []):
            if (self.catalog / "plugins" / name).is_dir():
                shutil.copytree(self.catalog / "plugins" / name, self.config / "plugins" / name)
            elif (self.catalog / "tuis" / name).is_dir():
                shutil.copytree(self.catalog / "tuis" / name, self.config / "libraries" / name)
            else:
                raise Failed("no package %s in %s" % (name, self.catalog))
        library = getattr(self.journey, "LIBRARY", None)
        if library:
            (self.config / "library").write_text(library)
        settings = {"setup": {"skipped": True}, "update": {"check": False}}
        for key, value in getattr(self.journey, "SETTINGS", {}).items():
            if isinstance(value, dict) and isinstance(settings.get(key), dict):
                settings[key].update(value)
            else:
                settings[key] = value
        (self.config / "settings.json").write_text(json.dumps(settings))
        model = getattr(self.journey, "MODEL", DEFAULT_MODEL)
        (self.config / "core.lua").write_text(
            'bone.provider.register("garden", { complete = function(req)\n%s\nend })\n'
            'bone.config.providers.garden = { type = "garden", model = "garden-model" }\n'
            'bone.config.provider = "garden"\n%s\n' % (model, getattr(self.journey, "CORE", "")))
        for rel, text in getattr(self.journey, "FILES", {}).items():
            path = self.work / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)

    def env(self):
        return dict(os.environ, HOME=str(self.home), BONE_CONFIG_DIR=str(self.config),
                    TERM="tmux-256color", COLORTERM="truecolor", LANG="C.UTF-8", TZ="UTC")

    def start(self):
        self.errfile = open(self.home / "core.err", "w")
        self.server = subprocess.Popen([BONE, "--headless", "--listen", self.sock], cwd=self.work,
                                       env=self.env(), stdin=subprocess.DEVNULL,
                                       stdout=subprocess.DEVNULL, stderr=self.errfile)
        self.wait_for(lambda: Path(self.sock).exists(), "the core's socket", screen=False)
        cols, rows = getattr(self.journey, "SIZE", (120, 40))
        env = self.env()
        command = ["env"] + ["%s=%s" % (k, env[k]) for k in ("HOME", "BONE_CONFIG_DIR", "TZ", "LANG", "COLORTERM")]
        self.tmux("new-session", "-d", "-s", "ab", "-x", str(cols), "-y", str(rows), "-c", str(self.work),
                  shlex.join(command + [BONE, "--connect", self.sock]))
        self.tmux("set-option", "-t", "ab", "remain-on-exit", "on")
        self.settle("the TUI's first screen", need=lambda s: s.strip() != "")

    def stop(self):
        subprocess.run(["tmux", "-L", self.tmux_name, "kill-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if self.client:
            self.client.close()
        if self.server:
            self.server.terminate()
            try:
                self.server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.server.kill()
                self.server.wait()
            self.errfile.close()

    def screen(self):
        return self.tmux("capture-pane", "-p", "-t", "ab")

    def styled(self):
        return self.tmux("capture-pane", "-p", "-e", "-t", "ab")

    def masked(self, text):
        for pattern, repl in self.masks:
            text = re.sub(pattern, repl, text)
        return text.replace(str(self.home), "<home>")

    def mask(self, text):
        lines = [line.rstrip() for line in text.split("\n")]
        return self.masked("\n".join(lines).rstrip("\n"))

    def mask_styled(self, text):
        """The masks on the text between escape sequences; the style of a run
        of braille (spinners, the empty chat's animated dots) is masked too."""
        lines = [line.rstrip() for line in text.split("\n")]
        parts = re.split(r"(\x1b\[[0-9;:]*m)", "\n".join(lines).rstrip("\n"))
        out = []
        for i, part in enumerate(parts):
            if part.startswith("\x1b"):
                following = parts[i + 1] if i + 1 < len(parts) else ""
                dots = re.fullmatch(r"[⠀-⣿\s]*[⠀-⣿][⠀-⣿\s]*", following)
                out.append("" if dots else part)
            else:
                out.append(self.masked(part))
        return "".join(out)

    def wait_for(self, predicate, label, timeout=15, screen=True):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if predicate():
                return
            time.sleep(0.05)
        raise Failed("timed out waiting for %s\n%s" % (label, self.screen() if screen else ""))

    def wait(self, text, timeout=15):
        self.wait_for(lambda: text in self.screen(), repr(text), timeout)

    def wait_gone(self, text, timeout=15):
        self.wait_for(lambda: text not in self.screen(), "%r to go" % text, timeout)

    def settle(self, label, need=lambda s: True, timeout=8):
        deadline = time.monotonic() + timeout
        last, since = None, time.monotonic()
        while time.monotonic() < deadline:
            now = (self.mask(self.screen()), self.mask_styled(self.styled()))
            if now != last:
                last, since = now, time.monotonic()
            elif time.monotonic() - since >= 0.4 and need(now[0]):
                return now
            time.sleep(0.05)
        raise Failed("the screen never settled for %s\n%s" % (label, last and last[0]))

    def snap(self, label):
        """Records (label, text, text with its colors and attributes)."""
        self.snaps.append((label, *self.settle(label)))

    def type(self, text, enter=True):
        self.tmux("send-keys", "-t", "ab", "-l", text)
        if enter:
            self.tmux("send-keys", "-t", "ab", "Enter")

    def keys(self, *names):
        for name in names:
            self.tmux("send-keys", "-t", "ab", name)

    def call(self, method, params=None):
        if not self.client:
            self.client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            self.client.settimeout(10)
            self.client.connect(self.sock)
            self.reader = self.client.makefile("rb")
            self.call("initialize", {"protocol_version": 0, "client_name": "catalog-ab"})
        self.serial += 1
        self.client.sendall((json.dumps({"jsonrpc": "2.0", "id": self.serial, "method": method,
                                         "params": params or {}}) + "\n").encode())
        while True:
            line = self.reader.readline()
            if not line:
                raise Failed("the core closed the connection")
            message = json.loads(line)
            if message.get("id") == self.serial:
                if "error" in message:
                    raise Failed("%s: %s" % (method, message["error"]))
                return message["result"]


def load(path: Path):
    spec = importlib.util.spec_from_file_location("journey_" + path.stem.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def play(journey_path: Path, catalog: Path, name: str, side: str):
    """Play once; returns (snaps, problem or None). The screens are kept in
    ROOT/<journey>/<side>.txt."""
    journey = load(journey_path)
    u = User(journey, catalog, ROOT / name / "home")
    problem = None
    try:
        u.setup()
        u.start()
        journey.play(u)
        u.snap("the end")
    except Failed as e:
        problem = str(e)
    except Exception as e:
        problem = "%s: %s" % (type(e).__name__, e)
    finally:
        u.stop()
    err = (u.home / "core.err").read_text(errors="replace") if (u.home / "core.err").exists() else ""
    snaps = u.snaps + [("core stderr", u.mask(err), u.mask(err))]
    (ROOT / name / (side + ".txt")).write_text(
        "".join("==== %s\n%s\n" % (label, text) for label, text, _ in snaps) + ("==== problem\n%s\n" % problem if problem else ""))
    for label, text, _ in snaps:
        if ERRORS.search(text) and not problem:
            problem = "error text in %s:\n%s" % (label, "\n".join(l for l in text.split("\n") if ERRORS.search(l)))
    return snaps, problem


def diff(a, b, a_name, b_name):
    out = []
    for i in range(max(len(a), len(b))):
        la, ta, sa = a[i] if i < len(a) else ("(missing)", "", "")
        lb, tb, sb = b[i] if i < len(b) else ("(missing)", "", "")
        if (la, ta, sa) == (lb, tb, sb):
            continue
        if ta == tb and la == lb:
            out.append("--- %s: %s\n+++ %s: %s (same text, other colors or attributes)" % (a_name, la, b_name, lb))
            ta, tb = sa.replace("\x1b", "⎋"), sb.replace("\x1b", "⎋")
        else:
            out.append("--- %s: %s\n+++ %s: %s" % (a_name, la, b_name, lb))
        out.extend(difflib.unified_diff(ta.split("\n"), tb.split("\n"), lineterm="", n=2))
    return "\n".join(out)


def probe_copy(new: Path, spec: str) -> Path:
    file, _, line = spec.rpartition(":")
    copy = Path(tempfile.mkdtemp(prefix="catalog-probe-"))
    for kind in ("plugins", "tuis"):
        shutil.copytree(new / kind, copy / kind)
    target = copy / file
    lines = target.read_text().split("\n")
    n = int(line)
    if not 1 <= n <= len(lines):
        raise SystemExit("probe %s: no such line" % spec)
    lines.insert(n - 1, 'error("garden-probe")')
    target.write_text("\n".join(lines))
    check = subprocess.run(["luajit", "-bl", str(target)], capture_output=True, text=True)
    if check.returncode:
        raise SystemExit("probe %s: not a place a statement can go (%s)" % (spec, check.stderr.strip()))
    return copy


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--probe", action="append", default=[], metavar="FILE:LINE")
    parser.add_argument("old", type=Path)
    parser.add_argument("new", type=Path)
    parser.add_argument("journeys", nargs="+")
    args = parser.parse_args()
    if not BONE or not Path(BONE).is_file():
        raise SystemExit("set BONE_BIN to a bone 3 executable")
    old, new = args.old.resolve(), args.new.resolve()
    ok = True
    for name in args.journeys:
        path = new / "tests" / "journeys" / (name + ".py")
        if not path.exists():
            raise SystemExit("no journey %s" % path)
        a1, pa1 = play(path, old, name, "old")
        b, pb = play(path, new, name, "new")
        a2, pa2 = play(path, old, name, "old-again")
        if pa1 or pa2:
            verdict, detail = "error", "on OLD: " + (pa1 or pa2)
        elif a1 != a2:
            verdict, detail = "unstable", diff(a1, a2, "OLD", "OLD again")
        elif pb:
            verdict, detail = "error", "on NEW: " + pb
        elif a1 != b:
            verdict, detail = "differs", diff(a1, b, "OLD", "NEW")
        else:
            verdict, detail = "same", "%d screens" % (len(b) - 1)
        print("%-8s %s: %s (screens: %s)" % (verdict, name, detail, ROOT / name))
        ok = ok and verdict == "same"
        for spec in args.probe:
            copy = probe_copy(new, spec)
            try:
                p, pp = play(path, copy, name, "probe-" + re.sub(r"\W", "_", spec))
            finally:
                shutil.rmtree(copy, ignore_errors=True)
            reached = bool(pp) or p != b
            print("%-8s %s: probe %s%s" % ("reached" if reached else "MISSED", name, spec,
                                          "" if reached else " (the journey never ran this line)"))
            ok = ok and reached
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
