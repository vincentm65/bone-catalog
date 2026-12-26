"""files: the pointer in the desktop app's tree. A right click opens the menu of a
file, of a folder, of the folder pinned over a scrolled list and of the editor;
the pinned folder lights up under the pointer while it keeps covering the row
beneath it; and dragged onto another folder it moves there, and the next click
opens a file."""

PACKAGES = ["files"]
FRONTS = ("gui",)
GUI_SIZE = (1300, 800)
FILES = {"docs/n%02d.txt" % i: "text of %02d\n" % i for i in range(1, 81)}
FILES["top.txt"] = "top text\n"
FILES["zoo/keep.txt"] = "kept\n"


def shown(item):
    x0, y0, x1, y1 = item["box"]
    cx0, cy0, cx1, cy1 = item["clip"]
    return x1 > cx0 and x0 < cx1 and y1 > cy0 and y0 < cy1


def middle(u, name):
    """The center of the last painted text that is just this name."""
    boxes = [i["box"] for i in u.frame() if i["k"] == "text" and i["text"] == name and shown(i)]
    x0, y0, x1, y1 = boxes[-1]
    return (x0 + x1) / 2, (y0 + y1) / 2


def fills(u, name):
    """The fills painted under this name and over every other text of its row."""
    items = u.frame()
    at = [n for n, i in enumerate(items) if i["k"] == "text" and i["text"] == name and shown(i)][-1]
    x0, y0, x1, y1 = items[at]["box"]
    y = (y0 + y1) / 2
    out = []
    for i in items[:at]:
        a0, b0, a1, b1 = i["box"]
        if i["k"] == "text" and b0 < y1 and b1 > y0 and a0 < x1 and a1 > x0:
            out = []
        elif i["k"] == "rect" and a0 <= x0 and a1 >= x1 and b0 <= y <= b1:
            out.append(i["d"].split(" ")[0])
    return out


def right_click(u, name, item):
    x, y = middle(u, name)
    u.drive("right_click", x=x, y=y)
    u.wait(item)
    u.snap("the menu of " + name)
    u.keys("Escape")
    u.wait_gone(item)
    return (x, y), middle(u, name)


def play(u):
    u.type("/files")
    u.wait("top.txt")
    u.keys("Right")
    u.wait("n03.txt")
    right_click(u, "docs", "Close folder")
    right_click(u, "n03.txt", "Rename…")
    before, after = right_click(u, "n20.txt", "Rename…")
    assert before == after, "the list moved under the menu: %s, %s" % (before, after)
    u.click("n05.txt")
    u.wait("text of 05")
    right_click(u, "text of 05", "Select all")

    x, y = middle(u, "n08.txt")
    u.drive("wheel", x=x, y=y, dy=-600)
    u.wait_gone("n03.txt")
    u.wait_for(lambda: any(f.endswith("ff") for f in fills(u, "docs")), "the pinned folder to cover the row under it")
    rest = fills(u, "docs")
    x, y = middle(u, "docs")
    u.drive("hover", x=x, y=y)
    u.wait_for(lambda: fills(u, "docs") != rest, "the pinned folder to light up")
    u.settle("the pinned folder under the pointer")
    lit = fills(u, "docs")
    u.wait_for(lambda: any(f.endswith("ff") for f in lit), "the lit pinned folder to cover the row under it, not %s" % lit,
               timeout=1)
    u.snap("the pinned folder under the pointer")
    right_click(u, "docs", "Close folder")

    x, y = middle(u, "n08.txt")
    u.drive("wheel", x=x, y=y, dy=-5000)
    u.wait("top.txt")
    u.settle("the end of the list")
    x, y = middle(u, "docs")
    u.drive("press", x=x, y=y)
    x, y = middle(u, "zoo")
    u.drive("hover", x=x, y=y)
    u.snap("the pinned folder dragged onto another")
    u.drive("release", x=x, y=y)
    u.wait_for(lambda: (u.work / "zoo/docs/n01.txt").exists(), "docs to move into zoo")
    u.wait_gone("n80.txt")

    def opened():
        u.click("top.txt")
        return "top text" in u.screen()

    u.wait_for(opened, "a click to open a file after a drag")
