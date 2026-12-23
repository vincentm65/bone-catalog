"""windows: tiled chat windows, with the prefix (alt+w): the menu, new windows,
focus, zoom, equalize, swap, close, undo, layouts, and /win."""

import time

PACKAGES = ["windows"]


def snap(u, label):
    # A blank chat paints its welcome box over its first second: wait for it.
    time.sleep(1.5)
    u.snap(label)


def play(u):
    u.wait("New session" if u.front == "tui" else "Ask bone")
    snap(u, "one window")
    u.keys("M-w", "v")
    u.wait("New window on the right")
    snap(u, "a new window asks what to show")
    u.keys("Enter")
    snap(u, "split right: a second chat, focused")
    u.keys("M-w", "s")
    u.wait("New window below")
    u.keys("Enter")
    snap(u, "split below")
    u.keys("M-w")
    u.wait("Fill the screen")
    snap(u, "the menu")
    u.keys("Escape")
    u.keys("M-w", "h")
    u.keys("M-w", "=")
    snap(u, "every window the same size")
    u.keys("M-w", "z")
    snap(u, "zoomed")
    u.keys("M-w", "z")
    snap(u, "zoomed back")
    u.keys("M-w", "w")
    u.keys("M-w", "L")
    snap(u, "swapped with the window to the right")
    u.keys("M-w", "q")
    snap(u, "closed a window")
    u.keys("M-w", "u")
    snap(u, "brought it back")
    u.type("/win equal")
    snap(u, "after /win equal")
    u.type("/win main")
    snap(u, "one big, the rest beside it")
    u.keys("M-w", "o")
    snap(u, "only this window")
