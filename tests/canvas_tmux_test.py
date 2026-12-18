#!/usr/bin/env python3
"""Canvas against the real Bone TUI: every demo, the controls, and the tool path.
Run: BONE_BIN=/path/to/bone3 python3 tests/canvas_tmux_test.py
Requires tmux; uses a private tmux server (-L canvastest), a scripted model (no network)
and an isolated config, removed on exit. CANVAS_DUMP=dir keeps every screen it checks.
"""
from pathlib import Path
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import time
import tmuxlib

ROOT = Path(__file__).resolve().parents[1]
binary = os.environ.get("BONE_BIN") or shutil.which("bone3") or shutil.which("bone")
if not binary:
    raise SystemExit("set BONE_BIN to a Bone 3 executable")
name = "bone-canvas-test-" + str(os.getpid())
server = ["-L", "canvastest"]
tmux = tmuxlib.runner(*server)
screen = tmuxlib.pane(tmux, name + ":0.0")
wait = tmuxlib.waiter(screen)
dump = os.environ.get("CANVAS_DUMP")
shots = 0
DEMOS = os.environ.get("CANVAS_DEMOS", "gallery dashboard todo clock search form composer v1").split()

MODEL = r'''
bone.provider.register("garden", { complete = function(req)
  local last = req.messages[#req.messages]
  if last.role == "tool" then
    local c = type(last.content) == "string" and last.content or bone.json.encode(last.content)
    local said = c:match("(hello %w+)")
    if said then return { content = "form said " .. said } end
    return { content = "canvas shown" }
  end
  local text = type(last.content) == "string" and last.content or ""
  if text:find("open app", 1, true) then
    return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "canvas", arguments = {
      app = "mine", id = "again", state = { n = 40 } } } } }
  end
  if text:find("ask form", 1, true) then
    return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "canvas", arguments = {
      id = "ask", title = "Ask", place = "popup", wait = true, state = { name = "" },
      view = { { text = "Your name" }, { input = "name", placeholder = "name", required = true },
        { button = "Send", on_click = { { validate = true }, { send = "hello {= name}" } } } } } } } }
  end
  if text:find("show canvas", 1, true) then
    return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "canvas", arguments = {
      id = "counter", title = "Counter", state = { n = 0, items = { "a", "b" } },
      computed = { double = "n * 2" },
      view = { { text = "count {= n} double {= double}", bold = true },
        { each = "items", as = "it", ["do"] = { text = "item {= i}: {= it}" } },
        { row = { { button = "Plus", on_click = { add = { n = 1 } } },
                  { button = "Tell", on_click = { send = "counted {= n}" } } }, gap = 2 } } } } } }
  end
  if text:find("bad canvas", 1, true) then
    return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "canvas", arguments = {
      id = "bad", view = { text = "{= 1 +}" } } } } }
  end
  return { content = "ok" }
end })
bone.config.providers.garden = { type = "garden", model = "garden-model" }
bone.config.provider = "garden"
'''


def command(text):
    tmux("send-keys", "-t", name, "-l", text)
    tmux("send-keys", "-t", name, "Enter")


def press(*keys):
    for key in keys:
        tmux("send-keys", "-t", name, key)


def type_text(text):
    tmux("send-keys", "-t", name, "-l", text)


def settle():
    last, since = None, time.monotonic()
    deadline = since + 8
    while time.monotonic() < deadline:
        now = screen()
        if now != last:
            last, since = now, time.monotonic()
        elif time.monotonic() - since > 0.4:
            break
        time.sleep(0.05)
    return last


def clean(label):
    global shots
    snapshot = settle()
    if dump:
        shots += 1
        Path(dump, "%02d-%s.txt" % (shots, re.sub(r"\W+", "_", label))).write_text(snapshot)
    assert "canvas:" not in snapshot, label + "\n" + snapshot
    assert "stack traceback" not in snapshot, label + "\n" + snapshot
    assert "Lua error" not in snapshot, label + "\n" + snapshot
    return snapshot


def mouse(x, y, button=0):
    for kind in ("M", "m"):
        tmux("send-keys", "-t", name, "-H", *[("%02x" % b) for b in ("\x1b[<%d;%d;%d%s" % (button, x, y, kind)).encode()])


def find(text, snapshot):
    for row, line in enumerate(snapshot.splitlines(), 1):
        col = line.find(text)
        if col >= 0:
            return col + 1, row
    raise AssertionError("no %r on screen\n%s" % (text, snapshot))


def click(text):
    x, y = find(text, screen())
    mouse(x + 1, y)


def log_text(config):
    path = config / "core.log"
    return path.read_text(errors="replace") if path.exists() else ""


with tempfile.TemporaryDirectory(prefix="bone-canvas-tmux-") as raw:
    base = Path(raw)
    config, project = base / "config", base / "project"
    project.mkdir()
    if dump:
        Path(dump).mkdir(parents=True, exist_ok=True)
    shutil.copytree(Path(os.environ.get("CANVAS_PLUGIN") or ROOT / "plugins/canvas"), config / "plugins/canvas")
    (config / "core.lua").write_text(MODEL)
    (config / "settings.json").write_text(json.dumps({
        "setup": {"skipped": True}, "update": {"check": False},
    }))
    launch = shlex.join(["env", "BONE_CONFIG_DIR=" + str(config), "HOME=" + str(base), "TERM=tmux-256color", binary])
    try:
        tmux("new-session", "-d", "-s", name, "-x", "120", "-y", "40", "-c", str(project), launch)
        wait("Message bone")

        command("/canvas list")
        wait("no canvases in this chat")

        command("show canvas")
        wait("count 0 double 0")
        snap = clean("tool card")
        assert "item 1: a" in snap and "item 2: b" in snap, snap
        assert "[popup] [sidebar]" in snap, snap
        click("Plus")
        wait("count 1 double 2")
        click("Plus")
        wait("count 2 double 4")
        clean("after clicks")
        click("Tell")
        wait("[canvas counter] counted 2")
        clean("sent to the agent")

        command("/canvas list")
        wait("counter (chat)")
        command("/canvas panel")
        wait("[close]")
        snap = clean("counter in the sidebar")
        assert "count 2 double 4" in snap, snap
        click("Plus")
        wait("count 3 double 6")
        click("[inline]")
        wait("[close]", absent=True)
        click("[popup]")
        wait("esc close")
        snap = clean("counter in a popup")
        assert "count 3 double 6" in snap, snap
        press("Escape")
        wait("esc close", absent=True)
        command("/canvas inline")
        wait("[popup] [sidebar]")

        command("bad canvas")
        wait("view.text: unexpected end of expression")
        clean("a spec with a bad expression is refused")

        command("/canvas apps")
        wait("no saved canvas apps")
        command("/canvas save mine")
        wait("saved mine")
        command("/canvas apps")
        wait("canvas apps: mine")
        command("/canvas open mine popup")
        wait("esc close")
        clean("a saved app opened")
        press("Escape")
        command("open app")
        wait("count 40 double 80")
        clean("a saved app opened by the tool")
        command("ask form")
        wait("Your name")
        clean("a waiting form in a popup")
        press("Enter")
        type_text("bob")
        press("Enter")
        clean("the form's input filled")
        click("Send")
        wait("form said hello bob")
        clean("the model got the form back")
        press("Escape")
        wait("Your name", absent=True)
        command("/canvas delete mine")
        wait("deleted mine")
        command("/canvas demo nope")
        wait("no demo named nope")

        for demo in DEMOS:
            for place in ("popup", "panel"):
                command("/canvas demo %s %s" % (demo, place))
                wait("esc close" if place == "popup" else "[close]")
                snap = clean("demo %s %s" % (demo, place))
                assert "no demo named" not in snap and "unknown" not in snap, snap
                time.sleep(0.6)
                clean("demo %s %s later" % (demo, place))
                if place == "popup":
                    press("Escape")
                    wait("esc close", absent=True)
                else:
                    command("/canvas close")
                    wait("[close]", absent=True)

        errors = [line for line in log_text(config).splitlines() if "canvas" in line and "rror" in line]
        assert not errors, "\n".join(errors)
        print("canvas TUI passed: tool path, moves, sending, saved apps, %d demos, no Lua errors" % len(DEMOS))
    finally:
        subprocess.run(["tmux", *server, "kill-session", "-t", name], capture_output=True)
