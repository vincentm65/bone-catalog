"""windows: tiled chat windows, with the prefix (alt+w): split, focus, zoom,
equalize, swap, close, and /win."""

import time

PACKAGES = ["windows"]


def snap(u, label):
    # A blank chat paints its welcome box over its first second: wait for it.
    time.sleep(1.5)
    u.snap(label)


def play(u):
    u.wait("New session")
    snap(u, "one window")
    u.keys("M-w", "v")
    snap(u, "split right: a second chat, focused")
    u.keys("M-w", "s")
    snap(u, "split below")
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
    u.type("/win equal")
    snap(u, "after /win equal")
    u.keys("M-w", "o")
    snap(u, "only this window")
