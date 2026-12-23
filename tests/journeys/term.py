"""term: a docked terminal with a shell: a split, zoom, closing a pane, back to
the prompt, a command in a split of the same terminal, and the keys that go
to the program."""

PACKAGES = ["term"]


def play(u):
    u.type("/term")
    u.wait("$")
    u.type("echo garden-term-ok")
    # The typed line and its output both show the text: wait for the output.
    u.wait_for(lambda: u.screen().count("garden-term-ok") >= 2, "the command's output")
    u.snap("a shell with the command's output")
    prompts = u.screen().count("$")
    u.keys("M-\\")
    u.wait_for(lambda: u.screen().count("$") > prompts, "the second shell")
    u.snap("split right")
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
    u.snap("the command's pane closed")
