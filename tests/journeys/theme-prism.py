"""theme-prism: a chat turn in the prism theme, the session picker (ctrl+o, then
closed again with ctrl+o), /archive (which starts a new chat), then a second
question in that new chat. The prism theme has no gui/ folder, so the desktop
app does not run it: TUI only.

The header's logo and wave animate (colour as well as glyphs) and never settle
for ab.py, so the journey sets prism's own motion to "still" (F4). The
animation itself is not compared."""

PACKAGES = ["prism"]
LIBRARY = "prism"
FRONTS = ("tui",)
SETTINGS = {"tui": {"prism_motion": "still"}}
MODEL = 'return { content = "prism reply" }'


def play(u):
    u.type("first question")
    u.wait("prism reply")
    u.snap("the first turn")
    u.keys("C-o")
    u.snap("the session picker")
    u.keys("C-o")
    u.snap("picker closed")
    u.type("/archive")
    u.wait_gone("prism reply")
    u.snap("archived, a new chat")
    u.type("second question")
    u.wait("prism reply")
    u.snap("the second turn")
