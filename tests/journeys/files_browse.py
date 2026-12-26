"""files: looking through a folder. The file under the cursor is previewed in one
tab as it moves, kept with P or enter, paused with esc and turned off with V; an
edit keeps it too; a large, an empty and a binary file are safe to pass over; and
a new start of bone brings the folder and the kept tabs back. Both apps."""

import re
import subprocess

PACKAGES = ["files"]
SIZE = (200, 40)
GUI_SIZE = (1300, 800)
FILES = {
    "a.txt": "alpha text\n",
    "b.txt": "bravo text\n",
    "c.txt": "charlie text\n",
    "d.bin": "\0\1\2 not text",
    "e.txt": "",
    "f.txt": "large first line\n" + "filler line\n" * 200000,
    "src/app.py": "print('in src')\n",
}


def restart(u):
    def opened():
        try:
            u.open()
            return True
        except subprocess.CalledProcessError:
            return False  # the last tmux server is still on its way out

    u.close()
    u.wait_for(opened, "the app to start again", screen=False)


def play(u):
    u.type("/files")
    u.wait("a.txt")
    # The folder src comes first.
    u.keys("Down")
    u.wait("alpha text")
    u.snap("moving onto a file previews it")
    u.keys("Down")
    u.wait("bravo text")
    u.wait_gone("alpha text")
    u.snap("the next one takes its place")
    u.keys("P")
    u.wait("b.txt stays open")
    u.keys("Down")
    u.wait("charlie text")
    u.snap("kept, and the next one beside it")
    u.keys("Down")
    u.wait("binary file")
    u.keys("Down")
    u.wait("Empty")
    u.keys("Down")
    u.wait("large first line")
    u.wait("the start of 2.3 MB")
    u.snap("a large file, its start")
    u.keys("Escape")
    u.wait("Previews are paused")
    u.wait("bravo text")
    u.keys("Up", "Up", "Up")
    u.snap("paused: the kept file stays")
    u.keys("V")
    u.wait("charlie text")
    u.keys("Tab")
    u.type("my ", enter=False)
    u.wait_for(lambda: re.search(r"my\s+charlie text", u.screen()), "the typed word")
    u.keys("C-s")
    u.wait("Saved")
    u.keys("Escape", "Up", "Up")
    u.wait("alpha text")
    u.snap("an edited file is kept")
    u.keys("V")
    u.wait("not previewed")
    u.wait_gone("alpha text")
    u.keys("V")
    u.wait("alpha text")
    # Up onto src, into it, and its file for good.
    u.keys("Up", "Right")
    u.wait("app.py")
    u.keys("Down", "Enter")
    u.wait("in src")
    u.snap("enter opens it for good")
    u.keys("Escape", "q")
    u.wait_gone("in src")
    restart(u)
    u.type("/files")
    u.wait("in src")
    u.wait("c.txt")
    u.snap("a new start: the folder, what was open in it, the tabs")
    u.keys("q")
    u.wait_gone("in src")
