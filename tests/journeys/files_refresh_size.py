"""files: the TUI's tree shows a file's new size when another program grows it in
the first seconds after the tree read its folder (the live refresh's baseline
is the folder as it was read). The desktop tree shows no sizes."""

PACKAGES = ["files"]
FILES = {"notes.txt": "first line\nsecond line\nthird line\n"}
FRONTS = ("tui",)


def play(u):
    u.type("/files")
    u.wait("34 B")
    # The sizes come from a job right after the read: write as soon as they show.
    (u.work / "notes.txt").write_text("x" * 2048 + "\n")
    u.wait("2.0 KB", timeout=8)
    u.snap("the tree shows the new size")
