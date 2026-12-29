"""git-diff: every change in one view, in both apps: step through the changes, fold and
review files, switch the scope, put a change in the prompt, and close."""

import subprocess

PACKAGES = ["git-diff"]
LINES = "".join("line %d\n" % i for i in range(1, 61))
FILES = {"big.txt": LINES, "gone.txt": "one\ntwo\n", "old name.txt": "kept\n" * 12,
         "src/app.py": "def main():\n    total = count(1)\n    return total\n"}


def git(u, *args):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                          cwd=u.work, text=True, capture_output=True, check=True).stdout


def play(u):
    git(u, "init", "-q", "-b", "main")
    git(u, "add", "-A")
    git(u, "commit", "-qm", "start")
    git(u, "checkout", "-qb", "topic")
    (u.work / "big.txt").write_text(LINES.replace("line 3\n", "line three\n").replace("line 30\n", "line 30\nadded\n").replace("line 50\n", ""))
    (u.work / "src/app.py").write_text("def main():\n    total = count(2)  # " + "a long remark " * 12 + "\n    return total\n")
    (u.work / "new.py").write_text("import os\n\n\ndef hello(name):\n    return 'hi ' + name\n")
    (u.work / "gone.txt").unlink()
    git(u, "mv", "old name.txt", "new name.txt")
    before = git(u, "status", "--porcelain"), (u.work / ".git/index").read_bytes()
    u.type("hello")
    u.wait("ok")
    u.type("/diff")
    u.wait("big.txt")
    u.snap("opened")
    u.keys("n", "n")
    u.snap("third change")
    u.keys("]", "]")
    u.snap("two files on")
    u.keys("v")
    u.snap("reviewed")
    u.keys("G")
    u.snap("end")
    u.keys("z")
    u.snap("all folded")
    u.keys("z", "g")
    u.snap("all open")
    (u.work / "aaa.txt").write_text("written while the view is open\n")
    u.keys("r")
    u.wait("1/6 reviewed" if u.front == "tui" else "6 files")
    u.keys("g")
    u.snap("read again")
    u.keys("s", "s")
    u.snap("staged")
    u.keys("s")
    u.wait("topic vs main")
    u.snap("branch")
    u.keys("s")
    u.wait("big.txt")
    u.keys("n", "a")
    u.snap("in the prompt")
    status = git(u, "status", "--porcelain").replace("?? aaa.txt\n", "")
    assert before == (status, (u.work / ".git/index").read_bytes()), "the view changed the repository"
