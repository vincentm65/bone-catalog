local expr = require("canvas.expr")
local A = require("canvas.actions")
local P = require("canvas.patch")

local Rt = {}
Rt.__index = Rt

local M = {}

local MAX_PASSES = 8
local FLASH_MS = 2600

local function null()
  return bone.json and bone.json.null
end

local function encode(v)
  local ok, s = pcall(bone.json.encode, v)
  if ok then return s end
  return tostring(v)
end

local function global_key(path)
  return tostring(path):match("^global%.(.+)$")
end

local function sorted_keys(t)
  local keys = {}
  for k in pairs(type(t) == "table" and t or {}) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

local SPECIAL = {
  global = function(rt)
    return rt.host.global_get() or {}
  end,
  canvas = function(rt)
    return { id = rt.id, title = rt.title, place = rt.place, width = rt.width }
  end,
  now = function()
    return bone.now()
  end,
}

local function fallback_host(store)
  return {
    send = function() end,
    submit = function() end,
    open = function() end,
    copy = function() end,
    notify = function(text, level) pcall(bone.notify, text, level) end,
    close = function() end,
    move = function() end,
    focus = function() end,
    changed = function() end,
    cwd = function() return "." end,
    emit = function() end,
    global_get = function() return store end,
    global_set = function(path, value) P.set(store, path, value) end,
  }
end

local function wrap_host(host, store)
  local fallback = fallback_host(store)
  host = host or {}
  return setmetatable({}, {
    __index = function(_, k)
      local v = host[k]
      if v ~= nil then return v end
      return fallback[k]
    end,
  })
end

function M.new(spec, host, opts)
  opts = opts or {}
  spec = type(spec) == "table" and spec or {}
  local rt = setmetatable({
    id = spec.id,
    key = opts.key or spec.id,
    title = spec.title or spec.id,
    place = spec.place or "chat",
    spec = spec,
    host = wrap_host(host, {}),
    state = P.copy(type(spec.state) == "table" and spec.state or {}),
    version = 0,
    busy = {},
    errors = {},
    live = false,
    running = {},
    jobs = {},
    watch_last = {},
    watch_values = {},
    watch_tokens = {},
    computing = {},
    cycled = {},
    cache = { version = -1, values = {} },
    watching = 0,
    gen = 0,
    active = false,
    loaded = false,
    notified = false,
  }, Rt)
  for k, v in pairs(opts.state or {}) do
    rt.state[k] = P.copy(v)
  end
  rt.root = { get = function(name) return rt:resolve(name) end }
  return rt
end

function Rt:resolve(name)
  if self.spec.computed and self.spec.computed[name] ~= nil then
    return self:computed(name)
  end
  local v = self.state[name]
  if v ~= nil then
    if v == null() then return nil end
    return v
  end
  local special = SPECIAL[name]
  if special then return special(self) end
  return nil
end

function Rt:uncache()
  self.cache = { version = -1, values = {} }
end

function Rt:computed(name)
  local src = self.spec.computed and self.spec.computed[name]
  if src == nil then return nil end
  if self.cache.version ~= self.version then
    self.cache = { version = self.version, values = {} }
  end
  local hit = self.cache.values[name]
  if hit then return hit.value end
  if self.computing[name] then
    self.cycled[name] = true
    return nil
  end
  self.computing[name] = true
  local v, err
  if type(src) == "string" then
    v, err = self:eval(src)
  else
    v = src
  end
  self.computing[name] = nil
  if self.cycled[name] then
    self.cycled[name] = nil
    err = err or ("computed " .. name .. " depends on itself")
  end
  self.errors["computed." .. name] = err
  self.cache.values[name] = { value = v }
  return v
end

function Rt:scope(locals)
  return expr.scope(locals or {}, self.root)
end

function Rt:eval(src, locals)
  local ok, v, err = pcall(expr.eval, src, self:scope(locals))
  if not ok then return nil, tostring(v) end
  return v, err
end

function Rt:template(str, locals, opts)
  local ok, v, err = pcall(expr.template, str, self:scope(locals), opts)
  if not ok then return nil, tostring(v) end
  return v, err
end

function Rt:get(path)
  local key = global_key(path)
  if key then return P.get(self.host.global_get() or {}, key) end
  return P.get(self.state, path)
end

function Rt:set(path, value)
  local key = global_key(path)
  if key then
    self.host.global_set(key, value)
  else
    P.set(self.state, path, value)
  end
  self.version = self.version + 1
end

function Rt:patch(op)
  if type(op) ~= "table" then return end
  local plain = { state = {}, append = {}, keep = op.keep }
  for k, v in pairs(type(op.state) == "table" and op.state or {}) do
    if global_key(k) then self:set(k, P.copy(v)) else plain.state[k] = v end
  end
  for k, v in pairs(type(op.append) == "table" and op.append or {}) do
    local key = global_key(k)
    if key then
      local scratch = { [key] = P.copy(self:get(k)) }
      P.apply(scratch, { append = { [key] = v }, keep = op.keep })
      self:set(k, scratch[key])
    else
      plain.append[k] = v
    end
  end
  P.apply(self.state, plain)
  if op.title ~= nil then self.title = tostring(op.title) end
  self.version = self.version + 1
end

function Rt:say(text, tone)
  local token = {}
  self.flash_token = token
  self.flash = { text = text, tone = tone or "success", ["until"] = bone.now() + FLASH_MS }
  self:later(FLASH_MS, function()
    if self.flash_token == token then
      self.flash = nil
      self:changed()
    end
  end)
end

function Rt:run(actions, locals, event, done)
  if self.disposed then return end
  self.errors.action = nil
  A.sequence(self, A.as_list(actions), A.env(locals, event), function(err)
    if err ~= nil then
      self.errors.action = tostring(err)
      self:say(tostring(err), "error")
    end
    self:changed()
    if done then done(err) end
  end)
end

function Rt:fire(event, data)
  local actions = self.spec.on and self.spec.on[event]
  if actions == nil then return false end
  self:run(actions, nil, { data = data })
  return true
end

function Rt:changed()
  if self.disposed then return end
  self.version = self.version + 1
  if self.active and self.watching < MAX_PASSES then
    self.watching = self.watching + 1
    local ok, err = pcall(function()
      self:run_watches()
      self:reconcile()
    end)
    if not ok then self.errors.watch = tostring(err) end
    self.watching = self.watching - 1
  end
  self:notify()
end

function Rt:notify()
  if self.notified then return end
  self.notified = true
  bone.defer(0, function()
    self.notified = false
    if self.disposed then return end
    local ok, err = pcall(self.host.changed, self)
    if not ok then self.errors.host = tostring(err) end
  end)
end

function Rt:later(ms, fn)
  local gen = self.gen
  bone.defer(math.max(0, tonumber(ms) or 0), function()
    if gen ~= self.gen or self.disposed then return end
    local ok, err = pcall(fn)
    if not ok then self.errors.defer = tostring(err) end
  end)
end

function Rt:run_watches()
  local watch = self.spec.watch
  if type(watch) ~= "table" then return end
  for _, src in ipairs(sorted_keys(watch)) do
    local v, err = self:eval(src)
    self.errors["watch." .. src] = err
    local key = encode(v)
    if key ~= self.watch_last[src] then
      local old = self.watch_values[src]
      self.watch_last[src] = key
      self.watch_values[src] = v
      self:fire_watch(src, watch[src], v, old)
    end
  end
end

function Rt:fire_watch(src, spec, v, old)
  local event = { value = v, old = old }
  local debounced = type(spec) == "table" and spec.debounce ~= nil
  local body = spec
  if type(spec) == "table" and (debounced or (spec["do"] ~= nil and spec.after == nil)) then
    body = spec["do"]
  end
  if debounced then
    local token = {}
    self.watch_tokens[src] = token
    self:later(tonumber(spec.debounce) or 0, function()
      if self.watch_tokens[src] == token then
        self.watch_tokens[src] = nil
        self:run(body, {}, event)
      end
    end)
  else
    self:run(body, {}, event)
  end
end

function Rt:start_source(name, src)
  local ok, rec = pcall(A.start_source, self, name, src)
  if ok and rec then
    self.errors[name] = nil
    return rec
  end
  self.errors[name] = tostring(rec)
  return { alive = false, stop = function() end }
end

function Rt:gate(name, src)
  if src.when == nil then return true end
  local v, err
  if type(src.when) == "string" then
    v, err = self:eval((src.when:gsub("^%s*{=(.*)}%s*$", "%1")))
  else
    v = src.when
  end
  self.errors["when." .. name] = err
  return expr.truthy(v)
end

function Rt:reconcile()
  if not self.active then return end
  local sources = self.spec.sources
  if type(sources) ~= "table" then return end
  for _, name in ipairs(sorted_keys(sources)) do
    local src = sources[name]
    local want = type(src) == "table" and self:gate(name, src)
    local have = self.running[name]
    if want and not have then
      self.running[name] = self:start_source(name, src)
    elseif not want and have then
      have.stop()
      self.running[name] = nil
    end
  end
  self:count_live()
end

function Rt:count_live()
  self.live = false
  for _, rec in pairs(self.running) do
    if rec.alive then self.live = true end
  end
  for _, rec in pairs(self.jobs) do
    if rec.alive then self.live = true end
  end
end

function Rt:start()
  if self.active or self.disposed then return end
  self.active = true
  for src in pairs(type(self.spec.watch) == "table" and self.spec.watch or {}) do
    local v = self:eval(src)
    self.watch_last[src] = encode(v)
    self.watch_values[src] = v
  end
  local load = self.spec.on and self.spec.on.load
  if not self.loaded then
    self.loaded = true
    if load then self:run(load) end
  end
  self:reconcile()
  self:notify()
end

function Rt:stop()
  if not self.active then return end
  self.active = false
  self.gen = self.gen + 1
  for _, rec in pairs(self.running) do rec.stop() end
  for _, rec in pairs(self.jobs) do rec.stop() end
  self.running, self.jobs = {}, {}
  self.watch_tokens = {}
  self.busy = {}
  self.live = false
end

function Rt:dispose()
  self:stop()
  self.disposed = true
end

return M
