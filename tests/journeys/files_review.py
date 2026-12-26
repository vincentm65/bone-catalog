"""files: reviewing what changed. The Changed list (this session's files first,
a shell command's too, with their line counts), one change after another into the
next file, a change staged, reverted, brought back and commented on, a file
staged, its menu, and the list of keys. Both apps."""

import os
import subprocess
import time

PACKAGES = ["files"]
LINES = "".join("line %d\n" % i for i in range(1, 61))
FILES = {"big.txt": LINES, "notes.txt": "one\ntwo\n", "src/app.py": "print(1)\n"}
MODEL = '''
local last = req.messages[#req.messages]
if last.role ~= "tool" then
  return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "shell",
    arguments = { command = "echo three >> notes.txt" } } } }
end
return { content = "added a line" }
'''


def git(u, *args):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                          cwd=u.work, text=True, capture_output=True, check=True).stdout


def play(u):
    git(u, "init", "-q")
    git(u, "add", "-A")
    git(u, "commit", "-qm", "start")
    changed = LINES.replace("line 3\n", "line three\n").replace("line 30\n", "line 30\nadded\n").replace("line 50\n", "")
    (u.work / "big.txt").write_text(changed)
    (u.work / "src/app.py").write_text("print(2)\n")
    # Edited before the chat, so not by its shell command.
    for name in ("big.txt", "src/app.py"):
        os.utime(u.work / name, (time.time() - 3600,) * 2)
    u.type("add a line")
    u.wait("added a line")
    u.type("/files")
    u.wait("big.txt")
    u.keys("c")
    u.wait("This session")
    u.wait("Other changes")
    u.wait("+2")
    u.snap("Changed: the shell's file first")
    u.keys("Down", "m")
    u.wait("Review the changes")
    u.snap("the menu of a changed file")
    u.keys("Escape", "Enter")
    u.wait("Change 1 of 3")
    u.snap("its first change")
    u.keys("n", "s")
    u.wait("Staged this change")
    u.wait("Change 2 of 3")
    u.snap("the second change, staged")
    assert "+added" in git(u, "diff", "--cached") and "three" not in git(u, "diff", "--cached", "big.txt")
    u.keys("x")
    u.wait("of 2")
    u.snap("reverted")
    assert "added" not in (u.work / "big.txt").read_text()
    # Not in the next commit either.
    u.wait_for(lambda: git(u, "diff", "--cached") == "", "the change out of the index")
    u.keys("C-z")
    u.wait("of 3")
    assert (u.work / "big.txt").read_text() == changed
    u.keys("C-k")
    u.wait("Comment on big.txt:31")
    u.snap("a comment asked for")
    u.type("why?")
    u.wait("big.txt:31: why?")
    u.snap("a comment on it, in the message")
    u.keys("n", "n")
    u.wait("app.py")
    u.wait("Change 1 of 1")
    u.snap("into the next file")
    u.keys("N")
    u.wait("Change 3 of 3")
    u.keys("?")
    u.wait("the next change, then the next file")
    u.snap("every key of the review")
    u.keys("Escape", "Escape")
    u.wait("Other changes")
    u.keys("s")
    u.wait("Staged big.txt")
    u.snap("the file staged")
