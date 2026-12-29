"""windows: panes and tabs of chats, with the prefix (alt+w): the menu, splits,
focus, zoom, equalize, stacking a tab and giving it its own pane, close, undo,
layouts, and /win."""

import time

PACKAGES = ["windows"]


def snap(u, label):
    # A blank chat paints its welcome box over its first second: wait for it.
    time.sleep(1.5)
    u.snap(label)


def play(u):
    u.wait("New session" if u.front == "tui" else "Ask bone")
    snap(u, "one chat, no tabs")
    u.keys("M-w", "v")
    u.wait("Open on the right")
    snap(u, "a new pane asks what to show")
    u.keys("Enter")
    snap(u, "split right: a second chat, focused")
    u.keys("M-w", "s")
    u.wait("Open below")
    u.keys("Enter")
    snap(u, "split below")
    u.keys("M-w")
    u.wait("Fill the window with this pane")
    snap(u, "the menu")
    u.keys("Escape")
    u.keys("M-w", "h")
    u.keys("M-w", "=")
    snap(u, "every pane the same size")
    u.keys("M-w", "z")
    snap(u, "zoomed")
    u.keys("M-w", "z")
    snap(u, "zoomed back")
    u.keys("M-w", "w")
    u.keys("M-w", "h")
    u.keys("M-w", "L")
    snap(u, "stacked with the pane to the right")
    u.keys("M-w", "N")
    snap(u, "the tab before")
    u.keys("M-w", "m")
    snap(u, "moved to its own pane")
    u.keys("M-w", "q")
    snap(u, "closed a tab")
    u.keys("M-w", "u")
    snap(u, "brought it back")
    u.type("/win equal")
    snap(u, "after /win equal")
    u.type("/win main")
    snap(u, "one big, the rest beside it")
    u.keys("M-w", "o")
    snap(u, "only this tab")
