"""theme-zen: a chat turn in the zen theme, the session picker (ctrl+o, then
closed again with ctrl+o), /archive (which starts a new chat), then a second
question in that new chat. The zen theme has no gui/ folder, so the desktop
app does not run it: TUI only."""

PACKAGES = ["zen"]
LIBRARY = "zen"
FRONTS = ("tui",)
MODEL = 'return { content = "zen reply" }'


def play(u):
    u.type("first question")
    u.wait("zen reply")
    u.snap("the first turn")
    u.keys("C-o")
    u.snap("the session picker")
    u.keys("C-o")
    u.snap("picker closed")
    u.type("/archive")
    u.wait_gone("zen reply")
    u.snap("archived, a new chat")
    u.type("second question")
    u.wait("zen reply")
    u.snap("the second turn")
