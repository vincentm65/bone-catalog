import json, os, re, signal, subprocess, sys, tempfile, threading, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HELPER = re.search(r"local HELPER = \[==\[\n(.*?)\]==\]", (ROOT / "plugins/term/lua/term/host.lua").read_text(), re.S).group(1)


def typed(data):
    return b"d %d\n%s" % (len(data), data)


class Remote:
    def __init__(self, cwd, *args):
        env = dict(os.environ, SHELL="/bin/sh", PS1="$ ", HOME=str(cwd))
        env.pop("ENV", None)
        self.p = subprocess.Popen([sys.executable, "-c", HELPER, *args], cwd=cwd, env=env,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_IGN))
        self.out, self.err = b"", b""
        for name in ("out", "err"):
            threading.Thread(target=self.read, args=(name, getattr(self.p, "std" + name)), daemon=True).start()

    def read(self, name, pipe):
        while data := os.read(pipe.fileno(), 65536):
            setattr(self, name, getattr(self, name) + data)

    def send(self, data):
        self.p.stdin.write(data)
        self.p.stdin.flush()

    def type(self, data):
        self.send(typed(data))

    def until(self, what, check, seconds=10):
        end = time.time() + seconds
        while time.time() < end:
            if check():
                return
            time.sleep(0.01)
        raise AssertionError(f"timed out: {what}\nout {self.out[-600:]!r}\nerr {self.err[-600:]!r}")

    def see(self, text):
        self.until(text, lambda: text in self.out)

    def places(self):
        return [json.loads(line) for line in self.err.decode().splitlines()]


with tempfile.TemporaryDirectory() as temporary:
    base = Path(temporary).resolve()
    (base / "inner").mkdir()

    r = Remote(base, "30", "90")
    r.type(b"stty size; echo $TERM\n")
    r.see(b"30 90\r\n")
    r.see(b"xterm-256color\r\n")
    r.until("the first folder", lambda: {"program": None, "cwd": str(base)} in r.places())
    r.type(b"grep SigIgn /proc/self/status\n")
    r.until("no signal is ignored", lambda: re.search(rb"SigIgn:\s+0+\r\n", r.out))
    r.send(b"r 12 40\n")
    r.type(b"stty size\n")
    r.see(b"12 40\r\n")

    frame = typed(b"echo sp$((1))t\n")
    for i in range(len(frame)):
        r.send(frame[i:i + 1])
    r.see(b"sp1t\r\n")
    r.send(typed(b"echo a$((") + typed(b"1+1))\n") + b"r 20 50\n" + typed(b"stty size\n"))
    r.see(b"a2\r\n")
    r.see(b"20 50\r\n")

    r.type(b"cd inner\n")
    r.until("the new folder", lambda: r.places()[-1] == {"program": None, "cwd": str(base / "inner")})
    r.type(b"sleep 30\n")
    r.until("the running program", lambda: r.places()[-1]["program"] == "sleep")
    r.type(b"\x03")
    r.until("ctrl+c stopped it", lambda: r.places()[-1]["program"] is None)

    big = b"".join(b"%06d\n" % i for i in range(30000))
    r.type(b"stty -echo; head -c %d | cksum; stty echo; echo do''ne\n" % len(big))
    r.until("echo is off", lambda: r.places()[-1]["program"] == "head")
    r.type(big)
    want = subprocess.run(["cksum"], input=big, capture_output=True).stdout.split()
    r.see(b" ".join(want[:2]))
    r.see(b"done\r\n")
    r.type(b"exit 7\n")
    assert r.p.wait(10) == 7

    r = Remote(base, "24", "80", "printf 'x%.0s' $(seq 1 200000); echo; exit 3")
    assert r.p.wait(20) == 3
    r.until("all of a command's output", lambda: r.out == b"x" * 200000 + b"\r\n")

    r = Remote(base, "24", "80")
    r.type(b"echo pid:$$:\n")
    r.until("the shell's pid", lambda: re.search(rb"pid:(\d+):", r.out))
    pid = int(re.search(rb"pid:(\d+):", r.out).group(1))
    r.p.stdin.close()
    r.p.wait(10)
    r.until("the shell ended with the connection", lambda: not os.path.exists(f"/proc/{pid}"))

print("term_host_test: ok")
