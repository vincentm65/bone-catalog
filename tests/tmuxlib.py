"""Shared helpers for the tmux-driven tests (tests/*_tmux_test.py).

Each test keeps its own tmux server (-L/-S), pane target and wait rules; these
build the tmux(), screen(), wait() and fake model from those values. A test
imports it as `import tmuxlib`: python3 puts tests/ on sys.path.
"""
import subprocess
import time
from http.server import BaseHTTPRequestHandler


def runner(*server):
    """tmux(*args). server is the -L or -S arguments; none means the default server."""

    def tmux(*args):
        return subprocess.check_output(["tmux", *server, *args], text=True)

    return tmux


def pane(tmux, target):
    """screen(): the text of the pane at target."""

    def screen():
        return tmux("capture-pane", "-p", "-N", "-t", target)

    return screen


def waiter(screen):
    """wait(text, absent=False): the snapshot once text is on screen (or gone, with absent). Gives up after 15 seconds."""

    def wait(text, absent=False):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            snapshot = screen()
            if (text not in snapshot) if absent else (text in snapshot):
                return snapshot
            time.sleep(0.1)
        raise AssertionError("waiting for " + repr(text) + "\n" + screen())

    return wait


def model_handler(requests):
    """The fake model endpoint: it records each request in requests and refuses it (these tests make no model calls)."""

    class Model(BaseHTTPRequestHandler):
        def do_POST(self):
            requests.append(self.path)
            self.send_error(500, "No model calls allowed")

        def log_message(self, *args):
            pass

    return Model
