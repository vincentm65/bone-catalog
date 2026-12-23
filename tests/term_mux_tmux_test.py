import json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))
import tmuxlib

server = f"term-{os.getpid()}"
for name in ("DISPLAY", "WAYLAND_DISPLAY", "TMUX"):
    os.environ.pop(name, None)
os.environ["COLORTERM"] = "truecolor"
tmux = tmuxlib.runner("-L", server, "-f", "/dev/null")
screen = tmuxlib.pane(tmux, "p:0.0")


def until(what, check, seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        value = check()
        if value:
            return value
        time.sleep(0.05)
    raise AssertionError(f"timed out: {what}\n{screen()}")


def see(text):
    return until(text, lambda: text in screen())


def send(text):
    tmux("send-keys", "-t", "p", "-l", text)


def run(text):
    send(text)
    tmux("send-keys", "-t", "p", "Enter")


def key(name):
    tmux("send-keys", "-t", "p", name)


def mouse(code, x, y, up=False):
    send("\x1b[<%d;%d;%d%s" % (code, x, y, "m" if up else "M"))


def find(text):
    def look():
        for i, line in enumerate(screen().split("\n")):
            if text in line:
                return i + 1, line.index(text) + 1
    return until(text, look)


def styled():
    return tmux("capture-pane", "-p", "-e", "-N", "-t", "p:0.0")


def raw(row):
    return styled().split("\n")[row - 1]


def copied():
    return subprocess.run(["tmux", "-L", server, "show-buffer"], capture_output=True, text=True).stdout


def joined():
    return "".join(line.rstrip() for line in screen().split("\n"))


def size(cols, rows):
    tmux("resize-window", "-t", "p", "-x", str(cols), "-y", str(rows))


with tempfile.TemporaryDirectory() as temporary:
    base = Path(temporary)
    config, project = base / "config", base / "project"
    (project / "inner").mkdir(parents=True)
    for plugin in ("term", "windows"):
        shutil.copytree(ROOT / "plugins" / plugin, config / "plugins" / plugin)
    (config / "core.lua").write_text(
        'bone.config.providers.test = { base_url = "http://127.0.0.1:9/v1", model = "local" }\n'
        'bone.config.provider = "test"\n')
    (config / "settings.json").write_text(json.dumps({"setup": {"skipped": True}, "update": {"check": False}}))
    (config / "tui.lua").write_text("")
    try:
        tmux("new-session", "-d", "-s", "p", "-x", "100", "-y", "40", "-c", str(project),
             f"env BONE_CONFIG_DIR={config} SHELL=/bin/sh PS1='$ ' {os.environ['BONE_BIN']}")
        see("Message bone")
        run("/term")
        see("─ project ")
        send("\x1bw")
        send("z")
        until("the terminal fills the screen", lambda: "Message bone" not in screen())

        run("clear; printf '\\033[31mRED\\033[0m \\033[1;38;2;1;2;3mRGB\\033[0m\\n'")
        y, _ = find("RED RGB")
        line = raw(y)
        assert "\x1b[31mRED" in line or "\x1b[38;5;1mRED" in line, repr(line)
        assert "38;2;1;2;3" in line, repr(line)

        long = "START" + "".join(chr(97 + i % 26) for i in range(85)) + "END"
        run("clear; echo " + long)
        until("the whole line", lambda: long in screen())
        size(50, 40)
        until("re-wrapped in 50 columns", lambda: long not in screen() and long in joined())
        size(100, 40)
        until("back on one line", lambda: long in screen())

        y, x = find("START")
        mouse(0, x, y)
        mouse(32, x + 4, y)
        mouse(0, x + 4, y, True)
        until("the selection copied", lambda: copied() == "START")

        run("clear; for i in $(seq 1 60); do echo row$i.; done")
        see("row60.")
        y, x = find("row60.")
        mouse(64, x, y)
        until("scrolled back", lambda: "row60." not in screen())
        send("\x1b[6;2~")
        see("row60.")

        run("clear; cd inner")
        see("─ inner ")
        send("\x1b\\")
        see("│")
        run("echo here:$(pwd)")
        until("the split starts in the same folder", lambda: "/project/inner" in joined())
        send("\x1bx")
        until("the split closed", lambda: "│" not in screen())

        run("clear; for i in $(seq 1 300); do printf \"$i,\"; sleep 0.01; done; echo END")
        see("40,")
        assert "38;2;171;205;239" not in styled()
        (config / "tui.lua").write_text('bone.hl.set("TermNormal", { fg = "#abcdef" })\n')
        until("the output's end after a reload", lambda: "300,END" in joined())
        numbers = ",".join(str(i) for i in range(1, 301)) + ",END"
        assert numbers in joined(), "output went missing in a reload:\n" + screen()
        until("the new colour", lambda: "38;2;171;205;239" in styled())
        run("echo typed$((1+1))")
        see("typed2")

        send("\x1b`")
        run("/term sh -c 'echo bye; exit 3'")
        see("exited 3")
        see("bye")
        size(60, 30)
        see("bye")
        size(100, 40)
        see("exited 3")
        key("Enter")
        until("the ended command closed", lambda: "exited 3" not in screen())
        send("\x1b`")
        run("exit")
        until("the window closed", lambda: "─ inner " not in screen())
        print("term_mux_tmux_test: ok")
    finally:
        subprocess.run(["tmux", "-L", server, "kill-server"], capture_output=True)
