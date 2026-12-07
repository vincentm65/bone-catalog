"""files: the panel as a user uses it. The tree on the work folder, quick open, a
text file (open, type, save, find, go to a line), a Lua file, a CSV table, a 3D
model, a picture, a GIF, a video, an HTML page (its text, the reader), a PDF, the
search, properties, duplicate, then the panel closes.
Nothing is downloaded: the media come from the ffmpeg on this machine."""

PACKAGES = ["files"]
SETTINGS = {"files.html_view": "reader"}
CORE = '''
local home = os.getenv("HOME") or "/tmp"
bone.system("cd " .. home .. "/work && ffmpeg -loglevel error -y -f lavfi -i testsrc=size=160x120:rate=10 -frames:v 1 pic.png"
  .. " && ffmpeg -loglevel error -y -f lavfi -i testsrc=size=160x120:rate=10 -t 2 clip.mp4"
  .. " && ffmpeg -loglevel error -y -f lavfi -i testsrc=size=64x64:rate=5 -t 1 anim.gif", { timeout = 60000 })
'''
FILES = {
    "notes.txt": "first line\nsecond line\nthird line\n",
    "app.lua": '-- a small file\nlocal function greet(name)\n  return "hello " .. name\nend\nprint(greet("files"))\n',
    "data.csv": "name,qty\napple,3\npear,5\n",
    "cube.stl": ("solid tetra\n"
                 "facet normal 0 0 -1\n outer loop\n  vertex 0 0 0\n  vertex 1 0 0\n  vertex 0 1 0\n endloop\nendfacet\n"
                 "facet normal 0 -1 0\n outer loop\n  vertex 0 0 0\n  vertex 0 0 1\n  vertex 1 0 0\n endloop\nendfacet\n"
                 "facet normal -1 0 0\n outer loop\n  vertex 0 0 0\n  vertex 0 1 0\n  vertex 0 0 1\n endloop\nendfacet\n"
                 "facet normal 1 1 1\n outer loop\n  vertex 1 0 0\n  vertex 0 0 1\n  vertex 0 1 0\n endloop\nendfacet\n"
                 "endsolid tetra\n"),
    "page.html": "<!doctype html><html><head><title>Page</title></head><body><h1>Hello page</h1><p>Some text for the reader.</p></body></html>\n",
    "doc.pdf": "%PDF-1.4\nnot a real pdf\n",
}


def open_by_name(u, name, ready=None):
    u.keys("C-p")
    u.snap("quick open")
    u.type(name, enter=False)
    u.snap("quick open: " + name)
    u.keys("Enter")
    if ready:
        ready(u)
    u.snap(name + " opened")


def pause_gif(u):
    # A GIF plays by itself when it opens, and its picture keeps moving, so the
    # screen never settles. Wait for its frames to show (both fronts say "frames"),
    # then press space: the key a user presses to pause it.
    u.wait("frames")
    u.keys("Space")


def wait_tree_size(u):
    # The TUI's tree shows each file's size. Its live refresh can stay off after a
    # slow look (ui.lua act.poll), so the tree can keep the old size: read the
    # folder again with r, as a user would, and wait for the saved size. The
    # desktop tree shows no sizes.
    if u.front == "tui":
        u.keys("r")
        u.wait("41 B")


def wait_page(u):
    # The desktop app draws a web page with a headless browser (Firefox here):
    # "Drawing the page…" shows while it does, then the picture takes its place.
    # The text has no picture to wait on, so wait for it to show and then go.
    if u.front == "gui":
        u.wait("Drawing the page")
        u.wait_gone("Drawing the page")


def play(u):
    u.type("/files")
    u.wait("notes.txt")
    u.snap("the tree on the work folder")
    open_by_name(u, "notes")
    u.type(" edited", enter=False)
    u.keys("C-s")
    # The editor says "Saved" once the file is on disk, and keeps it for 9 s.
    u.wait("Saved")
    u.snap("after typing and saving")
    u.keys("C-f")
    u.type("third", enter=False)
    u.keys("Enter")
    u.snap("find: third")
    u.keys("Escape")
    u.snap("find closed")
    u.keys("C-l")
    u.type("2", enter=False)
    u.keys("Enter")
    u.snap("went to line 2")
    u.keys("Escape")
    wait_tree_size(u)
    u.snap("back to the tree")
    open_by_name(u, "app.lua")
    open_by_name(u, "data.csv")
    open_by_name(u, "cube.stl")
    open_by_name(u, "pic.png")
    open_by_name(u, "anim.gif", ready=pause_gif)
    open_by_name(u, "clip.mp4")
    open_by_name(u, "page.html", ready=wait_page)
    open_by_name(u, "doc.pdf")
    u.keys("Escape")
    u.snap("back to the tree from the PDF")
    u.keys("s")
    u.type("third", enter=False)
    u.snap("search: third")
    u.keys("Escape")
    u.snap("search closed")
    u.keys("i")
    u.snap("properties of the row")
    u.keys("Escape")
    u.snap("properties closed")
    u.keys("D")
    u.snap("duplicated")
    u.keys("q")
    # The tab bar (Files  Search  Changed) goes with the panel.
    u.wait_gone("Files  Search  Changed")
    u.snap("the panel closed")
