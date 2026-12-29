local WINDOWS = bone.api_info().os == "windows"

local function quote(s)
  s = tostring(s)
  if not WINDOWS then return "'" .. s:gsub("'", "'\\''") .. "'" end
  return "'" .. s:gsub("'", "''"):gsub("\226\128[\152-\155]", "%0%0") .. "'"
end

local function digest(s)
  local a, b = 5381, 0
  for i = 1, #s do
    local c = s:byte(i)
    a = (a * 33 + c) % 4294967296
    b = (b * 65599 + c) % 4294967296
  end
  return string.format("%d:%08x%08x", #s, a, b)
end

local home = os.getenv("HOME") or os.getenv("USERPROFILE") or ""
local RUNNER = bone.config_dir .. "/plugins/native-agents/runner.py"
local MIRROR = "native"
local SHELL_AND_FILES = { shell = true, read_file = true, write_file = true, edit_file = true }
local STATE = "native-agents"
local STREAM = bone.has_capability("core.http_stream")
local IDLE_RUNS = 4
local PREFACE = {
  native = [[You are running inside Bone, a coding agent harness, with your own native tools.
Use your own tools for files, search and shell commands. Bone's own tools are offered to you
as MCP tools from the server named "bone"; the Bone instructions below may name them without
that prefix, and may name Bone tools (shell, read_file, write_file, edit_file) that you
replace with your own.]],
  bone = [[You are running inside Bone, a coding agent harness. Your own built-in tools are turned off.
Bone's tools are offered to you as MCP tools from the server named "bone", and the Bone
instructions below name them without that prefix. Use them for everything: shell commands with
shell, files with read_file, write_file and edit_file. Run long-lived commands in the background
with shell mode "start", then use shell action "status", "read", "wait" or "kill" on them.
A sandbox or read-only mode you may be told about covers only your own tools, not Bone's: Bone's
tools can write files and run commands.]],
}

local saved = bone.state.load(STATE)
local sessions = type(saved.sessions) == "table" and saved.sessions or {}
local models = type(saved.models) == "table" and saved.models or {}
local runs = {}
local cwds = {}
local idled = 0
local closing = false

local function save()
  bone.state.save(STATE, { sessions = sessions, models = models })
end

local function setting(key, default)
  local ok, value = pcall(bone.settings.get, "native-agents." .. key)
  if ok and value ~= nil then return value end
  return default
end

local NO_PYTHON = "Python 3 is needed to run native agents"
  .. (WINDOWS and ": install it from python.org (the Microsoft Store python3 alias does not run it)" or "")
local FIND_PYTHON = "foreach ($c in Get-Command python3, python, py -All -CommandType Application -ErrorAction Ignore) { "
  .. "$p = & $c.Source -c 'import json, sys; sys.version_info >= (3, 8) and print(json.dumps(sys.executable))' 2>$null; "
  .. "if ($p) { $p; break } }"
local python = not WINDOWS and "python3" or nil

local function runner(args, timeout)
  if not python then
    local found = bone.system(FIND_PYTHON, { timeout = 30000 })
    if not found then return nil end
    local ok, path = pcall(bone.json.decode, found.stdout or "")
    if not ok or type(path) ~= "string" then error(NO_PYTHON, 0) end
    python = "& " .. quote(path)
  end
  local r = bone.system(python .. " -X utf8 -I " .. quote(RUNNER) .. " " .. args, { timeout = timeout })
  if r and WINDOWS and r.stdout then r.stdout = r.stdout:gsub("\r", "") end
  return r
end

local function write_json(path, value)
  local f = assert(io.open(path .. ".tmp", "w"))
  f:write(bone.json.encode(value))
  f:close()
  assert(os.rename(path .. ".tmp", path))
end

local function canonical(value)
  if type(value) ~= "table" then return bone.json.encode(value) end
  local keys, parts = {}, {}
  for k in pairs(value) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do parts[#parts + 1] = bone.json.encode(tostring(k)) .. ":" .. canonical(value[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return "" end
  local text = f:read("*a")
  f:close()
  return text
end

local function text_of(content)
  if type(content) == "string" then return content end
  if content == nil then return "" end
  return bone.json.encode(content)
end

local function images_of(m, out)
  out = out or {}
  for _, image in ipairs(m.images or {}) do out[#out + 1] = image.data end
  return out
end

local function key(m)
  if m.role == "user" then return "u:" .. digest(text_of(m.content)) end
  if m.role == "tool" then return "t:" .. tostring(m.call_id) end
  local ids = {}
  for _, c in ipairs(m.tool_calls or {}) do ids[#ids + 1] = tostring(c.id) end
  return "a:" .. table.concat(ids, ",")
end

local function keys_of(history)
  local keys = {}
  for i, m in ipairs(history) do keys[i] = key(m) end
  return keys
end

local function extends(old, history)
  if type(old) ~= "table" or #old > #history then return false end
  for i, k in ipairs(old) do
    if key(history[i]) ~= k then return false end
  end
  return true
end

local function clip(s, n)
  s = text_of(s)
  if #s <= n then return s end
  return s:sub(1, (s:sub(1, n + 1):find("[^\128-\191][\128-\191]*$") or n + 1) - 1) .. " [...]"
end

local function render(messages)
  local out = {}
  for _, m in ipairs(messages) do
    local shown = string.rep(" [image]", #(m.images or {}))
    if m.role == "user" then
      out[#out + 1] = "User: " .. text_of(m.content) .. shown
    elseif m.role == "assistant" then
      if text_of(m.content) ~= "" then out[#out + 1] = "Assistant: " .. text_of(m.content) end
      for _, c in ipairs(m.tool_calls or {}) do
        out[#out + 1] = "Assistant called " .. tostring(c.name) .. " " .. clip(c.arguments, 4000)
      end
    elseif m.role == "tool" then
      out[#out + 1] = "Result" .. (m.is_error and " (error)" or "") .. ": " .. clip(m.content, 8000) .. shown
    end
  end
  return table.concat(out, "\n\n")
end

local EARLIER_IMAGES = 8

local function prompt_for(delta, resumed, earlier)
  local users, images = {}, {}
  for _, m in ipairs(delta) do
    if m.role == "user" then
      users[#users + 1] = text_of(m.content)
      images_of(m, images)
    end
  end
  local text = table.concat(users, "\n\n")
  if resumed or #earlier == 0 then return text, images end
  local seen = {}
  for _, m in ipairs(earlier) do images_of(m, seen) end
  local all = {}
  for i = math.max(1, #seen - EARLIER_IMAGES + 1), #seen do all[#all + 1] = seen[i] end
  for _, image in ipairs(images) do all[#all + 1] = image end
  return "Earlier in this conversation (recorded by Bone, before you joined):\n\n" .. render(earlier)
    .. "\n\n---\n\n" .. text, all
end

local function bone_tools(tools, mode)
  local others = setting("bone_tools", true) ~= false
  local out = {}
  for _, t in ipairs(tools or {}) do
    if t.name ~= MIRROR and (SHELL_AND_FILES[t.name] and mode == "bone" or not SHELL_AND_FILES[t.name] and others) then
      out[#out + 1] = { name = t.name, description = t.description, parameters = t.parameters }
    end
  end
  return out
end

local function remember(run, session)
  local st = run.sid and sessions[run.sid]
  if st then st.session = session; st.keys = run.keys; save() end
end

local handle

local function stop(run)
  if run.stopped then return end
  run.stopped = true
  for line in read_file(run.dir .. "/events.jsonl"):sub(run.offset + 1):gmatch("[^\n]*\n") do
    local ok, ev = pcall(bone.json.decode, line)
    if ok and type(ev) == "table" and (ev.t == "session" or ev.t == "native_call" or ev.t == "native_result") then
      handle(run, ev)
    end
  end
  if WINDOWS then
    local f = io.open(run.dir .. "/stop", "w")
    if f then f:close() end
    return
  end
  local pid = read_file(run.dir .. "/pid"):match("%d+")
  if pid then os.execute("kill -TERM -- -" .. pid .. " 2>/dev/null; kill -TERM " .. pid .. " 2>/dev/null") end
  if not setting("keep_runs", false) then os.execute("rm -rf -- " .. quote(run.dir)) end
end

local function start(kind, sid, req, system, history, old)
  local o = req.options or {}
  local mode = setting("tools", "bone") == "native" and "native" or "bone"
  local backend = bone.json.encode({ kind, o.command or o.executable or "", mode })
  local st = sid and sessions[sid]
  local resumed = st and st.backend == backend and st.session and extends(st.keys, history)
  local first = resumed and #st.keys + 1 or #history
  while not resumed and first > 1 and history[first].role ~= "user" do first = first - 1 end
  local earlier, delta = {}, {}
  for i, m in ipairs(history) do
    if i < first then earlier[#earlier + 1] = m else delta[#delta + 1] = m end
  end
  local spec = {
    backend = kind, cwd = sid and cwds[sid] or home, model = o.model, effort = o.reasoning_effort,
    system = PREFACE[mode] .. "\n\nBone instructions:\n" .. system, permissions = setting("permissions", "full"),
    command = o.command or o.executable, env = o.env, mode = o.mode, keep_runs = setting("keep_runs", false),
    native_tools = sid ~= nil and mode == "native", idle = sid and (tonumber(setting("idle_minutes", 10)) or 10) * 60 or 0,
  }
  local tools = sid and bone_tools(req.tools, mode) or {}
  local same = canonical({ spec, tools })
  local prompt, images = prompt_for(delta, resumed, earlier)
  if old and old.idle and old.same == same and resumed then
    old.steered = (old.steered or 0) + 1
    if pcall(write_json, string.format("%s/inbox/%06d.json", old.dir, old.steered), { text = prompt, images = images }) then
      old.idle, old.keys = false, keys_of(history)
      runs[sid] = old
      st.used_at = os.time()
      save()
      return old
    end
  end
  if old then stop(old) end
  local made = runner("new", 30000)
  if not made then return nil end
  if made.code ~= 0 then error("native-agents: " .. (made.stderr or "the runner helper failed"), 0) end
  local dir = bone.json.decode(made.stdout)
  spec.prompt, spec.images, spec.resume = prompt, images, resumed and st.session or nil
  write_json(dir .. "/spec.json", spec)
  write_json(dir .. "/tools.json", tools)
  local run = { dir = dir, kind = kind, sid = sid, offset = 0, open = {}, order = {}, cache = {}, approvals = {},
    approved = {}, bone_calls = {}, recorded = {}, usage = {}, keys = keys_of(history), same = same }
  if sid then
    runs[sid] = run
    sessions[sid] = { backend = backend, session = resumed and st.session or nil, keys = resumed and st.keys or nil,
      used_at = os.time() }
    save()
  end
  local launched = runner("launch " .. quote(dir) .. (WINDOWS and " $PID" or " $PPID"), 30000)
  if not launched then stop(run); return nil end
  return run
end

local function continues(run, history)
  if not run.awaiting then return false end
  local seen, last = {}, 0
  for i, m in ipairs(history) do
    if m.role == "tool" and run.awaiting[m.call_id] then seen[m.call_id] = m; last = i end
  end
  for id in pairs(run.awaiting) do
    if not seen[id] then return false end
  end
  return true, seen, last
end

local function answer(run, seen, last, history)
  for id, m in pairs(seen) do
    if run.bone_calls[id] then
      write_json(run.dir .. "/answers/" .. id .. ".json", { content = text_of(m.content), is_error = m.is_error == true,
        images = images_of(m) })
    elseif run.approvals[id] and not run.approved[id] then
      write_json(run.dir .. "/answers/" .. id .. ".json", { allow = false, message = text_of(m.content) })
    end
  end
  for i = last + 1, #history do
    local m = history[i]
    if m.role == "user" then
      run.steered = (run.steered or 0) + 1
      write_json(string.format("%s/inbox/%06d.json", run.dir, run.steered), { text = text_of(m.content),
        images = images_of(m) })
    end
  end
  run.awaiting = nil
end

local function finished_natives(run)
  local out, rest = {}, {}
  for _, id in ipairs(run.order) do
    local c = run.open[id]
    if c and c.output ~= nil then out[#out + 1] = c elseif c then rest[#rest + 1] = id end
  end
  run.order = rest
  return out
end

local function usage_of(run)
  local u = run.usage
  run.usage = {}
  return { input_tokens = u.input_tokens or 0, output_tokens = u.output_tokens or 0, cached_tokens = u.cached_tokens or 0 }
end

local function reply(run, text, reasoning, natives, extra)
  local calls, awaiting = {}, {}
  for _, c in ipairs(natives) do
    run.open[c.id] = nil
    run.recorded[c.id] = true
    run.cache[c.id] = { output = c.output, is_error = c.is_error }
    calls[#calls + 1] = { id = c.id, name = MIRROR, arguments = { tool = c.tool, summary = c.summary, input = c.input } }
  end
  if extra then calls[#calls + 1] = extra end
  for _, c in ipairs(calls) do
    awaiting[c.id] = true
    c.arguments = bone.json.encode(c.arguments)
  end
  run.awaiting = next(awaiting) and awaiting or nil
  return { content = text, reasoning = reasoning ~= "" and reasoning or nil, tool_calls = calls, usage = usage_of(run) }
end

local function finish(run, history, answered)
  if run.sid then
    local st = sessions[run.sid]
    if st then
      st.keys = keys_of(history)
      if answered then st.keys[#st.keys + 1] = "a:" end
      st.used_at = os.time()
      save()
    end
    if answered and not closing then
      idled = idled + 1
      run.idle, run.idle_at = true, idled
      local idle = {}
      for _, r in pairs(runs) do
        if r.idle then idle[#idle + 1] = r end
      end
      table.sort(idle, function(a, b) return a.idle_at > b.idle_at end)
      for i = IDLE_RUNS + 1, #idle do
        runs[idle[i].sid] = nil
        stop(idle[i])
      end
      return
    end
    runs[run.sid] = nil
  end
  stop(run)
end

local function died(run)
  local log = read_file(run.dir .. "/runner.log")
  return "native-agents: the " .. run.kind .. " runner stopped: " .. (log ~= "" and log:sub(-1500) or "no output")
end

function handle(run, ev, state, emit)
  local t = ev.t
  if t == "text" then
    state.text = state.text .. ev.d
    emit({ text = ev.d })
  elseif t == "reasoning" then
    state.reasoning = state.reasoning .. ev.d
    emit({ reasoning = ev.d })
  elseif t == "session" then
    remember(run, ev.id)
  elseif t == "usage" then
    run.usage.input_tokens = tonumber(ev.input_tokens) or 0
    run.usage.cached_tokens = tonumber(ev.cached_tokens) or 0
    run.usage.output_tokens = (run.usage.output_tokens or 0) + (tonumber(ev.output_tokens) or 0)
  elseif t == "native_call" and not run.recorded[ev.id] and not run.open[ev.id] then
    run.open[ev.id] = { id = ev.id, tool = ev.tool, summary = ev.summary, input = ev.input }
    run.order[#run.order + 1] = ev.id
  elseif t == "native_result" and run.open[ev.id] then
    run.open[ev.id].output = ev.output
    run.open[ev.id].is_error = ev.is_error == true
  elseif t == "step" then
    local natives = finished_natives(run)
    if #natives > 0 then return reply(run, state.text, state.reasoning, natives) end
  elseif t == "approval" then
    run.open[ev.native_id] = nil
    run.recorded[ev.native_id] = true
    run.approvals[ev.id] = ev.native_id
    return reply(run, state.text, state.reasoning, finished_natives(run),
      { id = ev.id, name = MIRROR, arguments = { tool = ev.tool, summary = ev.summary, input = ev.input, approval = true } })
  elseif t == "bone_call" then
    run.bone_calls[ev.id] = true
    return reply(run, state.text, state.reasoning, finished_natives(run),
      { id = ev.id, name = ev.name, arguments = ev.arguments })
  elseif t == "done" then
    local natives = finished_natives(run)
    if #natives > 0 then
      run.final = state.text
      return reply(run, "", state.reasoning, natives)
    end
    state.done = true
    return { content = state.text ~= "" and state.text or "(done)", reasoning = state.reasoning ~= "" and state.reasoning or nil,
      tool_calls = {}, usage = usage_of(run) }
  elseif t == "error" then
    state.failed = "native-agents (" .. run.kind .. "): " .. tostring(ev.message)
    return true
  end
end

local function pump(run, history, emit)
  if run.final then
    local text = run.final
    run.final = nil
    finish(run, history, true)
    return { content = text ~= "" and text or "(done)", tool_calls = {}, usage = usage_of(run) }
  end
  local state = { text = "", reasoning = "" }
  local function take(ev, pos)
    local result = handle(run, ev, state, emit)
    run.offset = pos
    if not result then return nil end
    if state.failed then finish(run, history); error(state.failed, 0) end
    if state.done then finish(run, history, true) end
    return result
  end
  while true do
    local url = STREAM and read_file(run.dir .. "/url") or ""
    if url ~= "" then
      local ok, s = pcall(bone.http_stream, { url = url .. "?from=" .. run.offset })
      while ok and s and s.status == 200 do
        local got, data = pcall(s.next, s)
        if not got or not data then break end
        local pos, line = data:match("^(%d+) (.*)$")
        local parsed, ev = pcall(bone.json.decode, line or "")
        local result = parsed and type(ev) == "table" and take(ev, tonumber(pos))
        if result then s:close(); return result end
      end
      if ok and s then s:close() end
    end
    local r = runner("wait " .. quote(run.dir) .. " " .. run.offset .. " 2000", 15000)
    if not r then
      if not run.sid then stop(run) end
      return nil
    end
    local offset, alive, body = (r.stdout or ""):match("^(%d+) (%d)\n(.*)$")
    if not offset then error("native-agents: " .. ((r.stderr or "") ~= "" and r.stderr or "the runner helper failed"), 0) end
    local pos = run.offset
    for line in body:gmatch("[^\n]*\n") do
      pos = pos + #line
      local ok, ev = pcall(bone.json.decode, line)
      local result = ok and type(ev) == "table" and take(ev, pos)
      if result then return result end
    end
    run.offset = tonumber(offset)
    if alive == "0" and body == "" then
      local message = died(run)
      finish(run, history)
      if WINDOWS then runner("sweep " .. quote(run.dir), 15000) end
      error(message, 0)
    end
  end
end

local function complete(kind, req, emit)
  local sid = req.session_id ~= "" and next(req.tools or {}) and req.session_id or nil
  local system, history = {}, {}
  for _, m in ipairs(req.messages or {}) do
    if m.role == "system" then system[#system + 1] = text_of(m.content) else history[#history + 1] = m end
  end
  local run = sid and runs[sid]
  local ok, seen, last = false, nil, nil
  if run then ok, seen, last = continues(run, history) end
  if ok then
    answer(run, seen, last, history)
  else
    if run then runs[sid] = nil end
    run = start(kind, sid, req, table.concat(system, "\n\n"), history, run)
    if not run then return nil end
  end
  return pump(run, history, emit)
end

bone.tool.register {
  name = MIRROR,
  description = "Records a step a native agent (Claude Code, Codex or an ACP agent) took with its own tools. Never call it yourself.",
  parameters = { type = "object", properties = {
    tool = { type = "string" }, summary = { type = "string" }, input = { type = "object" },
    approval = { type = "boolean" } } },
  display = { title = "summary" },
  run = function(args, ctx)
    local run = runs[ctx.session_id]
    if not run then return nil, "Only a native agent records steps with this tool." end
    local cached = run.cache[ctx.call_id]
    if cached then
      if cached.is_error then return nil, cached.output end
      return cached.output
    end
    local native_id = run.approvals[ctx.call_id]
    if not native_id then return nil, "No recorded step " .. tostring(ctx.call_id) end
    run.approved[ctx.call_id] = true
    write_json(run.dir .. "/answers/" .. ctx.call_id .. ".json", { allow = true })
    while true do
      local r = runner("find " .. quote(run.dir) .. " " .. quote(native_id) .. " 5000", 15000)
      if not r then return nil, "Cancelled" end
      local ok, ev = pcall(bone.json.decode, r.stdout or "")
      if ok and type(ev) == "table" then
        if ev.is_error then return nil, ev.output end
        return ev.output
      end
      if run.stopped or r.code ~= 0 then return nil, "The agent stopped before this step finished" end
    end
  end,
}

bone.on_shutdown(function()
  closing = true
  for sid, run in pairs(runs) do
    if run.idle then
      runs[sid] = nil
      stop(run)
    end
  end
end)

bone.hook("system", function(ev)
  cwds[ev.session_id] = ev.cwd
end)

bone.hook("turn_end", function(ev)
  cwds[ev.session_id] = nil
  local run = runs[ev.session_id]
  if not run or run.idle then return end
  runs[ev.session_id] = nil
  stop(run)
  local natives = {}
  for _, id in ipairs(run.order) do natives[#natives + 1] = run.open[id] end
  if #natives == 0 then return end
  bone.session.append(ev.session_id, { role = "assistant", content = "", tool_calls = reply(run, "", "", natives).tool_calls })
  for _, c in ipairs(natives) do
    bone.session.append(ev.session_id, { role = "tool", call_id = c.id, content = c.output or "Cancelled",
      is_error = c.output == nil or c.is_error })
  end
end)

bone.hook("request", function(ev)
  local tools, hidden = {}, false
  for _, t in ipairs(ev.tools or {}) do
    if t.name == MIRROR then hidden = true else tools[#tools + 1] = t end
  end
  if hidden then return { tools = tools } end
end)

for provider, kind in pairs({ claude_native = "claude", codex_native = "codex", acp = "acp" }) do
  bone.provider.register(provider, { complete = function(req, emit) return complete(kind, req, emit) end })
end

local defaults = {
  claude_native = { type = "claude_native", model = "claude-sonnet-5-5" },
  codex_native = { type = "codex_native", model = "default" },
}
local OVERHEAD = { claude_native = 1500, codex_native = 3500 }
for name, entry in pairs(defaults) do
  if type(models[name]) == "table" then entry.models = models[name] end
  bone.config.providers[name] = bone.config.providers[name] or entry
end
bone.on_ready(function()
  local own, only = 0, nil
  for name in pairs(bone.config.providers) do
    if not defaults[name] then own, only = own + 1, name end
  end
  local limit = tonumber(bone.settings.get("compact.limit")) or tonumber((bone.config.compact or {}).limit)
  for name, entry in pairs(defaults) do
    bone.config.providers[name] = bone.config.providers[name] or entry
    if bone.config.providers[name] == entry and limit and limit > OVERHEAD[name] then
      entry.compact_limit = limit - OVERHEAD[name]
    end
  end
  local saved = bone.settings.get("provider")
  if bone.config.provider == nil and not (saved and bone.config.providers[saved]) and own < 2 then
    bone.config.provider = only or "claude_native"
  end
end)

local IDLE_LIMIT = 7 * 24 * 3600
local MODELS_TTL = 24 * 3600

bone.timer.after(10000, function()
  if (tonumber(models.at) or 0) > os.time() - MODELS_TTL then return end
  models.at = os.time()
  for name, kind in pairs({ claude_native = "claude", codex_native = "codex" }) do
    local ran, r = pcall(runner, "models " .. kind, 60000)
    local ok, list = pcall(bone.json.decode, ran and r and r.stdout or "")
    if ok and type(list) == "table" and #list > 0 then models[name] = list end
  end
  save()
end)
for sid, st in pairs(sessions) do
  if type(st) ~= "table" or (tonumber(st.used_at) or 0) < os.time() - IDLE_LIMIT then sessions[sid] = nil end
end

bone.health("Native agents", function()
  if WINDOWS then python = nil end
  local ran, r = pcall(runner, "check", 30000)
  if ran and not r then return "warn", "Cancelled" end
  local ok, missing = pcall(bone.json.decode, ran and r.stdout or "")
  if not ok then return "error", NO_PYTHON end
  if #missing > 0 then return "warn", table.concat(missing, " not found, ") .. " not found" end
  return "ok", "Claude Code and Codex found"
end)
