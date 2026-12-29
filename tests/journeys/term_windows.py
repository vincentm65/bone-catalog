"""term with windows: a terminal beside the chat, another stacked on it, the key
between it and the chat, a chat opened from it that leaves it alone, and closing
the shell."""

import time

PACKAGES = ["term", "windows"]


def snap(u, label):
    time.sleep(1.5)
    u.snap(label)


def play(u):
    u.wait("New session" if u.front == "tui" else "Ask bone")
    u.type("/term")
    u.wait("$")
    u.type("echo beside-the-chat")
    u.wait_for(lambda: u.screen().count("beside-the-chat") >= 2, "the command's output")
    u.wait("work")
    snap(u, "a terminal beside the chat, named after its folder")
    u.keys("M-w", "c")
    u.wait("+ terminal")
    snap(u, "a new tab asks what to show")
    u.keys("Down")
    u.keys("Enter")
    u.wait_for(lambda: "beside-the-chat" not in u.screen() and "$" in u.screen(), "a second shell over the first")
    u.type("echo in-its-own-tab")
    u.wait_for(lambda: u.screen().count("in-its-own-tab") >= 2, "the command's output")
    snap(u, "two terminals in one pane")
    u.keys("M-\\")
    u.wait_for(lambda: u.screen().count("$") >= 3, "the split")
    u.keys("M-z")
    snap(u, "a zoomed pane says so in the name")
    u.keys("M-x")
    u.keys("C-]")
    snap(u, "the key goes back to the chat")
    u.keys("C-]")
    snap(u, "and to the last terminal again")
    u.keys("M-w", "p")
    u.wait("+ new chat")
    u.keys("Enter")
    u.wait_gone("in-its-own-tab")
    snap(u, "a chat picked in a terminal gets its own tab")
    u.keys("M-w", "q")
    u.wait("in-its-own-tab")
    u.keys("M-w", "1")
    u.wait("beside-the-chat")
    u.keys("M-w", "2")
    u.wait("in-its-own-tab")
    u.type("exit")
    u.wait("beside-the-chat")
    snap(u, "the shell ended and took its tab with it")
