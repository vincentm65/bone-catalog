import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import host
OUTPUT_LIMIT = 30000
STOP_GRACE = 3
MODELS_TIMEOUT = 45
IDLE_POLL = 0.3
EVENT_POLL = 0.05
KEEPALIVE = 5


def read_json(path, default=None):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


VERSION = (read_json(os.path.join(HERE, "manifest.json"), {}) or {}).get("version") or "0"


def write_json(path, value):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(value, f)
    os.replace(tmp, path)


def write_line(stream, message):
    stream.write(json.dumps(message) + "\n")
    stream.flush()


def append_event(run_dir, event):
    line = (json.dumps(event, ensure_ascii=host.WINDOWS) + "\n").encode(errors="replace")
    host.append(os.path.join(run_dir, "events.jsonl"), line)


def read_from(path, offset):
    try:
        with open(path, "rb") as f:
            f.seek(offset)
            data = f.read()
    except OSError:
        return b""
    return data[: data.rfind(b"\n") + 1]


def clip(text, limit=OUTPUT_LIMIT):
    text = text if isinstance(text, str) else json.dumps(text, ensure_ascii=False)
    if len(text) > limit:
        return text[:limit] + "\n[cut: " + str(len(text) - limit) + " more characters]"
    return text


def one_line(text, limit=160):
    text = " ".join(str(text).split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def child_pids():
    children = {}
    try:
        table = subprocess.run(["ps", "-A", "-o", "pid=,ppid="], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return children
    for line in table.splitlines():
        try:
            pid, parent = map(int, line.split())
        except ValueError:
            continue
        children.setdefault(parent, []).append(pid)
    return children


def descendants(pid):
    children, found, todo = child_pids(), [], [pid]
    while todo:
        for child in children.get(todo.pop(), []):
            found.append(child)
            todo.append(child)
    return found


def kill_all(pids):
    for pid in pids:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass


def wait_answer(run_dir, answer_id, poll=0.1):
    path = os.path.join(run_dir, "answers", answer_id + ".json")
    while True:
        value = read_json(path)
        if value is not None:
            return value
        time.sleep(poll)


class Run:
    write_line = staticmethod(write_line)
    version = VERSION

    def __init__(self, run_dir):
        self.dir = run_dir
        self.spec = read_json(os.path.join(run_dir, "spec.json"), {})
        self.inbox_seen = set()
        self.images = list(self.spec.get("images") or [])
        self.lock = threading.Lock()
        self.on_stop = None

    def emit(self, event):
        with self.lock:
            append_event(self.dir, event)

    def text(self, delta):
        if delta:
            self.emit({"t": "text", "d": delta})

    def reasoning(self, delta):
        if delta:
            self.emit({"t": "reasoning", "d": delta})

    def native_call(self, call_id, tool, summary, arguments):
        self.emit({"t": "native_call", "id": call_id, "tool": tool, "summary": one_line(summary), "input": arguments})

    def native_result(self, call_id, output, is_error=False):
        self.emit({"t": "native_result", "id": call_id, "output": clip(output or ""), "is_error": bool(is_error)})

    def step(self):
        self.emit({"t": "step"})

    def session(self, session_id):
        self.emit({"t": "session", "id": session_id})

    def usage(self, input_tokens=0, output_tokens=0, cached_tokens=0):
        self.emit({"t": "usage", "input_tokens": input_tokens or 0, "output_tokens": output_tokens or 0,
                   "cached_tokens": cached_tokens or 0})

    def approve(self, native_id, tool, summary, arguments):
        if self.spec.get("permissions") != "bone":
            return True, ""
        answer_id = "approval_" + uuid.uuid4().hex[:12]
        self.emit({"t": "approval", "id": answer_id, "native_id": native_id, "tool": tool,
                   "summary": one_line(summary), "input": arguments})
        answer = wait_answer(self.dir, answer_id)
        return bool(answer.get("allow")), answer.get("message") or "Refused in Bone"

    def steers(self):
        inbox = os.path.join(self.dir, "inbox")
        try:
            names = sorted(n for n in os.listdir(inbox) if n.endswith(".json"))
        except OSError:
            return []
        texts = []
        with self.lock:
            for name in names:
                if name in self.inbox_seen:
                    continue
                self.inbox_seen.add(name)
                value = read_json(os.path.join(inbox, name), {})
                if value.get("text") or value.get("images"):
                    texts.append(value.get("text") or "")
                    self.images += value.get("images") or []
        return texts

    def take_images(self):
        with self.lock:
            images, self.images = self.images, []
        return images

    def close_inbox(self):
        inbox = os.path.join(self.dir, "inbox")
        with self.lock:
            try:
                os.rename(inbox, inbox + ".closed")
                waiting = [n for n in os.listdir(inbox + ".closed") if n.endswith(".json") and n not in self.inbox_seen]
            except OSError:
                return not host.WINDOWS or not os.path.isdir(inbox)
            if waiting:
                os.rename(inbox + ".closed", inbox)
            return not waiting

    def idle_over(self, since):
        return since is not None and time.monotonic() - since >= (self.spec.get("idle") or 0) and self.close_inbox()

    def next_prompt(self):
        self.emit({"t": "done"})
        since = time.monotonic()
        while True:
            texts = self.steers()
            if texts:
                return "\n\n".join(texts)
            if self.idle_over(since):
                return None
            time.sleep(IDLE_POLL)

    def mcp_server(self):
        return {"name": "bone", "command": sys.executable,
                "args": ["-X", "utf8", "-I", os.path.join(HERE, "runner.py"), "mcp", self.dir]}

    def stop_child(self, proc, close):
        if host.WINDOWS:
            close()
            try:
                proc.wait(timeout=STOP_GRACE)
            except subprocess.TimeoutExpired:
                pass
            host.kill_job(proc)
            proc.wait()
            return
        tree = descendants(proc.pid)
        close()
        try:
            proc.wait(timeout=STOP_GRACE)
        except subprocess.TimeoutExpired:
            tree += [proc.pid] + descendants(proc.pid)
        kill_all(tree)
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.wait()

    def child_env(self, drop=()):
        env = dict(os.environ)
        for name in drop:
            env.pop(name, None)
        env.update(self.spec.get("env") or {})
        return env


def load_backend(name):
    return __import__(name + "_backend")


def models(kind):
    host.contain()
    argv, env, lines, pick = load_backend(kind).model_query(VERSION)
    proc = subprocess.Popen(argv, cwd=tempfile.gettempdir(), env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, encoding="utf-8", errors="replace")
    timer = threading.Timer(MODELS_TIMEOUT, proc.kill)
    timer.start()
    try:
        proc.stdin.write("".join(json.dumps(line) + "\n" for line in lines))
        proc.stdin.flush()
        for line in proc.stdout:
            try:
                found = pick(json.loads(line))
            except (ValueError, AttributeError, TypeError):
                continue
            if found is not None:
                return found
        return []
    finally:
        timer.cancel()
        proc.kill()
        proc.wait()


def terminate(signum, frame):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    raise SystemExit(128 + signum)


def watch_owner(owner):
    while host.alive(owner):
        time.sleep(1)
    os.kill(os.getpid(), signal.SIGTERM)


def discard(run):
    if host.WINDOWS:
        with open(os.devnull, "w") as null:
            os.dup2(null.fileno(), 1)
            os.dup2(null.fileno(), 2)
    if run.spec.get("keep_runs"):
        try:
            os.remove(os.path.join(run.dir, "pid"))
        except FileNotFoundError:
            pass
        return
    for _ in range(50 if host.WINDOWS else 1):
        shutil.rmtree(run.dir, ignore_errors=True)
        if not os.path.exists(run.dir):
            return
        time.sleep(0.1)


def watch_stop(run, owner):
    stop = os.path.join(run.dir, "stop")
    while host.alive(owner) and os.path.isdir(run.dir) and not os.path.exists(stop):
        time.sleep(0.2)
    try:
        if run.on_stop:
            run.on_stop()
    finally:
        discard(run)
        os._exit(0)


def serve_events(run_dir):
    token = uuid.uuid4().hex
    path = os.path.join(run_dir, "events.jsonl")

    class Events(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            route, _, offset = self.path.partition("?from=")
            if route != "/" + token or not offset.isdigit():
                self.send_error(404)
                return
            offset, quiet = int(offset), 0
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            try:
                while True:
                    data = read_from(path, offset)
                    if not data and quiet < KEEPALIVE:
                        time.sleep(EVENT_POLL)
                        quiet += EVENT_POLL
                        continue
                    out = b""
                    for line in data.split(b"\n")[:-1]:
                        offset += len(line) + 1
                        out += b"data: %d %s\n\n" % (offset, line)
                    self.wfile.write(out or b":\n\n")
                    self.wfile.flush()
                    quiet = 0
            except OSError:
                pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Events)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with open(os.path.join(run_dir, "url.tmp"), "w") as f:
        f.write("http://127.0.0.1:%d/%s" % (server.server_address[1], token))
    os.replace(os.path.join(run_dir, "url.tmp"), os.path.join(run_dir, "url"))


def serve(run_dir, owner):
    host.contain()
    if not host.WINDOWS and os.getpgrp() != os.getpid():
        os.setsid()
    signal.signal(signal.SIGTERM, terminate)
    with open(os.path.join(run_dir, "pid"), "w") as f:
        f.write(str(os.getpid()))
    run = Run(run_dir)
    watcher, watched = (watch_stop, (run, owner)) if host.WINDOWS else (watch_owner, (owner,))
    threading.Thread(target=watcher, args=watched, daemon=True).start()
    try:
        try:
            serve_events(run_dir)
            cwd = run.spec.get("cwd")
            if cwd and not os.path.isdir(cwd):
                raise RuntimeError("the chat's folder " + cwd + " no longer exists: start the chat in a folder that exists")
            load_backend(run.spec["backend"]).run(run)
            if run.spec.get("idle"):
                raise SystemExit(0)
        except Exception as e:
            traceback.print_exc()
            run.emit({"t": "error", "message": one_line(str(e) or type(e).__name__, 2000)})
        while os.path.isdir(run_dir):
            time.sleep(1)
    except SystemExit:
        discard(run)
        raise


def alive(run_dir):
    try:
        if time.time() - os.path.getmtime(os.path.join(run_dir, "spec.json")) < 10 and not os.path.exists(os.path.join(run_dir, "pid")):
            return True
        with open(os.path.join(run_dir, "pid")) as f:
            return host.alive(int(f.read().strip()))
    except (OSError, ValueError):
        return False


def wait(run_dir, offset, timeout_ms):
    path = os.path.join(run_dir, "events.jsonl")
    deadline = time.time() + timeout_ms / 1000
    while True:
        data = read_from(path, offset)
        if data or time.time() >= deadline or not alive(run_dir):
            break
        time.sleep(EVENT_POLL)
    sys.stdout.write("%d %d\n" % (offset + len(data), 1 if alive(run_dir) else 0))
    sys.stdout.write(data.decode(errors="replace"))


def find(run_dir, native_id, timeout_ms):
    path = os.path.join(run_dir, "events.jsonl")
    deadline = time.time() + timeout_ms / 1000
    while True:
        try:
            with open(path) as f:
                for line in f:
                    if native_id in line:
                        try:
                            event = json.loads(line)
                        except ValueError:
                            continue
                        if event.get("t") == "native_result" and event.get("id") == native_id:
                            sys.stdout.write(line)
                            return
        except OSError:
            pass
        if not alive(run_dir):
            sys.exit(1)
        if time.time() >= deadline:
            return
        time.sleep(0.1)


def new():
    try:
        path = tempfile.mkdtemp(prefix="bone-native.", dir=None if host.WINDOWS else "/tmp")
        os.mkdir(os.path.join(path, "answers"))
        os.mkdir(os.path.join(path, "inbox"))
    except OSError as e:
        sys.exit("could not make a run folder in " + (tempfile.gettempdir() if host.WINDOWS else "/tmp")
                 + ": check that it exists and has free space (" + str(e) + ")")
    print(json.dumps(os.path.realpath(path) if host.WINDOWS else path))


def launch(run_dir, owner):
    options = {"cwd": run_dir, "start_new_session": True}
    if host.WINDOWS:
        owner = host.parent(owner)
        options = {"cwd": tempfile.gettempdir(), "creationflags": subprocess.CREATE_NO_WINDOW}
    with open(os.path.join(run_dir, "runner.log"), "wb") as log:
        subprocess.Popen([sys.executable, "-X", "utf8", "-I", os.path.join(HERE, "runner.py"), "serve", run_dir,
                          str(owner)], stdin=subprocess.DEVNULL, stdout=log, stderr=log, **options)


def sweep(run_dir):
    if not alive(run_dir) and not read_json(os.path.join(run_dir, "spec.json"), {}).get("keep_runs"):
        shutil.rmtree(run_dir, ignore_errors=True)


def check():
    print(json.dumps([name for name in ("claude", "codex")
                      if not host.find(name, "~/.local/bin", "~/.npm-global/bin")]))


def object_schema(schema):
    if not isinstance(schema, dict):
        return {"type": "object", "properties": {}}
    schema = dict(schema)
    schema.setdefault("type", "object")
    if not isinstance(schema.get("properties"), dict):
        schema["properties"] = {}
    if "required" in schema and not schema["required"]:
        del schema["required"]
    return schema


def mcp(run_dir):
    tools = read_json(os.path.join(run_dir, "tools.json"), []) or []
    by_name = {t["name"]: t for t in tools if isinstance(t, dict) and t.get("name")}
    out_lock = threading.Lock()

    def send(message):
        with out_lock:
            write_line(sys.stdout, message)

    def call(request_id, params):
        name = params.get("name")
        if name not in by_name:
            send({"jsonrpc": "2.0", "id": request_id, "result": {
                "content": [{"type": "text", "text": "Unknown Bone tool: " + str(name)}], "isError": True}})
            return
        call_id = "bone_" + uuid.uuid4().hex[:16]
        append_event(run_dir, {"t": "bone_call", "id": call_id, "name": name,
                               "arguments": params.get("arguments") or {}})
        answer = wait_answer(run_dir, call_id)
        images = [{"type": "image", "data": data, "mimeType": "image/png"} for data in answer.get("images") or []]
        send({"jsonrpc": "2.0", "id": request_id, "result": {
            "content": [{"type": "text", "text": answer.get("content") or ""}] + images,
            "isError": bool(answer.get("is_error"))}})

    sys.stdin.reconfigure(errors="replace")
    for line in sys.stdin:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        request_id = message.get("id") if isinstance(message, dict) else None
        params = (message.get("params") or {}) if isinstance(message, dict) else None
        if not isinstance(params, dict):
            send({"jsonrpc": "2.0", "id": request_id, "error": {"code": -32600, "message": "Invalid Request"}})
            continue
        method = message.get("method")
        if request_id is None:
            continue
        if method == "initialize":
            send({"jsonrpc": "2.0", "id": request_id, "result": {
                "protocolVersion": params.get("protocolVersion") or "2025-06-18",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "bone", "version": VERSION}}})
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": request_id, "result": {"tools": [
                {"name": t["name"], "description": t.get("description") or "",
                 "inputSchema": object_schema(t.get("parameters"))} for t in by_name.values()]}})
        elif method == "tools/call":
            threading.Thread(target=call, args=(request_id, params), daemon=True).start()
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": request_id, "result": {}})
        else:
            send({"jsonrpc": "2.0", "id": request_id, "error": {"code": -32601, "message": "Method not found"}})


def main():
    command, run_dir = sys.argv[1], (sys.argv[2:] or [None])[0]
    if command == "new":
        new()
    elif command == "check":
        check()
    elif command == "launch":
        launch(run_dir, int(sys.argv[3]))
    elif command == "sweep":
        sweep(run_dir)
    elif command == "serve":
        serve(run_dir, int(sys.argv[3]))
    elif command == "wait":
        wait(run_dir, int(sys.argv[3]), int(sys.argv[4]))
    elif command == "find":
        find(run_dir, sys.argv[3], int(sys.argv[4]))
    elif command == "mcp":
        mcp(run_dir)
    elif command == "models":
        try:
            print(json.dumps(models(run_dir)))
        except (OSError, RuntimeError):
            print("[]")


if __name__ == "__main__":
    main()
