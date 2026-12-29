"""git-diff in both apps: scroll with the wheel and the keys, step through the changes,
collapse and review files, use the file tree, open commits and branches, switch the scope,
put a change in the prompt, and close."""

import os
import subprocess

SIZE = (200, 45)
GUI_SIZE = (1500, 900)
PACKAGES = ["git-diff"]
LINES = "".join("line %d\n" % i for i in range(1, 61))
FILES = {"big.txt": LINES, "gone.txt": "one\ntwo\n", "old name.txt": "kept\n" * 12,
         "src/app.py": "def main():\n    total = count(1)\n    return total\n"}


DATES = {"GIT_AUTHOR_DATE": "2020-01-02T03:04:05Z", "GIT_COMMITTER_DATE": "2020-01-02T03:04:05Z"}


def git(u, *args):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                          cwd=u.work, env={**os.environ, **DATES}, text=True, capture_output=True, check=True).stdout


def wheel(u, notches):
    if u.front == "gui":
        u.drive("wheel", x=1300, y=500, dy=-60 * notches)
    else:
        for _ in range(notches):
            u.tmux("send-keys", "-t", "ab", "-H", *["%02x" % b for b in b"\x1b[<65;170;20M"])


def play(u):
    git(u, "init", "-q", "-b", "main")
    git(u, "add", "-A")
    git(u, "commit", "-qm", "start")
    git(u, "checkout", "-qb", "topic")
    (u.work / "readme.txt").write_text("about\n")
    git(u, "add", "readme.txt")
    git(u, "commit", "-qm", "Say what this is")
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
    u.wait("on topic")
    u.snap("opened")
    wheel(u, 6)
    u.wait_gone("def main")
    u.snap("the wheel scrolls")
    u.keys("g", "n", "n")
    u.snap("third change")
    u.keys("]", "]")
    u.snap("two files on")
    u.keys("v")
    u.wait("1/5 reviewed")
    u.snap("reviewed")
    u.keys("G")
    u.snap("end")
    u.keys("c")
    u.wait("Expand all")
    u.snap("all collapsed")
    u.keys("c", "g")
    u.wait("Collapse all")
    (u.work / "aaa.txt").write_text("written while the view is open\n")
    u.keys("r")
    u.wait("aaa.txt")
    if u.front == "tui":
        u.wait("· 6 files")
    u.snap("read again")
    u.keys("Tab", "g", "Enter")
    u.snap("a closed folder in the tree")
    u.keys("Down", "Down", "Enter")
    u.snap("a file from the tree")
    u.keys("f")
    u.wait_gone("Hide files")
    u.snap("no tree")
    u.keys("f", "Escape", "s", "s")
    u.wait_gone("big.txt")
    u.snap("staged")
    u.keys("2")
    u.wait("Whole branch in one diff")
    u.snap("commits")
    u.keys("Enter")
    u.wait("Everything on topic since main")
    u.snap("the whole branch")
    u.keys("Escape")
    u.wait("Commits on topic")
    u.keys("Down", "Enter")
    u.wait("readme.txt")
    u.snap("a commit")
    u.keys("Escape", "3")
    u.wait("you are here")
    u.snap("branches")
    u.keys("Down", "Enter")
    u.wait("Commits on main")
    u.snap("another branch")
    u.keys("Escape", "?")
    u.wait("next, previous change")
    u.snap("help")
    u.keys("Escape", "1", "s")
    u.wait("big.txt")
    u.keys("g", "n", "a")
    u.snap("in the prompt")
    status = git(u, "status", "--porcelain").replace("?? aaa.txt\n", "")
    assert before == (status, (u.work / ".git/index").read_bytes()), "the view changed the repository"
