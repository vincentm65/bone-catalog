import json
import os
import shutil
import subprocess
import threading
import time

PARENT_SESSION = ("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT")
API_KEYS = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")
ROUTING = ("ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY")
BONE_PREFIX = "mcp__bone__"
DETAIL_KEYS = ("command", "file_path", "notebook_path", "path", "pattern", "url", "query", "description", "prompt")


def executable(spec):
    command = spec.get("command")
    if command:
        argv = [command] if isinstance(command, str) else list(command)
        if shutil.which(argv[0]):
            return argv
        raise RuntimeError("Claude Code was not found at " + argv[0] + ": fix the provider's command or executable")
    home = os.path.expanduser("~")
    for path in (shutil.which("claude"), home + "/.local/bin/claude", home + "/.npm-global/bin/claude",
                 home + "/.claude/local/claude"):
        if path and os.access(path, os.X_OK):
            return [path]
    raise RuntimeError("Claude Code is not installed: install it, then run `claude auth login`")


def auth_overrides(spec, extra_env):
    env = {**os.environ, **(extra_env or {})}
    if any(env.get(name) for name in ROUTING) or not any(env.get(name) for name in API_KEYS):
        return PARENT_SESSION
    try:
        status = subprocess.run(executable(spec) + ["auth", "status"], capture_output=True, text=True, timeout=15,
                                env={k: v for k, v in env.items() if k not in API_KEYS + PARENT_SESSION})
        subscribed = json.loads(status.stdout).get("authMethod") == "claude.ai"
    except (OSError, RuntimeError, ValueError, AttributeError, subprocess.SubprocessError):
        subscribed = False
    return PARENT_SESSION + API_KEYS if subscribed else PARENT_SESSION


def listed_models(event):
    if event.get("type") != "control_response":
        return None
    found = []
    for model in ((event.get("response") or {}).get("response") or {}).get("models") or []:
        name = model.get("resolvedModel") or model.get("value")
        if name and not model.get("overflow") and name not in found:
            found.append(name)
    return found


def model_query(version):
    env = {k: v for k, v in os.environ.items() if k not in auth_overrides({}, None)}
    argv = executable({}) + ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]
    return argv, env, [{"type": "control_request", "request_id": "models", "request": {"subtype": "initialize"}}], listed_models


def summary(tool, arguments):
    if isinstance(arguments, dict):
        for key in DETAIL_KEYS:
            if isinstance(arguments.get(key), str) and arguments[key]:
                return tool + ": " + arguments[key]
    return tool


def result_text(content):
    if isinstance(content, str):
        return content
    parts = []
    for block in content or []:
        if isinstance(block, dict) and block.get("type") == "text":
            parts.append(block.get("text") or "")
        elif isinstance(block, dict) and block.get("type") == "image":
            parts.append("[image]")
    return "\n".join(parts)


def command_line(r):
    spec = r.spec
    mcp_path = os.path.join(r.dir, "mcp.json")
    server = r.mcp_server()
    with open(mcp_path, "w") as f:
        json.dump({"mcpServers": {"bone": {"command": server["command"], "args": server["args"]}}}, f)
    argv = executable(spec) + ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
            "--verbose", "--include-partial-messages", "--replay-user-messages", "--mcp-config", mcp_path,
            "--allowedTools", "mcp__bone", "--permission-prompt-tool", "stdio"]
    if spec.get("native_tools") is False:
        argv += ["--tools", "", "--strict-mcp-config"]
    if spec.get("permissions") != "bone":
        argv += ["--dangerously-skip-permissions"]
    if spec.get("model") and spec["model"] != "default":
        argv += ["--model", spec["model"]]
    if spec.get("effort"):
        argv += ["--effort", spec["effort"]]
    if spec.get("system"):
        system_path = os.path.join(r.dir, "system.md")
        with open(system_path, "w") as f:
            f.write(spec["system"])
        argv += ["--append-system-prompt-file" if spec.get("native_tools") is not False else "--system-prompt-file",
                 system_path]
    if spec.get("resume"):
        argv += ["--resume", spec["resume"]]
    return argv


class Claude:
    def __init__(self, r):
        self.r = r
        env = r.child_env(drop=auth_overrides(r.spec, r.spec.get("env")))
        env.update({"DISABLE_AUTOUPDATER": "1", "MCP_TOOL_TIMEOUT": "86400000", "MCP_TIMEOUT": "60000",
                    "ENABLE_TOOL_SEARCH": "false"})
        self.stderr_path = os.path.join(r.dir, "claude.stderr")
        with open(self.stderr_path, "w") as stderr:
            self.proc = subprocess.Popen(command_line(r), cwd=r.spec.get("cwd") or None, env=env,
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr, text=True,
                                         bufsize=1, start_new_session=True)
        self.write_lock = threading.RLock()
        self.pending = set()
        self.sent = 0
        self.consumed = 0
        self.failure = None
        self.closed = False
        self.texted = False
        self.gap = False
        self.idle_at = None

    def write(self, message):
        with self.write_lock:
            if self.closed:
                return
            try:
                self.r.write_line(self.proc.stdin, message)
            except OSError as e:
                raise RuntimeError("Claude Code stopped reading its input (" + (e.strerror or str(e)) + "): run `claude`"
                                   " in a terminal to check that it works and is logged in")

    def prompt(self, text):
        self.sent += 1
        self.idle_at = None
        images = [{"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": data}}
                  for data in self.r.take_images()]
        self.write({"type": "user", "message": {"role": "user", "content": images + [{"type": "text", "text": text}]}})

    def close(self):
        with self.write_lock:
            if not self.closed:
                self.closed = True
                self.proc.stdin.close()

    def interrupt(self):
        self.write({"type": "control_request", "request_id": "interrupt", "request": {"subtype": "interrupt"}})
        self.close()

    def on_stream(self, event):
        kind, delta = event.get("type"), event.get("delta") or {}
        if kind == "message_start":
            self.gap = self.texted
        elif kind == "message_delta":
            usage = event.get("usage") or {}
            self.r.usage((usage.get("input_tokens") or 0) + (usage.get("cache_read_input_tokens") or 0)
                         + (usage.get("cache_creation_input_tokens") or 0), usage.get("output_tokens"),
                         usage.get("cache_read_input_tokens"))
        elif kind != "content_block_delta":
            return
        elif delta.get("type") == "text_delta" and delta.get("text"):
            self.r.text(("\n\n" if self.gap else "") + delta["text"])
            self.texted, self.gap = True, False
        elif delta.get("type") == "thinking_delta":
            self.r.reasoning(delta.get("thinking"))

    def on_assistant(self, message):
        for block in message.get("content") or []:
            if block.get("type") != "tool_use":
                continue
            if block.get("name", "").startswith(BONE_PREFIX):
                continue
            self.pending.add(block.get("id"))
            self.r.native_call(block.get("id"), block.get("name"), summary(block.get("name"), block.get("input")),
                               block.get("input") or {})

    def on_user(self, message):
        content = message.get("content")
        if not isinstance(content, list):
            return
        for block in content:
            call_id = block.get("tool_use_id")
            if block.get("type") != "tool_result" or call_id not in self.pending:
                continue
            self.pending.discard(call_id)
            self.r.native_result(call_id, result_text(block.get("content")), block.get("is_error"))
            if not self.pending:
                self.texted = False
                self.r.step()

    def on_control(self, event):
        request = event.get("request") or {}
        response = {}
        if request.get("subtype") == "hook_callback":
            response = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask"}}
        elif request.get("subtype") == "can_use_tool":
            tool, arguments = request.get("tool_name") or "", request.get("input") or {}
            allow, message = True, ""
            if not tool.startswith(BONE_PREFIX):
                allow, message = self.r.approve(request.get("tool_use_id"), tool, summary(tool, arguments), arguments)
            response = {"behavior": "allow", "updatedInput": arguments} if allow else \
                {"behavior": "deny", "message": message}
        self.write({"type": "control_response", "response": {"subtype": "success",
                    "request_id": event.get("request_id"), "response": response}})

    def on_result(self, event):
        if event.get("is_error") or event.get("subtype") not in (None, "success"):
            self.failure = str(event.get("result") or event.get("subtype") or "Claude Code failed")
            status = event.get("api_error_status")
            if status == 404:
                self.failure = ("the model " + str(self.r.spec.get("model")) + " does not exist or this account cannot use it;"
                                " pick another with /model or set the provider's model in core.lua")
            elif status == 429:
                said = "the usage or rate limit is reached" if self.failure.startswith("API Error") else self.failure.rstrip(".")
                self.failure = said + ": wait until it resets, or pick another provider with /model"
            elif status in (500, 502, 503, 529):
                self.failure = "Anthropic's servers are overloaded right now: send the message again in a minute"
        with self.write_lock:
            self.send_steers()
            if self.consumed < self.sent:
                return
            if self.failure:
                self.close()
            else:
                self.texted = False
                self.idle_at = time.monotonic()
                self.r.emit({"t": "done"})

    def handle(self, event):
        kind = event.get("type")
        if kind == "system" and event.get("subtype") == "init" and event.get("session_id"):
            self.r.session(event["session_id"])
        elif kind == "stream_event":
            self.on_stream(event.get("event") or {})
        elif kind == "assistant":
            self.on_assistant(event.get("message") or {})
        elif kind == "user" and event.get("isReplay"):
            self.consumed += 1
        elif kind == "user":
            self.on_user(event.get("message") or {})
        elif kind == "control_request":
            threading.Thread(target=self.on_control, args=(event,), daemon=True).start()
        elif kind == "result":
            self.on_result(event)

    def send_steers(self):
        with self.write_lock:
            for text in self.r.steers():
                self.prompt(text)

    def forward_steers(self):
        while not self.closed:
            with self.write_lock:
                self.send_steers()
                if self.r.idle_over(self.idle_at):
                    self.close()
            time.sleep(0.3)

    def run(self):
        if self.r.spec.get("permissions") == "bone":
            self.write({"type": "control_request", "request_id": "initialize", "request": {"subtype": "initialize",
                        "hooks": {"PreToolUse": [{"matcher": None, "hookCallbackIds": ["approve"]}]}}})
        self.prompt(self.r.spec.get("prompt") or "")
        threading.Thread(target=self.forward_steers, daemon=True).start()
        for line in self.proc.stdout:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict):
                self.handle(event)
        self.close()
        code = self.proc.wait()
        if self.failure:
            raise RuntimeError("Claude Code: " + self.failure)
        if self.idle_at is None:
            with open(self.stderr_path, errors="replace") as f:
                said = " ".join(f.read().split())[-600:]
            what, step = (("was killed by signal " + str(-code), "send the message again") if code < 0 else
                          ("stopped (exit " + str(code) + ")", "run `claude` in a terminal to check that it works and is logged in"))
            raise RuntimeError("Claude Code " + what + (": " + said if said else "") + "; " + step)


def run(r):
    claude = Claude(r)
    try:
        claude.run()
    finally:
        r.stop_child(claude.proc, claude.interrupt)
