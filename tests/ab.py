#!/usr/bin/env python3
"""Play a journey in the real TUI and desktop app on two catalogs and compare what they show.

  BONE_BIN=/path/to/bone python3 tests/ab.py [--front tui|gui]... [--probe FILE:LINE]... OLD NEW JOURNEY...

OLD and NEW are catalog checkouts; a journey is tests/journeys/<name>.py, read
from NEW. Each journey is played in both fronts (or the --front ones): the TUI,
in a private tmux server, and the desktop app, without a window
(tests/gui_driver, built on first use for the bone in BONE_BIN; GUI_DRIVER
names one already built). In each front it is played on OLD, NEW and OLD
again, every time in a fresh home with the same path, on a headless bone with
a scripted model. What they show is compared after masking clocks, timers,
spinners and ids: the TUI's screen with its colors and attributes, and the
desktop app's whole frame (every text with its fonts and colors, every box,
border, shadow, gradient, image, circle and path, and where each is). It says,
per front and journey:

  same      NEW showed what OLD showed
  differs   NEW showed something else (a diff follows)
  unstable  OLD differed from itself: the journey needs a firmer wait or a mask
  error     a Lua error on a screen, in the core's stderr or in the desktop app

--probe FILE:LINE (repeatable) plays NEW once more in each front with
error("garden-probe") put before that line, and expects it to fail or differ
in at least one: proof the journey reaches the line. It says which fronts
reached it. It must be a line a statement can go before.

A journey module may set:
  PACKAGES  catalog packages to install (plugins/<n> into plugins/, tuis/<n>
            into libraries/)
  LIBRARY   a library to use (one of PACKAGES); the desktop app uses it only
            if it has a gui/ folder, as bone does
  FRONTS    the fronts it is for, default ("tui", "gui")
  SIZE      the TUI's (columns, rows), default (120, 40)
  GUI_SIZE  the desktop window's (width, height), default (1000, 700)
  SETTINGS  merged into settings.json
  MODEL     Lua: the body of the scripted model's complete(req); returns
            { content = ..., tool_calls = { { id, name, arguments } } }
  CORE      more Lua for core.lua
  FILES     {relative path: text} written into the work folder (~/work)
  MASKS     [(regex, replacement)] applied to every screen
and must define play(u). u has: front ("tui" or "gui"); type(text,
enter=True); keys(*names), tmux key names ("Enter", "Escape", "C-o", "Down",
"BSpace", "a"), which the desktop app gets as the same keypresses; wait(text),
wait_gone(text), wait_for(predicate, label); screen() (the desktop app's is its
texts, top to bottom); snap(label) (waits for the screen to settle, then
records it); call(method, params) (the core's RPC); and, in the desktop app
only, click(text) (the first text containing it, at its center).
"""
from __future__ import annotations

import argparse
import difflib
import importlib.util
import json
import os
import queue
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

BONE = os.environ.get("BONE_BIN") or shutil.which("bone")
GUI_DRIVER = os.environ.get("GUI_DRIVER")
ROOT = Path(tempfile.gettempdir()) / "catalog-ab"
FRONTS = ("tui", "gui")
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
    ("◌", "·"),  # a running tool's mark pulses ◌ and · (bone's views.lua running_mark)
]
# The status line's "● waiting for you" blinks its style while a question
# waits (bone's statusline.lua blink): its text stays, its escapes go.
SGR = re.escape(chr(27) + "[") + "[0-9;:]*m"
BLINK = re.compile("(%s)*((?:● )?waiting for you)(%s)*" % (SGR, SGR))
ERRORS = re.compile(r"Lua error|stack traceback|garden-probe|attempt to (call|index|compare|perform)")
LEFTOVERS = ("core stderr", "desktop stderr", "desktop Lua errors")
DOTS = re.compile(r"[⠀-⣿\s]*[⠀-⣿][⠀-⣿\s]*")

ESC = chr(27)
# Codes that switch an attribute off, and the ones each switches off.
SGR_OFF = {"22": ("1", "2"), "23": ("3",), "25": ("5", "6"), "27": ("7",), "28": ("8",), "29": ("9",),
           "55": ("53",)}


class Style:
    """A terminal cell's style as the SGR escapes before it leave it: tmux sends
    one only where the style changes, so one look can come with other escapes."""

    def __init__(self, fg=None, bg=None, ul=None, attrs=frozenset()):
        self.fg, self.bg, self.ul, self.attrs = fg, bg, ul, attrs

    def apply(self, params):
        """The style after an escape with these parameters ("1;38;2;7;7;7")."""
        fg, bg, ul, attrs = self.fg, self.bg, self.ul, set(self.attrs)
        tokens = params.split(";")
        i = 0
        while i < len(tokens):
            token = tokens[i]
            head, _, sub = token.partition(":")
            code = int(head) if head.isdigit() else -1
            if token in ("", "0"):
                fg = bg = ul = None
                attrs = set()
            elif head in ("38", "48", "58"):
                if sub:  # 38:2::r:g:b, 38:2:r:g:b or 38:5:n
                    bits = sub.split(":")
                    color = ";".join([bits[0]] + (bits[-3:] if bits[0] == "2" else bits[1:2]))
                elif tokens[i + 1:i + 2] == ["5"]:
                    color, i = ";".join(tokens[i + 1:i + 3]), i + 2
                elif tokens[i + 1:i + 2] == ["2"]:
                    color, i = ";".join(tokens[i + 1:i + 5]), i + 4
                else:
                    color = "?"
                color = head + ";" + color
                if head == "38":
                    fg = color
                elif head == "48":
                    bg = color
                else:
                    ul = color
            elif 30 <= code <= 37 or 90 <= code <= 97:
                fg = head
            elif 40 <= code <= 47 or 100 <= code <= 107:
                bg = head
            elif code in (39, 49, 59):
                fg, bg, ul = (None if code == 39 else fg), (None if code == 49 else bg), (None if code == 59 else ul)
            elif head in ("4", "21", "24"):
                attrs = {a for a in attrs if a.partition(":")[0] != "4"}
                kind = "2" if head == "21" else (sub or "1") if head == "4" else "0"
                if kind != "0":
                    attrs.add("4" if kind == "1" else "4:" + kind)
            elif head in SGR_OFF:
                attrs -= set(SGR_OFF[head])
            else:
                attrs.add(token)
            i += 1
        return Style(fg, bg, ul, frozenset(attrs))

    def look(self, ch, dots=False):
        """What shows of this style on `ch`, as SGR parameters: none on a run
        of braille (`dots`: spinners, the empty chat's animated dots), and
        only the background on a blank, unless it is reversed or lined."""
        if dots and not ch.isspace():
            return "~"
        lined = any(a.partition(":")[0] in ("4", "7", "9", "53") for a in self.attrs)
        if ch.isspace() and not lined:
            return self.bg or "0"
        return ";".join(sorted(self.attrs) + [c for c in (self.fg, self.bg, self.ul) if c]) or "0"


def canonical_styled(text, masked):
    """`text` with escapes, `masked` applied to the text between them, and
    one escape before every cell whose look differs from the cell before's."""
    style, shown, out = Style(), "0", []
    for part in re.split("(%s)" % SGR, text):
        if part.startswith(ESC):
            style = style.apply(part[2:-1])
            continue
        dots = DOTS.fullmatch(part) is not None
        for ch in masked(part):
            if ch != "\n":
                look = style.look(ch, dots)
                if look != shown:
                    out.append(ESC + "[" + look + "m")
                    shown = look
            out.append(ch)
    return "".join(out)


class Failed(Exception):
    pass


class User:
    """One play: a fresh home, a headless core with a scripted model, and a
    front on it (Tui or Gui)."""
    front = ""

    def __init__(self, journey, catalog: Path, home: Path):
        self.journey, self.catalog, self.home = journey, catalog, home
        self.config = home / ".bone"
        self.work = home / "work"
        self.sock = str(home / "bone.sock")
        self.snaps: list[tuple[str, str, str]] = []
        self.masks = MASKS + list(getattr(journey, "MASKS", []))
        self.server = None
        self.client = None
        self.serial = 0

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
        self.open()

    def stop(self):
        self.close()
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

    def leftovers(self):
        """[(label, text)]: what the processes said besides the screen."""
        err = self.home / "core.err"
        return [(LEFTOVERS[0], err.read_text(errors="replace") if err.exists() else "")]

    def masked(self, text):
        for pattern, repl in self.masks:
            text = re.sub(pattern, repl, text)
        return text.replace(str(self.home), "<home>")

    def mask(self, text):
        lines = [line.rstrip() for line in text.split("\n")]
        return self.masked("\n".join(lines).rstrip("\n"))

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
            now = self.look()
            if now != last:
                last, since = now, time.monotonic()
            elif time.monotonic() - since >= 0.4 and need(now[0]):
                return now
            time.sleep(0.05)
        raise Failed("the screen never settled for %s\n%s" % (label, last and last[0]))

    def snap(self, label):
        """Records (label, text, everything about how it looks)."""
        self.snaps.append((label, *self.settle(label)))

    def click(self, text):
        raise Failed("click(%r): only the desktop app has a pointer here; check u.front" % text)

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


class Tui(User):
    """The TUI (`bone --connect`) in a private tmux server."""
    front = "tui"

    def __init__(self, *args):
        super().__init__(*args)
        self.tmux_name = "catalog-ab-%d" % os.getpid()

    def tmux(self, *args):
        return subprocess.check_output(["tmux", "-L", self.tmux_name, "-f", "/dev/null", *args], text=True)

    def open(self):
        cols, rows = getattr(self.journey, "SIZE", (120, 40))
        env = self.env()
        command = ["env"] + ["%s=%s" % (k, env[k]) for k in ("HOME", "BONE_CONFIG_DIR", "TZ", "LANG", "COLORTERM")]
        self.tmux("new-session", "-d", "-s", "ab", "-x", str(cols), "-y", str(rows), "-c", str(self.work),
                  shlex.join(command + [BONE, "--connect", self.sock]))
        self.tmux("set-option", "-t", "ab", "remain-on-exit", "on")
        self.settle("the TUI's first screen", need=lambda s: s.strip() != "")

    def close(self):
        subprocess.run(["tmux", "-L", self.tmux_name, "kill-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def screen(self):
        return self.tmux("capture-pane", "-p", "-t", "ab")

    def styled(self):
        return self.tmux("capture-pane", "-p", "-e", "-t", "ab")

    def look(self):
        return self.mask(self.screen()), self.mask_styled(self.styled())

    def mask_styled(self, text):
        """The masks on the text between escape sequences, and its look made
        canonical (canonical_styled): the style of a run of braille
        (spinners, the empty chat's animated dots) is masked, a blank shows
        only its background, and the blink of "waiting for you" goes."""
        text = BLINK.sub(lambda m: m.group(2), text)
        lines = [line.rstrip() for line in text.split("\n")]
        return canonical_styled("\n".join(lines).rstrip("\n"), self.masked)

    def type(self, text, enter=True):
        self.tmux("send-keys", "-t", "ab", "-l", text)
        if enter:
            self.tmux("send-keys", "-t", "ab", "Enter")

    def keys(self, *names):
        for name in names:
            self.tmux("send-keys", "-t", "ab", name)


GUI_KEYS = {"Enter": "Enter", "Escape": "Escape", "Tab": "Tab", "BSpace": "Backspace", "Space": "Space",
            "IC": "Insert", "DC": "Delete", "Home": "Home", "End": "End", "PPage": "PageUp",
            "PageUp": "PageUp", "NPage": "PageDown", "PageDown": "PageDown", "Up": "Up", "Down": "Down",
            "Left": "Left", "Right": "Right"}


def gui_key(name):
    """A tmux key name as the desktop window's keypress: {key, mods, text}."""
    press = {}
    if name == "BTab":
        return {"key": "Tab", "shift": True}
    while len(name) > 2 and name[1] == "-" and name[0] in "CMS":
        press[{"C": "ctrl", "M": "alt", "S": "shift"}[name[0]]] = True
        name = name[2:]
    if name in GUI_KEYS:
        press["key"] = GUI_KEYS[name]
    elif re.fullmatch(r"F\d{1,2}", name) or len(name) == 1:
        press["key"] = name
    else:
        raise Failed("no desktop key for the tmux key %r" % name)
    typed = " " if press["key"] == "Space" else name if len(name) == 1 else None
    if typed and not press.get("ctrl") and not press.get("alt"):
        press["text"] = typed.upper() if press.get("shift") else typed
    return press


def char_key(ch):
    """A typed character as the window's keypress, or None for input-method text."""
    if ch == " ":
        return {"key": "Space", "text": " "}
    if "!" <= ch <= "~":
        return {"key": ch.lower(), "shift": ch.isupper(), "text": ch}
    return None


class Gui(User):
    """The desktop app without a window (tests/gui_driver), on the same core."""
    front = "gui"

    def open(self):
        width, height = getattr(self.journey, "GUI_SIZE", (1000, 700))
        self.lua_errors: list[str] = []
        self.guierr = open(self.home / "gui.err", "w")
        self.driver = subprocess.Popen([GUI_DRIVER, self.sock, str(self.config), str(self.work), str(width), str(height)],
                                       cwd=self.work, env=self.env(), stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=self.guierr, text=True, bufsize=1)
        self.replies: queue.Queue = queue.Queue()
        threading.Thread(target=self.read_replies, daemon=True).start()
        self.settle("the desktop app's first screen", need=lambda s: s.strip() != "")

    def read_replies(self):
        for line in self.driver.stdout:
            self.replies.put(line)
        self.replies.put(None)

    def close(self):
        driver = getattr(self, "driver", None)
        if not driver:
            return
        try:
            driver.stdin.close()
        except OSError:
            pass
        try:
            driver.wait(timeout=5)
        except subprocess.TimeoutExpired:
            driver.kill()
            driver.wait()
        self.guierr.close()

    def drive(self, op, timeout=20, **args):
        try:
            self.driver.stdin.write(json.dumps(dict(args, op=op)) + "\n")
            self.driver.stdin.flush()
        except OSError:
            raise Failed("the desktop driver has quit (%s)" % (self.home / "gui.err"))
        deadline = time.monotonic() + timeout
        while True:
            try:
                line = self.replies.get(timeout=max(0.01, deadline - time.monotonic()))
            except queue.Empty:
                raise Failed("the desktop driver did not answer %s in %ds" % (op, timeout))
            if line is None:
                raise Failed("the desktop driver has quit (%s)" % (self.home / "gui.err"))
            try:
                message = json.loads(line)
            except ValueError:
                continue
            if not isinstance(message, dict) or "reply" not in message:
                continue
            if message.get("error"):
                raise Failed("%s: %s" % (op, message["error"]))
            return message["reply"]

    def frame(self):
        reply = self.drive("screen")
        self.lua_errors += [e for e in reply["errors"] if e not in self.lua_errors]
        return reply["items"]

    def screen(self):
        return self.plain(self.frame())

    def look(self):
        items = self.frame()
        return self.mask(self.plain(items)), self.painting(items)

    @staticmethod
    def plain(items):
        """The texts that show (inside their clip), a line per row, left to right."""
        rows: dict[int, list] = {}
        for i in items:
            if i["k"] != "text" or not i["text"].strip():
                continue
            x0, y0, x1, y1 = i["box"]
            cx0, cy0, cx1, cy1 = i["clip"]
            if x1 <= cx0 or x0 >= cx1 or y1 <= cy0 or y0 >= cy1:
                continue
            rows.setdefault(round(y0), []).append((x0, i["text"].replace("\n", "⏎")))
        return "\n".join("  ".join(t for _, t in sorted(row)) for _, row in sorted(rows.items()))

    def painting(self, items):
        """Every item the frame paints, in paint order, a line each, but the
        text caret: it blinks (as in the TUI, where the cursor is not part of
        the screen). A text the masks change (a timer, a clock) may change
        width, so on its band of rows x positions and widths are left out.
        A spinner (four or more small circles in one clip of at most 24 px)
        turns: it is one line, "spinner", where its first circle was. A
        status dot (a circle alone on a canvas its own size) pulses or
        breathes: its fill's alpha is left out."""
        loose = [(i["box"][1], i["box"][3]) for i in items
                 if i["k"] == "text" and self.masked(i["text"]) != i["text"]]
        dots: dict[tuple, int] = {}
        for i in items:
            if self.spinner_dot(i):
                dots[tuple(i["clip"])] = dots.get(tuple(i["clip"]), 0) + 1
        spinners = {clip for clip, n in dots.items() if n >= 4}
        lines = []
        for i in items:
            x0, y0, x1, y1 = i["box"]
            if i["k"] == "rect" and round(x1 - x0, 1) == 1.5 and y1 - y0 <= 60 and " r" not in i["d"]:
                continue
            if self.spinner_dot(i) and tuple(i["clip"]) in spinners:
                if tuple(i["clip"]) in dots:
                    del dots[tuple(i["clip"])]
                    lines.append("spinner clip %g,%g,%g,%g" % tuple(i["clip"]))
                continue
            if any(y0 >= a - 4 and y1 <= b + 4 for a, b in loose):
                where, clip = "~,%g ~x%g" % (y0, round(y1 - y0, 1)), "~"
            else:
                where = "%g,%g %gx%g" % (x0, y0, round(x1 - x0, 1), round(y1 - y0, 1))
                clip = "%g,%g,%g,%g" % tuple(i["clip"])
            d = i["d"]
            if i["k"] == "circle" and [round(v, 1) for v in i["box"]] == [round(v, 1) for v in i["clip"]]:
                d = " ".join(w[:11] + ".." if w.startswith("fill#") and len(w) == 13 else w for w in d.split(" "))
            line = "%s %s %s clip %s" % (i["k"], where, d, clip)
            if "op" in i:
                line += " op %g" % i["op"]
            if i["k"] == "text":
                line += " " + "".join("«%s»%s" % ("*" if DOTS.fullmatch(t) else style,
                                                  self.masked(t).replace("\n", "⏎"))
                                      for style, t in i["segs"])
            lines.append(line)
        return "\n".join(lines)

    @staticmethod
    def spinner_dot(i):
        x0, y0, x1, y1 = i["box"]
        cx0, cy0, cx1, cy1 = i["clip"]
        return (i["k"] == "circle" and x1 - x0 <= 6 and y1 - y0 <= 6
                and cx1 - cx0 <= 24 and cy1 - cy0 <= 24)

    def type(self, text, enter=True):
        for ch in text:
            press = char_key(ch)
            if ch == "\n":
                self.drive("key", key="Enter")
            elif press:
                self.drive("key", **press)
            else:
                self.drive("text", text=ch)
        if enter:
            self.drive("key", key="Enter")

    def keys(self, *names):
        for name in names:
            self.drive("key", **gui_key(name))

    def click(self, text):
        self.drive("click", text=text)

    def leftovers(self):
        err = self.home / "gui.err"
        return super().leftovers() + [
            (LEFTOVERS[1], err.read_text(errors="replace") if err.exists() else ""),
            (LEFTOVERS[2], "\n".join(getattr(self, "lua_errors", []))),
        ]


def load(path: Path):
    spec = importlib.util.spec_from_file_location("journey_" + path.stem.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def play(journey_path: Path, catalog: Path, name: str, front: str, side: str):
    """Play once; returns (snaps, problem or None). The screens are kept in
    ROOT/<journey>/<front>-<side>.txt."""
    journey = load(journey_path)
    u = (Tui if front == "tui" else Gui)(journey, catalog, ROOT / name / "home")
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
    snaps = u.snaps + [(label, u.mask(text), u.mask(text)) for label, text in u.leftovers()]
    (ROOT / name / ("%s-%s.txt" % (front, side))).write_text(
        "".join("==== %s\n%s\n" % (label, text) for label, text, _ in snaps)
        + "".join("==== %s, all of it\n%s\n" % (label, look) for label, text, look in snaps if look != text)
        + ("==== problem\n%s\n" % problem if problem else ""))
    for label, text, _ in snaps:
        if ERRORS.search(text) and not problem:
            problem = "error text in %s:\n%s" % (label, "\n".join(l for l in text.split("\n") if ERRORS.search(l)))
    if not problem and getattr(u, "lua_errors", None):
        problem = "the desktop app's Lua failed:\n" + "\n".join(u.lua_errors)
    return snaps, problem


def diff(a, b, a_name, b_name):
    out = []
    for i in range(max(len(a), len(b))):
        la, ta, sa = a[i] if i < len(a) else ("(missing)", "", "")
        lb, tb, sb = b[i] if i < len(b) else ("(missing)", "", "")
        if (la, ta, sa) == (lb, tb, sb):
            continue
        if ta == tb and la == lb:
            out.append("--- %s: %s\n+++ %s: %s (same text, other look: colors, fonts, attributes or places)"
                       % (a_name, la, b_name, lb))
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
    # Bytes, not text: a Lua file may hold any bytes in its strings.
    lines = target.read_bytes().split(b"\n")
    n = int(line)
    if not 1 <= n <= len(lines):
        raise SystemExit("probe %s: no such line" % spec)
    lines.insert(n - 1, b'error("garden-probe")')
    target.write_bytes(b"\n".join(lines))
    # Only whether it compiles matters, not the listing (raw bytes, not UTF-8).
    check = subprocess.run(["luajit", "-bl", str(target)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if check.returncode:
        why = check.stderr.decode(errors="replace").strip()
        raise SystemExit("probe %s: not a place a statement can go (%s)" % (spec, why))
    return copy


def gui_driver():
    """GUI_DRIVER, or the one tests/gui_driver/build.sh builds for BONE_BIN."""
    if GUI_DRIVER:
        return GUI_DRIVER
    build = Path(__file__).resolve().parent / "gui_driver" / "build.sh"
    done = subprocess.run(["bash", str(build)], env=dict(os.environ, BONE_BIN=BONE),
                          stdout=subprocess.PIPE, text=True)
    if done.returncode:
        raise SystemExit("could not build the desktop driver (%s)" % build)
    return done.stdout.strip().split("\n")[-1]


def main():
    global GUI_DRIVER
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--front", action="append", choices=FRONTS, help="only this front (repeatable)")
    parser.add_argument("--probe", action="append", default=[], metavar="FILE:LINE")
    parser.add_argument("old", type=Path)
    parser.add_argument("new", type=Path)
    parser.add_argument("journeys", nargs="+")
    args = parser.parse_args()
    if not BONE or not Path(BONE).is_file():
        raise SystemExit("set BONE_BIN to a bone 3 executable")
    old, new = args.old.resolve(), args.new.resolve()
    fronts = args.front or list(FRONTS)
    if "gui" in fronts:
        GUI_DRIVER = gui_driver()
    ok = True
    for name in args.journeys:
        path = new / "tests" / "journeys" / (name + ".py")
        if not path.exists():
            raise SystemExit("no journey %s" % path)
        wanted = [f for f in fronts if f in getattr(load(path), "FRONTS", FRONTS)]
        if not wanted:
            print("skipped  %s: not a journey for %s" % (name, ", ".join(fronts)))
            continue
        (ROOT / name).mkdir(parents=True, exist_ok=True)
        newest = {}
        for front in wanted:
            a1, pa1 = play(path, old, name, front, "old")
            b, pb = play(path, new, name, front, "new")
            a2, pa2 = play(path, old, name, front, "old-again")
            if pa1 or pa2:
                verdict, detail = "error", "on OLD: " + (pa1 or pa2)
            elif a1 != a2:
                verdict, detail = "unstable", diff(a1, a2, "OLD", "OLD again")
            elif pb:
                verdict, detail = "error", "on NEW: " + pb
            elif a1 != b:
                verdict, detail = "differs", diff(a1, b, "OLD", "NEW")
            else:
                verdict, detail = "same", "%d screens" % sum(label not in LEFTOVERS for label, _, _ in b)
            print("%-8s %s %s: %s (screens: %s)" % (verdict, front, name, detail, ROOT / name / (front + "-*.txt")))
            ok = ok and verdict == "same"
            # A probe only proves something where NEW itself played clean.
            newest[front] = None if pb else b
        clean = [front for front in wanted if newest[front] is not None]
        for spec in args.probe:
            if not clean:
                print("MISSED   %s: probe %s (NEW failed in every front, so a probe proves nothing)" % (name, spec))
                ok = False
                continue
            copy = probe_copy(new, spec)
            reached = []
            try:
                for front in clean:
                    p, pp = play(path, copy, name, front, "probe-" + re.sub(r"\W", "_", spec))
                    if pp or p != newest[front]:
                        reached.append(front)
            finally:
                shutil.rmtree(copy, ignore_errors=True)
            print("%-8s %s: probe %s %s" % ("reached" if reached else "MISSED", name, spec,
                                           "(%s)" % ", ".join(reached) if reached else "(the journey never ran this line)"))
            ok = ok and bool(reached)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
