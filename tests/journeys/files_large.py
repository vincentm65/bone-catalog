"""files: a file too large to open by accident. Enter shows its start; the button
(e in a terminal) opens all of it; and with unsaved work in it, moving over its row or asking for
its preview shows that work, not the file on the disk. Both apps."""

import re

PACKAGES = ["files"]
SIZE = (200, 40)
GUI_SIZE = (1300, 800)
FILES = {"a.txt": "alpha text\n", "c.txt": "charlie text\n"}
LINE = "filler " * 11 + "\n"


def play(u):
    big = u.work / "b.txt"
    big.write_text("bravo starts\n" + LINE * (51 * 1024 * 1024 // len(LINE) + 1) + "the very end\n")
    typed = lambda: re.search(r"my\s+bravo starts", u.screen())
    try:
        u.type("/files")
        u.wait("b.txt")
        u.keys("Down", "Enter")
        u.wait("Open all of it")
        u.wait("bravo starts")
        u.snap("enter: its start")
        if u.front == "gui":
            u.click("Open all of it")
        else:
            u.keys("e")
        u.wait_gone("Open all of it")
        u.wait_gone("Opening")
        u.type("my ", enter=False)
        u.wait_for(typed, "the typed word")
        u.snap("all of it, edited")
        u.keys("Escape", "Down")
        u.wait("charlie text")
        u.keys("Up")
        u.wait_gone("charlie text")
        u.wait_for(typed, "the unsaved work, moved over")
        u.keys("v")
        u.wait("has unsaved changes")
        u.wait_for(typed, "the unsaved work, previewed")
        u.keys("C-s")
        u.wait("Saved")
        with open(big, "rb") as f:
            assert f.read(15) == b"my bravo starts"
            f.seek(-13, 2)
            assert f.read() == b"the very end\n"
        u.snap("saved whole")
    finally:
        big.unlink()
