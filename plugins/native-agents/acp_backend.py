import difflib
import json
import os
import re
import subprocess
import threading

import host
from claude_backend import auth_overrides
from codex_backend import CODEX_TOOL_FEATURES

PROTOCOL_VERSION = 1
CLIENT_INFO = {"name": "bone", "title": "Bone"}
CLIENT_CAPABILITIES = {"fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False}
AGENT_ENV = {"DISABLE_AUTOUPDATER": "1", "MCP_TOOL_TIMEOUT": "86400000", "MCP_TIMEOUT": "60000",
             "ENABLE_TOOL_SEARCH": "false", "MAX_MCP_OUTPUT_TOKENS": "100000"}
LOGIN_COMMANDS = (("claude", "claude auth login"), ("codex", "codex login"))
AUTH_REQUIRED = -32000
METHOD_NOT_FOUND = -32601
BONE_TOOL_TITLE = re.compile(r"^(mcp__bone__|Tool: bone/)")
ALLOW_KINDS = ("allow_always", "allow_once")
ALLOW_ONCE_KINDS = ("allow_once", "allow_always")
REJECT_KINDS = ("reject_once", "reject_always")
PERMISSION_MODES = {"bone": ("read-only", "default"), "full": ("bypassPermissions", "agent-full-access")}
FINISHED = ("completed", "failed")
STARTED = ("in_progress",) + FINISHED
MERGED_FIELDS = ("title", "kind", "rawInput", "content", "rawOutput", "locations")
REMINDER = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
FENCED = re.compile(r"\A(`{3,})[\w-]*\n((?:(?!\n\1)[\s\S])*)\n\1\Z")
SYSTEM_BLOCK = "<bone_system_instructions>\n{}\n</bone_system_instructions>"
LOST_NOTE = ("Note from Bone: the earlier part of this conversation could not be restored in this agent session, "
             "so you do not have it. Ask the user if you need it.")
STDERR_TAIL = 600
STOP_GRACE = 3
START_TIMEOUT = 120


def error_detail(data):
    if isinstance(data, dict) and isinstance(data.get("message"), str):
        data = data["message"]
    if isinstance(data, str):
        inner = parse(data)
        nested = (inner or {}).get("error")
        return nested.get("message") or data if isinstance(nested, dict) else data
    return "" if data in (None, {}, []) else json.dumps(data)


class RpcError(Exception):
    def __init__(self, error):
        detail = error_detail(error.get("data"))
        super().__init__((error.get("message") or "agent error") + (": " + detail if detail else ""))
        self.code = error.get("code")


def parse(line):
    try:
        message = json.loads(line)
    except ValueError:
        return None
    return message if isinstance(message, dict) else None


def command_text(command):
    return command if isinstance(command, str) else " ".join(command)


def tail(path):
    try:
        with open(path, errors="replace") as f:
            text = f.read()
    except OSError:
        return ""
    text = re.sub(r"\x1b\[[0-9;]*m", "", text).strip()
    return text[-STDERR_TAIL:]


class Connection:
    def __init__(self, command, cwd, env, log_path, write_line, on_request, on_notification):
        self.log_path = log_path
        self.write_line = write_line
        with open(log_path, "w") as log:
            shell = isinstance(command, str)
            self.process = host.spawn(command if shell else host.resolve(command), shell=shell, cwd=cwd, env=env,
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, encoding="utf-8",
                                      errors="replace", bufsize=1)
        self.on_request = on_request
        self.on_notification = on_notification
        self.lock = threading.Lock()
        self.waiting = {}
        self.next_id = 0
        self.exit_message = None
        threading.Thread(target=self.read_loop, daemon=True).start()

    def send(self, message):
        with self.lock:
            self.write(message)

    def write(self, message):
        try:
            self.write_line(self.process.stdin, message)
        except (OSError, ValueError) as error:
            self.fail("Bone could not write to the ACP agent (%s): it stopped reading its input; see agent.log in "
                      "the run folder" % error)

    def fail(self, message):
        self.exit_message = message
        for waiter in self.waiting.values():
            waiter["reply"] = None
            waiter["event"].set()
        self.waiting.clear()

    def request(self, method, params, timeout=None):
        waiter = {"event": threading.Event()}
        with self.lock:
            if self.exit_message:
                raise RuntimeError(self.exit_message)
            self.next_id += 1
            self.waiting[self.next_id] = waiter
            self.write({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
        if not waiter["event"].wait(timeout):
            raise RuntimeError("The ACP agent did not answer %s within %d s: check that the command starts an ACP agent"
                               % (method, timeout))
        reply = waiter["reply"]
        if reply is None:
            raise RuntimeError(self.exit_message)
        if "error" in reply:
            raise RpcError(reply["error"] or {})
        return reply.get("result") or {}

    def read_loop(self):
        for line in self.process.stdout:
            message = parse(line)
            if message is not None:
                self.dispatch(message)
        self.fail_waiting()

    def dispatch(self, message):
        method = message.get("method")
        if method and "id" in message:
            threading.Thread(target=self.answer, args=(message,), daemon=True).start()
        elif method:
            self.on_notification(method, message.get("params") or {})
        else:
            self.resolve(message)

    def answer(self, message):
        try:
            reply = {"result": self.on_request(message["method"], message.get("params") or {})}
        except RpcError as error:
            reply = {"error": {"code": error.code, "message": str(error)}}
        except Exception as error:
            reply = {"error": {"code": -32603, "message": str(error) or type(error).__name__}}
        self.send({"jsonrpc": "2.0", "id": message["id"], **reply})

    def resolve(self, message):
        with self.lock:
            waiter = self.waiting.pop(message.get("id"), None)
        if waiter:
            waiter["reply"] = message
            waiter["event"].set()

    def fail_waiting(self):
        try:
            code = self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            code = None
        detail = tail(self.log_path)
        with self.lock:
            self.fail("The ACP agent stopped (exit %s)%s" % (code, ": " + detail if detail else ""))

    def cancel(self, session_id):
        with self.lock:
            waiters = list(self.waiting.values())
        if waiters:
            self.send({"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": session_id}})
        for waiter in waiters:
            waiter["event"].wait(STOP_GRACE)

    def close(self):
        with self.lock:
            try:
                self.process.stdin.close()
            except OSError:
                pass


def text_of(block):
    if not isinstance(block, dict):
        return ""
    if block.get("type") == "text":
        return block.get("text") or ""
    if block.get("type") == "resource_link":
        return block.get("uri") or ""
    if block.get("type") == "resource":
        return (block.get("resource") or {}).get("text") or ""
    return "[" + str(block.get("type")) + "]"


def diff_text(block):
    path = block.get("path") or ""
    old = block.get("oldText")
    lines = difflib.unified_diff((old or "").splitlines(), (block.get("newText") or "").splitlines(),
                                 "/dev/null" if old is None else path, path, lineterm="")
    return "\n".join(line for line in lines if not line.startswith("@@"))


def content_text(block):
    kind = block.get("type") if isinstance(block, dict) else None
    if kind == "content":
        return text_of(block.get("content"))
    if kind == "diff":
        return diff_text(block)
    return ""


def raw_output_text(raw):
    if raw in (None, "", [], {}):
        return ""
    if isinstance(raw, str):
        return raw
    if isinstance(raw, list) and all(isinstance(block, dict) for block in raw):
        return "\n".join(text_of(block) for block in raw)
    return json.dumps(raw, ensure_ascii=False)


def tool_output(call):
    parts = [content_text(block) for block in call["content"] or []] + [call["terminal"]]
    text = "\n".join(filter(None, parts)).strip() or raw_output_text(call["rawOutput"])
    text = FENCED.sub(r"\2", text).rstrip()
    text = REMINDER.sub("", text).rstrip().lstrip("\n") or text
    if call["exit_code"]:
        text += "\n[exit code " + str(call["exit_code"]) + "]"
    return text


def track_terminal(call, meta):
    for key in ("terminal_output_delta", "terminal_output"):
        if isinstance(meta.get(key), dict):
            call["terminal"] += meta[key].get("data") or ""
    if isinstance(meta.get("terminal_exit"), dict):
        call["exit_code"] = meta["terminal_exit"].get("exit_code")


def tool_name(call):
    kind = call["kind"]
    return kind if kind and kind != "other" else call["title"] or kind or "tool"


def tool_input(call):
    return call["rawInput"] or ({"locations": call["locations"]} if call["locations"] else {})


def is_bone_tool(call):
    raw = call["rawInput"] if isinstance(call["rawInput"], dict) else {}
    action = raw.get("action") if isinstance(raw.get("action"), dict) else {}
    return bool(BONE_TOOL_TITLE.match(call["title"] or "")) or "bone" in (raw.get("server"), action.get("server"))


def new_call():
    return {"title": "", "kind": "", "rawInput": None, "content": [], "rawOutput": None, "locations": None,
            "terminal": "", "exit_code": None, "bone": False, "announced": False, "done": False}


def plan_update(call_id, entries):
    text = "\n".join("[%s] %s" % (entry.get("status"), entry.get("content")) for entry in entries)
    return {"toolCallId": call_id, "kind": "plan", "title": "Plan", "rawInput": {"entries": entries},
            "status": "completed", "content": [{"type": "content", "content": {"type": "text", "text": text}}]}


def permission_result(options, kinds):
    for kind in kinds:
        for option in options:
            if option.get("kind") == kind:
                return {"outcome": {"outcome": "selected", "optionId": option["optionId"]}}
    return {"outcome": {"outcome": "cancelled"}}


def login_hint(command):
    text = command_text(command)
    return next((hint for agent, hint in LOGIN_COMMANDS if agent in text), None)


def option_choice(wanted, choices):
    lowered = {choice.lower(): choice for choice in choices}
    if wanted.lower() in lowered:
        return lowered[wanted.lower()]
    tokens = re.split(r"[^a-z0-9.]+", wanted.lower())
    return next((choice for key, choice in lowered.items() if key in tokens), None)


def config_option(session, category):
    return next((o for o in session.get("configOptions") or [] if o.get("category") == category), None)


def permission_mode(spec, option):
    values = [o.get("value") for o in option.get("options") or []]
    modes = PERMISSION_MODES["bone" if spec.get("permissions") == "bone" or not native_tools(spec) else "full"]
    return next((mode for mode in modes if mode in values), None)


def native_tools(spec):
    return spec.get("native_tools") is not False


def agent_env(spec, env):
    if native_tools(spec):
        return env
    config = parse(env.get("CODEX_CONFIG") or "") or {}
    features = {**(config.get("features") or {}), **dict.fromkeys(CODEX_TOOL_FEATURES, False)}
    agents = {**(config.get("agents") or {}), "enabled": False}
    return {**env, "CODEX_CONFIG": json.dumps({**config, "web_search": "disabled", "features": features,
                                                "agents": agents})}


def takes_system_prompt(capabilities):
    return ("systemPrompt" in (capabilities.get("sessionCapabilities") or {})
            or "claudeCode" in (capabilities.get("_meta") or {}))


def first_prompt(spec, loaded, system_set):
    parts = []
    if not loaded and not system_set and spec.get("system"):
        parts.append(SYSTEM_BLOCK.format(spec["system"]))
    if not loaded and spec.get("resume"):
        parts.append(LOST_NOTE)
    parts.append(spec.get("prompt") or "")
    return "\n\n".join(parts)


class Client:
    def __init__(self, run):
        self.run = run
        self.spec = run.spec
        self.connection = None
        self.capabilities = {}
        self.session_id = None
        self.calls = {}
        self.calls_lock = threading.Lock()
        self.loading = False
        self.prompts = 0
        self.message = None
        self.refusals = []

    def start(self):
        command = self.spec.get("command")
        if not command:
            raise RuntimeError("No ACP agent command: set `command` in the provider entry, "
                               "e.g. { 'npx', '-y', '@zed-industries/claude-agent-acp' }")
        env = agent_env(self.spec, {**AGENT_ENV, **self.run.child_env(drop=auth_overrides({}, self.spec.get("env")))})
        try:
            self.connection = Connection(command, self.spec.get("cwd") or None, env,
                                         os.path.join(self.run.dir, "agent.log"), self.run.write_line,
                                         self.handle_request, self.handle_notification)
        except OSError as error:
            raise RuntimeError("Could not start the ACP agent `%s`: %s" % (command_text(command), error)) from error
        result = self.call("initialize", {"protocolVersion": PROTOCOL_VERSION,
                                          "clientCapabilities": CLIENT_CAPABILITIES, "clientInfo": {**CLIENT_INFO, "version": self.run.version}},
                           START_TIMEOUT)
        self.capabilities = result.get("agentCapabilities") or {}

    def stop(self):
        if self.connection:
            if self.session_id:
                self.connection.cancel(self.session_id)
            self.run.stop_child(self.connection.process, self.connection.close)

    def call(self, method, params, timeout=None):
        try:
            return self.connection.request(method, params, timeout)
        except RpcError as error:
            if error.code == AUTH_REQUIRED:
                hint = login_hint(self.spec["command"])
                raise RuntimeError("The ACP agent is not logged in (%s): %s" % (
                    error, "run `" + hint + "`" if hint else "log in with the agent's own CLI")) from error
            raise RuntimeError("The ACP agent failed on %s: %s" % (method, error)) from error

    def session_params(self):
        params = {"cwd": self.spec.get("cwd") or os.getcwd(), "mcpServers": [{**self.run.mcp_server(), "env": []}]}
        meta = {} if native_tools(self.spec) else {"claudeCode": {"options": {"tools": [], "strictMcpConfig": True}}}
        system = self.spec.get("system")
        if system:
            meta["systemPrompt"] = {"append": system} if native_tools(self.spec) else system
            if "systemPrompt" in (self.capabilities.get("sessionCapabilities") or {}):
                params["systemPrompt"] = {"mode": "append", "content": [{"type": "text", "text": system}]}
        if meta:
            params["_meta"] = meta
        return params

    def set_session(self, session_id):
        self.session_id = session_id
        self.run.session(session_id)

    def open_session(self):
        resume = self.spec.get("resume")
        if resume and self.capabilities.get("loadSession") and self.load_session(resume):
            return True
        self.new_session()
        return False

    def new_session(self):
        result = self.call("session/new", self.session_params())
        self.set_session(result["sessionId"])
        self.configure(result)

    def load_session(self, session_id):
        self.loading = True
        try:
            result = self.connection.request("session/load", {"sessionId": session_id, **self.session_params()})
        except RpcError:
            return False
        finally:
            self.loading = False
        self.set_session(session_id)
        self.configure(result)
        return True

    def configure(self, session):
        self.select_model(session)
        effort = config_option(session, "thought_level")
        if effort and self.spec.get("effort"):
            self.select_option(effort, self.spec["effort"])
        option = config_option(session, "mode")
        wanted = option and (self.spec.get("mode") or permission_mode(self.spec, option))
        if wanted:
            self.select_option(option, wanted)

    def select_model(self, session):
        wanted = self.spec.get("model")
        if not wanted or wanted == "default":
            return
        option = config_option(session, "model")
        if option:
            choice = self.select_option(option, wanted)
        elif session.get("models"):
            choice = self.select_listed_model(session["models"], wanted)
        else:
            return
        if not choice:
            raise RuntimeError("The ACP agent has no model `%s`: set the provider's model to one the agent offers, "
                               "or to default" % wanted)

    def select_option(self, option, wanted):
        choice = option_choice(wanted, [o.get("value") for o in option.get("options") or [] if o.get("value")])
        if choice and choice != option.get("currentValue"):
            self.call("session/set_config_option",
                      {"sessionId": self.session_id, "configId": option["id"], "value": choice})
        return choice

    def select_listed_model(self, models, wanted):
        choice = option_choice(wanted, [m.get("modelId") for m in models.get("availableModels") or [] if m.get("modelId")])
        if choice and choice != models.get("currentModelId"):
            self.call("session/set_model", {"sessionId": self.session_id, "modelId": choice})
        return choice

    def prompt(self, text):
        self.prompts += 1
        images = self.run.take_images()
        if not (self.capabilities.get("promptCapabilities") or {}).get("image"):
            text += "\n\n(%d attached image(s) left out: this agent does not take images)" % len(images) if images else ""
            images = []
        result = self.call("session/prompt", {"sessionId": self.session_id, "prompt": [
            {"type": "image", "mimeType": "image/png", "data": data} for data in images] + [{"type": "text", "text": text}]})
        self.report_usage(result.get("usage"))
        if result.get("stopReason") == "refusal":
            raise RuntimeError("The ACP agent refused this request")

    def report_usage(self, usage):
        if usage:
            cached = usage.get("cachedReadTokens") or 0
            self.run.usage((usage.get("inputTokens") or 0) + cached + (usage.get("cachedWriteTokens") or 0),
                           usage.get("outputTokens"), cached)

    def prompt_until_idle(self, text):
        self.message = None
        while text:
            self.prompt(text)
            text = "\n\n".join(self.refusals + self.run.steers())
            self.refusals = []

    def handle_request(self, method, params):
        if method == "session/request_permission":
            return self.decide_permission(params)
        raise RpcError({"code": METHOD_NOT_FOUND, "message": "Bone does not offer " + method})

    def decide_permission(self, params):
        update = params.get("toolCall") or {}
        call_id = update.get("toolCallId")
        options = params.get("options") or []
        with self.calls_lock:
            call = self.track(update)
            if not call["bone"]:
                self.announce(call_id, call)
        if call["bone"]:
            return permission_result(options, ALLOW_KINDS)
        if not native_tools(self.spec):
            return permission_result(options, REJECT_KINDS)
        allow, message = self.run.approve(call_id, tool_name(call), call["title"], tool_input(call))
        if not allow:
            self.refusals.append(message)
        return permission_result(options, ALLOW_ONCE_KINDS if allow else REJECT_KINDS)

    def handle_notification(self, method, params):
        if method == "session/update" and not self.loading:
            self.handle_update(params.get("update") or {})

    def handle_update(self, update):
        kind = update.get("sessionUpdate")
        if kind == "agent_message_chunk":
            message = (self.prompts, update.get("messageId"))
            if self.message not in (None, message):
                self.run.text("\n\n")
            self.message = message
            self.run.text(text_of(update.get("content")))
        elif kind == "agent_thought_chunk":
            self.run.reasoning(text_of(update.get("content")))
        elif kind in ("tool_call", "tool_call_update"):
            self.message = None
            with self.calls_lock:
                self.on_tool_update(update)
        elif kind == "plan":
            self.message = None
            with self.calls_lock:
                self.on_tool_update(plan_update("plan-%d" % len(self.calls), update.get("entries") or []))

    def track(self, update):
        call = self.calls.setdefault(update.get("toolCallId"), new_call())
        for key in MERGED_FIELDS:
            if update.get(key) is not None:
                call[key] = update[key]
        track_terminal(call, update.get("_meta") or {})
        call["bone"] = call["bone"] or is_bone_tool(call)
        return call

    def on_tool_update(self, update):
        call_id = update.get("toolCallId")
        call = self.track(update)
        status = update.get("status")
        if call["bone"]:
            return
        if call["rawInput"] or status in STARTED:
            self.announce(call_id, call)
        if status in FINISHED and not call["done"]:
            self.finish(call_id, call, status == "failed")

    def announce(self, call_id, call):
        if not call["announced"]:
            call["announced"] = True
            self.run.native_call(call_id, tool_name(call), call["title"] or tool_name(call), tool_input(call))

    def finish(self, call_id, call, failed):
        call["done"] = True
        self.run.native_result(call_id, tool_output(call), failed)
        if all(c["done"] for c in self.calls.values() if c["announced"]):
            self.run.step()


def run(r):
    client = Client(r)
    r.on_stop = client.stop
    try:
        client.start()
        loaded = client.open_session()
        text = first_prompt(r.spec, loaded, takes_system_prompt(client.capabilities))
        while text is not None:
            client.prompt_until_idle(text)
            text = r.next_prompt()
    finally:
        client.stop()
