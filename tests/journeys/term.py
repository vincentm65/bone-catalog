"""term: the terminal panel with a shell: a split, tabs, zoom, closing a pane,
back to the prompt, a command in a tab, and the keys that go to the program."""

PACKAGES = ["term"]


def play(u):
    u.type("/term")
    u.type("echo garden-term-ok")
    # The typed line and its output both show the text: wait for the output,
    # then for the pane's name (bone reads it a second after the shell starts).
    u.wait_for(lambda: u.screen().count("garden-term-ok") >= 2, "the command's output")
    u.wait("1 work")
    u.snap("a shell with the command's output")
    u.keys("M-\\")
    u.wait("work ·2")
    u.snap("split right")
    u.keys("M-t")
    u.wait("2 work")
    u.snap("a new tab")
    u.keys("M-1")
    u.keys("M-z")
    u.snap("zoomed")
    u.keys("M-z")
    u.keys("M-x")
    u.snap("a pane closed")
    u.keys("C-]")
    u.snap("back at the prompt")
    u.type("/term printf garden-cmd-ok")
    u.wait("enter closes")
    u.snap("a command's output, marked with its exit code")
    u.keys("Enter")
    u.snap("the command's tab closed")
