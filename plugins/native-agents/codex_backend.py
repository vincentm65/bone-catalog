import collections
import itertools
import json
import os
import queue
import shutil
import subprocess
import threading
import time

TOOL_ITEMS = ("commandExecution", "fileChange", "webSearch", "mcpToolCall", "dynamicToolCall", "imageView",
              "imageGeneration", "collabAgentToolCall")
APPROVALS = {"item/commandExecution/requestApproval": "commandExecution",
             "item/fileChange/requestApproval": "fileChange"}
FAILED = ("failed", "declined")
BONE_SERVER = "bone"
STEER_POLL = 0.25
CODEX_TOOL_FEATURES = ("shell_tool", "unified_exec", "apps", "plugins", "image_generation", "multi_agent", "goals",
                       "browser_use", "computer_use", "view_image", "sleep_tool", "tool_suggest")
NO_NATIVE_TOOLS = [arg for feature in CODEX_TOOL_FEATURES for arg in ("--disable", feature)] + [
    "-c", "web_search=\"disabled\"", "-c", "agents.enabled=false"]
REQUEST_TIMEOUT = 60
START_CHECK = "check that `codex app-server` starts in a terminal"
NEXT_STEPS = {"modelNotFound": "set the provider's model to default or to a model your Codex account offers",
              "invalid_request_error": "check the provider's model and reasoning_effort",
              "unauthorized": "run `codex login`",
              "usageLimitExceeded": "wait until it resets, or pick another provider with /model",
              "rateLimitExceeded": "send the message again in a minute",
              "serverOverloaded": "OpenAI's servers are overloaded right now, send the message again in a minute"}


def executable(spec):
    command = spec.get("command")
    if command:
        return list(command) if isinstance(command, list) else [command]
    home = os.path.expanduser("~")
    for path in (shutil.which("codex"), home + "/.npm-global/bin/codex", home + "/.local/bin/codex"):
        if path and os.access(path, os.X_OK):
            return [path]
    raise RuntimeError("Codex is not installed: run `npm install -g @openai/codex`, then `codex login`")


def command_line(r):
    server = r.mcp_server()
    prefix = "mcp_servers." + server["name"] + "."
    flags = ["-c", prefix + "command=" + json.dumps(server["command"]),
             "-c", prefix + "args=" + json.dumps(server["args"]),
             "-c", prefix + "tool_timeout_sec=86400",
             "-c", prefix + "default_tools_approval_mode=\"approve\""]
    if r.spec.get("native_tools") is False:
        flags += NO_NATIVE_TOOLS
    return executable(r.spec) + flags + ["app-server"]


def policy(spec):
    if spec.get("native_tools") is False:
        return "never", "read-only"
    if spec.get("permissions") == "bone":
        return "untrusted", "workspace-write"
    return "never", "danger-full-access"


def user_input(text, images):
    return ([{"type": "image", "url": "data:image/png;base64," + data} for data in images]
            + [{"type": "text", "text": text, "text_elements": []}])


def thread_settings(spec):
    approval, sandbox = policy(spec)
    settings = {"cwd": spec.get("cwd") or None, "approvalPolicy": approval, "sandbox": sandbox}
    if spec.get("model") not in (None, "", "default"):
        settings["model"] = spec["model"]
    return settings


def is_native(item):
    return item.get("type") in TOOL_ITEMS and item.get("server") != BONE_SERVER


def shell_text(item):
    actions = [a.get("command") for a in item.get("commandActions") or [] if a.get("command")]
    return "; ".join(actions) or item.get("command") or ""


def summary(item):
    kind = item.get("type")
    if kind == "commandExecution":
        return "$ " + shell_text(item)
    if kind == "fileChange":
        return ", ".join(((c.get("kind") or {}).get("type") or "edit") + " " + os.path.basename(c.get("path") or "")
                         for c in item.get("changes") or []) or "edit"
    if kind == "webSearch":
        return "search " + (item.get("query") or "")
    if kind in ("mcpToolCall", "dynamicToolCall"):
        return (item.get("server") or item.get("namespace") or "tool") + "/" + (item.get("tool") or "")
    if kind == "imageView":
        return "view " + (item.get("path") or "")
    return kind


def call_input(item):
    kind = item.get("type")
    if kind == "commandExecution":
        return {"command": shell_text(item), "cwd": item.get("cwd")}
    if kind == "fileChange":
        return {"paths": [c.get("path") for c in item.get("changes") or []]}
    if kind in ("mcpToolCall", "dynamicToolCall"):
        return {"tool": item.get("tool"), "arguments": item.get("arguments")}
    return {k: v for k, v in item.items() if k not in ("id", "type", "status") and v is not None}


def blocks_text(blocks):
    parts = []
    for block in blocks or []:
        if isinstance(block, dict) and block.get("type") in ("text", "inputText", "input_text"):
            parts.append(block.get("text") or "")
        elif isinstance(block, dict) and block.get("type") in ("image", "inputImage"):
            parts.append("[image]")
    return "\n".join(parts)


def change_diff(change):
    diff = change.get("diff") or ""
    mark = {"add": "+", "delete": "-"}.get((change.get("kind") or {}).get("type"))
    if mark:
        diff = "".join(mark + line for line in diff.splitlines(True))
    return "--- " + (change.get("path") or "") + "\n" + diff


def output(item):
    kind = item.get("type")
    if kind == "commandExecution":
        text = item.get("aggregatedOutput") or ""
        if item.get("exitCode") not in (None, 0):
            text += "\n[exit code " + str(item["exitCode"]) + "]"
        return text
    if kind == "fileChange":
        return "\n".join(change_diff(c) for c in item.get("changes") or [])
    if kind == "mcpToolCall":
        if item.get("error"):
            return item["error"].get("message") or ""
        return blocks_text((item.get("result") or {}).get("content"))
    if kind == "dynamicToolCall":
        return blocks_text(item.get("contentItems"))
    return json.dumps(call_input(item), ensure_ascii=False)


def result_text(item):
    text = output(item)
    if item.get("status") in FAILED and not text.strip():
        return "[" + item["status"] + "]"
    return text


def error_text(error):
    message = (error or {}).get("message") or ""
    kind = (error or {}).get("codexErrorInfo")
    if isinstance(kind, dict) and kind:
        status = (next(iter(kind.values())) or {}).get("httpStatusCode") or 0
        kind = "rateLimitExceeded" if status == 429 else "serverOverloaded" if status >= 500 else None
    try:
        inner = json.loads(message)["error"]
        message, kind = inner["message"], inner.get("type")
    except (ValueError, TypeError, KeyError, AttributeError):
        pass
    step = NEXT_STEPS.get(kind) if isinstance(kind, str) else None
    return message.rstrip(".") + ": " + step if step else message


def listed_models(message):
    if message.get("id") != 2 or "method" in message:
        return None
    return ["default"] + [m["model"] for m in (message.get("result") or {}).get("data") or [] if not m.get("hidden")]


def model_query(version):
    lines = [{"jsonrpc": "2.0", "id": 1, "method": "initialize",
              "params": {"clientInfo": {"name": "bone", "title": "Bone", "version": version}, "capabilities": None}},
             {"jsonrpc": "2.0", "method": "initialized"},
             {"jsonrpc": "2.0", "id": 2, "method": "model/list", "params": {}}]
    return executable({}) + ["app-server"], dict(os.environ), lines, listed_models


def is_error(item):
    return item.get("status") in FAILED or bool(item.get("error")) or item.get("success") is False


class Codex:
    def __init__(self, r):
        self.r = r
        self.ids = itertools.count(1)
        self.write_lock = threading.Lock()
        self.messages = queue.Queue()
        self.stderr_tail = collections.deque(maxlen=20)
        self.items = {}
        self.pending = set()
        self.streamed = set()
        self.tail = ""
        self.thread_id = None
        self.turn_id = None
        self.turn = None
        self.queued = []
        self.steerable = True
        self.last_error = None
        self.closed = False
        self.rollout = None
        self.rollout_at = 0
        self.execs = {}
        command = command_line(r)
        try:
            self.proc = subprocess.Popen(command, cwd=r.spec.get("cwd") or None, env=r.child_env(),
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                         text=True, encoding="utf-8", errors="replace", bufsize=1, start_new_session=True)
        except OSError as e:
            raise RuntimeError("Could not start Codex (" + command[0] + "): " + (e.strerror or str(e))
                               + ": set the provider's command to the Codex CLI")
        threading.Thread(target=self.read_stdout, daemon=True).start()
        threading.Thread(target=self.read_stderr, daemon=True).start()

    def read_stdout(self):
        for line in self.proc.stdout:
            try:
                message = json.loads(line)
            except ValueError:
                continue
            if isinstance(message, dict):
                self.messages.put(message)
        self.messages.put(None)

    def read_stderr(self):
        for line in self.proc.stderr:
            if line.strip():
                self.stderr_tail.append(line.rstrip())

    def write(self, message):
        with self.write_lock:
            if self.closed:
                return
            try:
                self.r.write_line(self.proc.stdin, message)
            except OSError as e:
                raise RuntimeError("Codex app-server stopped reading its input (" + (e.strerror or str(e)) + "): "
                                   + START_CHECK)

    def respond(self, request_id, result):
        self.write({"jsonrpc": "2.0", "id": request_id, "result": result})

    def next_message(self, timeout=None):
        try:
            message = self.messages.get(timeout=timeout)
        except queue.Empty:
            return {}
        if message is None:
            code = self.proc.wait()
            log = " | ".join(self.stderr_tail)
            how = "was killed by signal " + str(-code) if code < 0 else "stopped with exit code " + str(code)
            raise RuntimeError("Codex app-server " + how + (" (" + log + ")" if log else "") + ": " + START_CHECK)
        return message

    def request(self, method, params):
        request_id = next(self.ids)
        self.write({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params})
        deadline = time.monotonic() + REQUEST_TIMEOUT
        while time.monotonic() < deadline:
            message = self.next_message(STEER_POLL)
            if message.get("id") == request_id and "method" not in message:
                if "error" in message:
                    raise RuntimeError("Codex " + method + ": " + str(message["error"].get("message") or message["error"]))
                return message.get("result") or {}
            self.dispatch(message)
        raise RuntimeError("Codex did not answer " + method + " within " + str(REQUEST_TIMEOUT) + " s: " + START_CHECK)

    def dispatch(self, message):
        method = message.get("method")
        if not method:
            return
        params = message.get("params") or {}
        if "id" in message:
            threading.Thread(target=self.on_request, args=(message["id"], method, params), daemon=True).start()
        elif params.get("threadId") in (None, self.thread_id):
            self.on_notification(method, params)

    def on_request(self, request_id, method, params):
        if method in APPROVALS:
            self.respond(request_id, {"decision": "accept" if self.approve(method, params) else "decline"})
        elif method == "mcpServer/elicitation/request":
            action = "accept" if params.get("serverName") == BONE_SERVER else "decline"
            self.respond(request_id, {"action": action, "content": None, "_meta": None})
        else:
            self.write({"jsonrpc": "2.0", "id": request_id,
                        "error": {"code": -32601, "message": "Bone does not support " + method}})

    def approve(self, method, params):
        item = self.items.get(params.get("itemId")) or {"type": APPROVALS[method], "command": params.get("command"),
                                                          "commandActions": params.get("commandActions"),
                                                          "cwd": params.get("cwd")}
        return self.r.approve(params.get("itemId"), item["type"], summary(item), call_input(item))[0]

    def on_notification(self, method, params):
        if method == "item/started":
            self.item_started(params.get("item") or {})
        elif method == "item/completed":
            self.item_completed(params.get("item") or {})
        elif method == "item/agentMessage/delta":
            self.streamed.add(params.get("itemId"))
            self.say(params.get("delta"))
        elif method == "item/reasoning/summaryTextDelta":
            self.r.reasoning(params.get("delta"))
        elif method == "item/reasoning/summaryPartAdded" and params.get("summaryIndex"):
            self.r.reasoning("\n\n")
        elif method == "thread/tokenUsage/updated" and params.get("turnId") == self.turn_id:
            last = (params.get("tokenUsage") or {}).get("last") or {}
            self.r.usage(last.get("inputTokens"), last.get("outputTokens"), last.get("cachedInputTokens"))
        elif method == "error" and not params.get("willRetry"):
            self.last_error = error_text(params.get("error"))
        elif method == "turn/completed":
            self.turn = params.get("turn") or {}

    def say(self, text):
        if not text:
            return
        self.r.text(text)
        self.tail = text

    def item_started(self, item):
        if item.get("type") == "agentMessage" and self.tail and not self.tail.endswith("\n"):
            self.say("\n\n")
        if item.get("type") in TOOL_ITEMS:
            self.tail = ""
        if not is_native(item) or item.get("id") in self.items:
            return
        self.items[item["id"]] = item
        self.pending.add(item["id"])
        self.r.native_call(item["id"], item["type"], summary(item), call_input(item))

    def item_completed(self, item):
        if item.get("type") == "agentMessage" and item.get("id") not in self.streamed:
            self.say(item.get("text"))
        if not is_native(item):
            return
        if item.get("id") not in self.items:
            self.item_started(item)
        if item["id"] not in self.pending:
            return
        self.pending.discard(item["id"])
        self.r.native_result(item["id"], result_text(item), is_error(item))
        if not self.pending:
            self.r.step()

    def initialize(self):
        self.request("initialize", {"clientInfo": {"name": "bone", "title": "Bone", "version": self.r.version},
                                    "capabilities": None})
        self.write({"jsonrpc": "2.0", "method": "initialized"})
        account = self.request("account/read", {})
        if not account.get("account") and account.get("requiresOpenaiAuth"):
            raise RuntimeError("Codex is not logged in: run `codex login`")

    def open_thread(self):
        spec = self.r.spec
        settings = thread_settings(spec)
        if spec.get("resume"):
            result = self.request("thread/resume", dict(settings, threadId=spec["resume"], excludeTurns=True))
        else:
            key = "developerInstructions" if spec.get("native_tools") is not False else "baseInstructions"
            result = self.request("thread/start", dict(settings, **{key: spec.get("system") or None}))
        self.thread_id = result["thread"]["id"]
        if spec.get("native_tools") is False:
            self.rollout = result["thread"].get("path")
        return self.thread_id

    def read_rollout(self):
        if not self.rollout:
            return
        try:
            with open(self.rollout, "rb") as f:
                f.seek(self.rollout_at)
                data = f.read()
        except OSError:
            return
        data = data[:data.rfind(b"\n") + 1]
        self.rollout_at += len(data)
        for line in data.splitlines():
            try:
                payload = json.loads(line).get("payload")
            except (ValueError, AttributeError):
                continue
            if not isinstance(payload, dict):
                continue
            call_id, kind = payload.get("call_id"), payload.get("type")
            if kind == "custom_tool_call" and payload.get("name") == "exec":
                self.execs[call_id] = payload.get("input") or ""
            elif kind == "custom_tool_call_output" and call_id in self.execs:
                code, said = self.execs.pop(call_id), payload.get("output")
                text = said if isinstance(said, str) else blocks_text(said)
                if text.startswith("Script failed"):
                    self.r.native_call(call_id, "exec", code, {"code": code})
                    self.r.native_result(call_id, text, True)
                    if not self.pending:
                        self.r.step()

    def steer(self):
        self.queued += self.r.steers()
        if not self.queued or not self.steerable or self.turn is not None:
            return
        text, images = "\n\n".join(self.queued), self.r.take_images()
        try:
            self.request("turn/steer", {"threadId": self.thread_id, "expectedTurnId": self.turn_id,
                                        "input": user_input(text, images)})
            self.queued = []
        except RuntimeError:
            self.r.images = images + self.r.images
            self.steerable = False

    def run_turn(self, text):
        self.turn, self.last_error = None, None
        self.queued, self.steerable = [], True
        params = {"threadId": self.thread_id, "input": user_input(text, self.r.take_images()), "summary": "auto"}
        if self.r.spec.get("effort"):
            params["effort"] = self.r.spec["effort"]
        try:
            self.rollout_at = os.path.getsize(self.rollout or "")
        except OSError:
            self.rollout_at = 0
        self.turn_id = self.request("turn/start", params)["turn"]["id"]
        while self.turn is None:
            self.dispatch(self.next_message(STEER_POLL))
            self.read_rollout()
            self.steer()
        self.read_rollout()
        self.check_turn()

    def check_turn(self):
        status = self.turn.get("status")
        if status == "failed":
            message = error_text(self.turn.get("error")) or self.last_error or "the turn failed"
            raise RuntimeError("Codex: " + message)
        if status == "interrupted":
            raise RuntimeError("Codex: the turn was interrupted")

    def close(self):
        with self.write_lock:
            self.closed = True
            try:
                self.proc.stdin.close()
            except OSError:
                pass


def run(r):
    codex = Codex(r)
    try:
        codex.initialize()
        r.session(codex.open_thread())
        prompt = r.spec.get("prompt") or ""
        while prompt is not None:
            codex.run_turn(prompt)
            more = codex.queued + r.steers()
            if not more:
                codex.tail = ""
            prompt = "\n\n".join(more) if more else r.next_prompt()
    finally:
        r.stop_child(codex.proc, codex.close)
