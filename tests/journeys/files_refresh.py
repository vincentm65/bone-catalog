"""files: the tree shows a file another program makes in the first seconds after
the tree reads its folder. The live refresh looks every 2 s; the folder as it was
read is its baseline, so a file made before that first look still shows.
Both apps."""

PACKAGES = ["files"]
FILES = {"notes.txt": "first line\nsecond line\nthird line\n"}


def play(u):
    u.type("/files")
    u.wait("notes.txt")
    # Right after the tree has read the folder, before the first look of the
    # live refresh: another program writes a file.
    (u.work / "fresh.txt").write_text("made by another program\n")
    u.wait("fresh.txt", timeout=8)
    u.snap("the tree shows the new file")
