local expr = require("canvas.expr")
local P = require("canvas.patch")

local M = {}
M.handlers = {}

local STEPS = {}

local MAX_OUT = 1024 * 1024
local MAX_LINE = 65536
local MAX_LINES_PER_SEC = 200
local MAX_DEPTH = 8
local HANDLER_MS = 30000
local PLACES = { chat = true, panel = true, popup = true }
local ORDER = {
  "set", "toggle", "add", "push", "remove", "unset", "run", "stream", "stop", "refresh",
  "after", "call", "emit", "send", "open", "copy", "notify", "close", "place", "focus",
  "flash", "validate", "if",
}

local function null()
  return bone.json and bone.json.null
end

local function is_null(v)
  local n = null()
  return n ~= nil and v == n
end

local function clamp(v, lo, hi)
  return math.max(lo, math.min(hi, tonumber(v) or lo))
end

local function need(v, err)
  if err ~= nil then error(err, 0) end
  return v
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function show(v)
  if v == nil then return "" end
  if type(v) == "table" then
    local ok, s = pcall(bone.json.encode, v)
    if ok then return s end
  end
  return tostring(v)
end

local function shell_quote(v)
  return "'" .. (tostring(v):gsub("'", "'\\''")) .. "'"
end

local function unwrap(src)
  if type(src) ~= "string" then return src end
  return (src:gsub("^%s*{=(.*)}%s*$", "%1"))
end

local function sorted_keys(t)
  local keys = {}
  for k in pairs(type(t) == "table" and t or {}) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

local function is_object(v)
  return type(v) == "table" and not is_null(v) and v[1] == nil and next(v) ~= nil
end

function M.cond(rt, src, locals)
  if type(src) ~= "string" then return expr.truthy(src) end
  return expr.truthy(need(rt:eval(unwrap(src), locals)))
end

local function path_of(rt, env, k)
  local p = need(rt:template(k, env))
  p = p == nil and "" or tostring(p)
  if p == "" then error("empty path", 0) end
  return p
end

local function cmd_of(rt, src, env)
  src = tostring(src)
  local whole = src:match("^{=(.*)}$")
  if whole then return shell_quote(show(need(rt:eval(whole, env)))) end
  return tostring(need(rt:template(src, env, { quote = shell_quote })))
end

function M.as_list(actions)
  if type(actions) ~= "table" or is_null(actions) then return {} end
  if actions[1] ~= nil then return actions end
  if next(actions) == nil then return {} end
  return { actions }
end

function M.env(locals, event)
  local env = {}
  for k, v in pairs(locals or {}) do env[k] = v end
  env.event = type(event) == "table" and event or {}
  return env
end

local function with_event(env, extra)
  local out = {}
  for k, v in pairs(env) do out[k] = v end
  local ev = {}
  for k, v in pairs(type(env.event) == "table" and env.event or {}) do ev[k] = v end
  for k, v in pairs(extra) do ev[k] = v end
  out.event = ev
  return out
end

function M.value(rt, env, v, depth)
  depth = depth or 0
  if is_null(v) then return nil end
  if type(v) == "string" then return rt:template(v, env) end
  if type(v) ~= "table" or depth > MAX_DEPTH then return v end
  local out = {}
  for k, x in pairs(v) do
    local value, err = M.value(rt, env, x, depth + 1)
    out[k] = need(value, err)
  end
  return out
end

function M.guard(rt, fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then rt.errors.action = tostring(err) end
  end
end

local function exec(rt, step, env, cont)
  if type(step) ~= "table" then error("a step must be an object", 0) end
  for _, key in ipairs(ORDER) do
    if key ~= "if" and step[key] ~= nil then
      if step["if"] ~= nil and not M.cond(rt, step["if"], env) then return cont() end
      return STEPS[key](rt, step, env, cont)
    end
  end
  if step["if"] ~= nil then return STEPS["if"](rt, step, env, cont) end
  error("unknown step (" .. table.concat(sorted_keys(step), ", ") .. ")", 0)
end

function M.sequence(rt, list, env, finish, from)
  local i = from or 1
  while true do
    local step = list[i]
    if step == nil then
      if finish then finish() end
      return
    end
    local try = type(step) == "table" and step.try == true
    local settled, running, outcome = false, true, nil
    local function cont(err)
      if settled then return end
      settled = true
      if err ~= nil then
        err = tostring(err)
        rt.errors.action = err
      end
      local halt = err ~= nil and not try
      if running then
        outcome = { halt = halt, err = err }
      elseif halt then
        if finish then finish(err) end
      else
        M.sequence(rt, list, env, finish, i + 1)
      end
    end
    local ok, perr = pcall(exec, rt, step, env, cont)
    if not ok and not settled then cont(perr) end
    running = false
    if outcome == nil then return end
    if outcome.halt then
      if finish then finish(outcome.err) end
      return
    end
    i = i + 1
  end
end

local function run_list(rt, actions, env, finish)
  if actions == nil then return finish() end
  return M.sequence(rt, M.as_list(actions), env, finish)
end
M.run_list = run_list

local function sync(fn)
  return function(rt, step, env, cont)
    fn(rt, step, env)
    cont()
  end
end

local function text_step(key, fn)
  return sync(function(rt, step, env)
    local t = need(rt:template(step[key], env))
    fn(rt, t == nil and "" or tostring(t), step)
  end)
end

local function as_paths(v)
  if type(v) == "table" then return v end
  return { v }
end

local function decode(out, as, strict)
  if as == "text" then return trim(out) end
  if as == "lines" then
    local list = {}
    for line in out:gmatch("[^\n]+") do
      line = line:gsub("\r$", "")
      if line ~= "" then list[#list + 1] = line end
    end
    return list
  end
  local text = trim(out)
  if text == "" then return nil end
  local ok, value = pcall(bone.json.decode, text)
  if ok then return value end
  if strict then return nil, "the command must print JSON" end
  return text
end

local function output(res, err, as, strict)
  if err ~= nil or type(res) ~= "table" then
    return nil, tostring(err or "the command did not run")
  end
  if res.timed_out then return nil, "the command timed out" end
  if (res.code or 0) ~= 0 then
    local tail = trim(res.stderr)
    return nil, ("exit " .. tostring(res.code) .. (tail ~= "" and (": " .. tail) or "")):sub(1, 160)
  end
  local out = res.stdout or ""
  if #out > MAX_OUT then return nil, "the command printed more than 1 MB" end
  return decode(out, as, strict)
end

local function run_command(rt, cmd, o, cb)
  local gen = rt.gen
  bone.system(cmd, { cwd = rt.host.cwd(), timeout = o.timeout }, function(res, err)
    if gen ~= rt.gen or rt.disposed then return end
    local value, failure = output(res, err, o.as, o.strict)
    local ok, e = pcall(cb, failure, value)
    if not ok then rt.errors.action = tostring(e) end
  end)
end

local function land(rt, value, as, into)
  if into ~= nil then
    rt:set(into, value)
  elseif as == "json" and is_object(value) then
    for _, k in ipairs(sorted_keys(value)) do rt:set(tostring(k), value[k]) end
  end
end

STEPS.set = sync(function(rt, step, env)
  if type(step.set) ~= "table" then error("set needs an object of path: value", 0) end
  local writes = {}
  for _, k in ipairs(sorted_keys(step.set)) do
    local path = path_of(rt, env, k)
    local value, err = M.value(rt, env, step.set[k])
    writes[#writes + 1] = { path, need(value, err) }
  end
  for _, w in ipairs(writes) do rt:set(w[1], w[2]) end
end)

STEPS.toggle = sync(function(rt, step, env)
  for _, k in ipairs(as_paths(step.toggle)) do
    local path = path_of(rt, env, k)
    rt:set(path, not expr.truthy(rt:get(path)))
  end
end)

STEPS.add = sync(function(rt, step, env)
  if type(step.add) ~= "table" then error("add needs an object of path: number", 0) end
  local writes = {}
  for _, k in ipairs(sorted_keys(step.add)) do
    local path = path_of(rt, env, k)
    local value, err = M.value(rt, env, step.add[k])
    local n = tonumber(need(value, err))
    if n == nil then error("add needs a number for " .. path, 0) end
    writes[#writes + 1] = { path, (tonumber(rt:get(path)) or 0) + n }
  end
  for _, w in ipairs(writes) do rt:set(w[1], w[2]) end
end)

STEPS.push = sync(function(rt, step, env)
  if type(step.push) ~= "table" then error("push needs an object of path: value", 0) end
  local writes = {}
  for _, k in ipairs(sorted_keys(step.push)) do
    local path = path_of(rt, env, k)
    local value, err = M.value(rt, env, step.push[k])
    writes[#writes + 1] = { path, need(value, err) }
  end
  for _, w in ipairs(writes) do
    if w[2] ~= nil then
      rt:patch({ append = { [w[1]] = { w[2] } }, keep = step.keep or 5000 })
    end
  end
end)

STEPS.remove = sync(function(rt, step, env)
  if type(step.remove) ~= "table" then error("remove needs an object of path: index", 0) end
  for _, k in ipairs(sorted_keys(step.remove)) do
    local path = path_of(rt, env, k)
    local list = rt:get(path)
    local value, err = M.value(rt, env, step.remove[k])
    local index = tonumber(need(value, err))
    if type(list) == "table" and index then
      index = math.floor(index)
      if index >= 1 and index <= #list then
        local out = P.copy(list)
        table.remove(out, index)
        rt:set(path, out)
      end
    end
  end
end)

STEPS.unset = sync(function(rt, step, env)
  for _, k in ipairs(as_paths(step.unset)) do rt:set(path_of(rt, env, k), nil) end
end)

local function pulse(rt, name, rec, every_ms, first_ms, work)
  local function schedule(ms)
    local token = {}
    rec.timer = token
    rt:later(ms, function()
      if rec.timer ~= token then return end
      rec.timer = nil
      rec.run()
    end)
  end
  function rec.run()
    if not rec.alive then return end
    if rec.busy then
      rec.again = true
      return
    end
    rec.busy = true
    local finished = false
    local function finish()
      if finished then return end
      finished = true
      rec.busy = false
      if not rec.alive then return end
      if rec.again then
        rec.again = false
        return rec.run()
      end
      schedule(every_ms)
    end
    local ok, err = pcall(work, finish)
    if not ok then
      rt.errors[name] = tostring(err)
      finish()
    end
  end
  rec.stop = function()
    rec.alive = false
    rec.timer = nil
  end
  rec.refresh = function()
    rec.timer = nil
    rec.run()
  end
  schedule(first_ms)
  return rec
end

local function fetch(rt, name, src, rec, done)
  local env = M.env({}, {})
  local ok, cmd, into = pcall(function()
    return cmd_of(rt, src.run, env), src.into ~= nil and path_of(rt, env, src.into) or nil
  end)
  if not ok then
    rt.errors[name] = tostring(cmd)
    rt:changed()
    return done()
  end
  local as = src.as or "json"
  rt.busy[name] = true
  local o = { as = as, strict = src.as == "json", timeout = clamp(src.timeout or 15000, 500, 120000) }
  local started, e = pcall(run_command, rt, cmd, o, function(err, value)
    rt.busy[name] = nil
    if rec.alive then
      if err == nil then land(rt, value, as, into) end
      rt.errors[name] = err
      rt:changed()
    end
    done()
  end)
  if not started then
    rt.busy[name] = nil
    rt.errors[name] = tostring(e)
    done()
  end
end

local function poll(rt, name, src)
  local rec = { alive = true }
  local span = clamp(src["for"] or 600, 5, 14400) * 1000
  rec.stop_at = bone.now() + span
  pulse(rt, name, rec, clamp(src.every or 5, 1, 3600) * 1000, 0, function(done)
    if bone.now() > rec.stop_at then
      rec.alive = false
      rt:count_live()
      rt:changed()
      return done()
    end
    fetch(rt, name, src, rec, done)
  end)
  local base = rec.refresh
  rec.refresh = function()
    rec.stop_at = bone.now() + span
    base()
  end
  return rec
end

local function timer(rt, name, src)
  local rec = { alive = true }
  local ms = math.max(100, tonumber(src.every) or 1000)
  return pulse(rt, name, rec, ms, ms, function(done)
    rt:run(src["do"], {}, {}, function() done() end)
  end)
end

local function accept_line(rec)
  local sec = math.floor(bone.now() / 1000)
  if rec.sec ~= sec then rec.sec, rec.count = sec, 0 end
  rec.count = rec.count + 1
  return rec.count <= MAX_LINES_PER_SEC
end

local function land_line(rt, paths, step, as, line, data)
  local value = line
  if as == "json" then value = data end
  if value == nil then return end
  if paths.append ~= nil then
    return rt:patch({ append = { [paths.append] = { value } }, keep = step.keep })
  end
  if as == "lines" and paths.into ~= nil then
    return rt:patch({ append = { [paths.into] = { value } }, keep = step.keep })
  end
  if is_object(value) then
    for _, k in ipairs(sorted_keys(value)) do
      local target = paths.into ~= nil and (paths.into .. "." .. tostring(k)) or tostring(k)
      rt:set(target, value[k])
    end
  elseif paths.into ~= nil then
    rt:set(paths.into, value)
  end
end

local function start_stream(rt, cmd, step, env, name)
  local rec = { alive = true, sec = -1, count = 0 }
  local as = step.as or "json"
  local gen = rt.gen
  local paths = {
    into = step.into ~= nil and path_of(rt, env, step.into) or nil,
    append = step.append ~= nil and path_of(rt, env, step.append) or nil,
  }
  local function on_line(line)
    if not rec.alive or gen ~= rt.gen or not accept_line(rec) then return end
    line = tostring(line):sub(1, MAX_LINE)
    local data
    if as == "json" then
      local ok, v = pcall(bone.json.decode, line)
      if ok then data = v end
    end
    land_line(rt, paths, step, as, line, data)
    if step.on_line ~= nil then
      rt:run(step.on_line, env, { line = line, data = data })
    else
      rt:changed()
    end
  end
  rec.stop = function()
    rec.alive = false
    local job = rec.job
    if job then pcall(function() job:cancel() end) end
  end
  rec.job = bone.job.start(cmd, {
    name = name,
    lines = true,
    cwd = rt.host.cwd(),
    on_stdout = M.guard(rt, on_line),
    on_exit = M.guard(rt, function(r)
      rec.alive = false
      local msg
      if type(r) == "table" and not r.cancelled then
        if r.state == "failed" then
          msg = tostring(r.error or "failed")
        elseif r.state == "timed_out" then
          msg = "timed out"
        elseif (r.code or 0) ~= 0 then
          msg = "exit " .. tostring(r.code)
        end
      end
      rt.errors[name] = msg
      if gen == rt.gen then
        rt:count_live()
        rt:changed()
      end
    end),
  })
  if rec.job == nil then error("could not start the stream", 0) end
  return rec
end

function M.start_source(rt, name, src)
  if src.stream ~= nil then
    local env = M.env({}, {})
    return start_stream(rt, cmd_of(rt, src.stream, env), src, env, name)
  end
  if src.run ~= nil then return poll(rt, name, src) end
  if src["do"] ~= nil then return timer(rt, name, src) end
  error("a source needs run, stream or every + do", 0)
end

STEPS.run = function(rt, step, env, cont)
  local cmd = cmd_of(rt, step.run, env)
  local as = step.as or "json"
  local busy = step.busy ~= nil and tostring(need(rt:template(step.busy, env))) or nil
  local into = step.into ~= nil and path_of(rt, env, step.into) or nil
  local o = { as = as, strict = step.as == "json", timeout = clamp(step.timeout or 15000, 500, 120000) }
  if busy then rt.busy[busy] = true end
  rt:changed()
  local ok, e = pcall(run_command, rt, cmd, o, function(err, value)
    if busy then rt.busy[busy] = nil end
    if err == nil then land(rt, value, as, into) end
    rt:changed()
    if err == nil then
      return run_list(rt, step["then"], with_event(env, { result = value }), cont)
    end
    if step.catch == nil then return cont(err) end
    return run_list(rt, step.catch, with_event(env, { error = err }), cont)
  end)
  if not ok then
    if busy then rt.busy[busy] = nil end
    error(e, 0)
  end
end

STEPS.stream = sync(function(rt, step, env)
  local name = step.name ~= nil and tostring(need(rt:template(step.name, env))) or "stream"
  local old = rt.jobs[name]
  if old then old.stop() end
  rt.jobs[name] = start_stream(rt, cmd_of(rt, step.stream, env), step, env, name)
  rt:count_live()
end)

STEPS.stop = sync(function(rt, step, env)
  local name = tostring(need(rt:template(step.stop, env)))
  local rec = rt.running[name] or rt.jobs[name]
  if rec then
    rec.halted = true
    rec.stop()
  end
  rt:count_live()
end)

STEPS.refresh = sync(function(rt, step, env)
  local name = tostring(need(rt:template(step.refresh, env)))
  local src = type(rt.spec.sources) == "table" and rt.spec.sources[name]
  if not src then error("no source " .. name, 0) end
  if not rt.active or not rt:gate(name, src) then return end
  local rec = rt.running[name]
  if rec and rec.alive and rec.refresh then return rec.refresh() end
  if rec then rec.stop() end
  rt.running[name] = rt:start_source(name, src)
  rt:count_live()
end)

STEPS.after = function(rt, step, env, cont)
  local value, err = M.value(rt, env, step.after)
  local ms = clamp(need(value, err), 0, 86400000)
  rt:later(ms, function()
    run_list(rt, step["do"], env, function(e)
      rt:changed()
      cont(e)
    end)
  end)
end

STEPS["if"] = function(rt, step, env, cont)
  if M.cond(rt, step["if"], env) then return run_list(rt, step["then"], env, cont) end
  return run_list(rt, step["else"], env, cont)
end

STEPS.call = function(rt, step, env, cont)
  local name = tostring(step.call)
  local fn = M.handlers[name]
  if fn == nil then error("no handler " .. name, 0) end
  local value, err = M.value(rt, env, step.args or {})
  local args = need(value, err)
  local into = step.into ~= nil and path_of(rt, env, step.into) or nil
  local gen = rt.gen
  local settled = false
  local function settle(result, failure)
    if settled then return end
    settled = true
    if gen ~= rt.gen or rt.disposed then return end
    if failure ~= nil then return cont(failure) end
    if into ~= nil then rt:set(into, result) end
    rt:changed()
    cont()
  end
  local ctx = {
    rt = rt,
    state = rt.state,
    event = env.event,
    set = function(path, v) rt:set(path, v) end,
    get = function(path) return rt:get(path) end,
    eval = function(src) return rt:eval(src, env) end,
    done = function(result) settle(result) end,
    fail = function(msg) settle(nil, msg or (name .. " failed")) end,
  }
  local result = fn(args, ctx)
  if result ~= nil then return settle(result) end
  if not settled then
    local limit = clamp(step.timeout or HANDLER_MS, 100, 600000)
    rt:later(limit, function() settle(nil, "handler " .. name .. " did not finish") end)
  end
end

STEPS.emit = sync(function(rt, step, env)
  local name = tostring(need(rt:template(step.emit, env)))
  local value, err = M.value(rt, env, step.data)
  rt.host.emit(rt, name, need(value, err))
end)

STEPS.send = text_step("send", function(rt, t, step)
  if rt.spec.wait then
    rt.host.submit(rt, step.label ~= nil and tostring(step.label) or t, t)
  else
    rt.host.send(rt, t, step.state ~= false)
  end
end)

STEPS.open = text_step("open", function(rt, t)
  rt.host.open(t)
end)

STEPS.copy = text_step("copy", function(rt, t)
  rt.host.copy(t)
end)

STEPS.notify = text_step("notify", function(rt, t, step)
  rt.host.notify(t, step.level)
end)

STEPS.close = sync(function(rt)
  rt.host.close(rt)
end)

STEPS.place = text_step("place", function(rt, t)
  if not PLACES[t] then error("place must be chat, panel or popup", 0) end
  rt.host.move(rt, t)
end)

STEPS.focus = text_step("focus", function(rt, t)
  rt.host.focus(rt, t)
end)

STEPS.flash = text_step("flash", function(rt, t, step)
  rt:say(t, step.tone)
end)

STEPS.validate = sync(function(rt)
  local found = require("canvas.expand").problems(rt)
  rt.checking = #found > 0 or nil
  if #found == 1 then error("fix the field marked in red", 0) end
  if #found > 1 then error("fix the " .. #found .. " fields marked in red", 0) end
end)

return M
