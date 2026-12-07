"""theme-notebook: a chat turn in the notebook theme, the session browser
(ctrl+o, then closed again with ctrl+o), /archive (which starts a new chat),
then a second question in that new chat. The notebook has no gui/ folder, so
the desktop app does not run it: TUI only."""

PACKAGES = ["notebook"]
LIBRARY = "notebook"
FRONTS = ("tui",)
MODEL = 'return { content = "notebook reply" }'


def play(u):
    u.type("first question")
    u.wait("notebook reply")
    u.snap("the first cell")
    u.keys("C-o")
    u.wait("TODAY")
    u.snap("the session browser")
    u.keys("C-o")
    u.snap("browser closed")
    u.type("/archive")
    u.wait_gone("notebook reply")
    u.snap("archived, a new chat")
    u.type("second question")
    u.wait("notebook reply")
    u.snap("the second cell")
