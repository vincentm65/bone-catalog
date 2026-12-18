local P = require("canvas.patch")
local expr = require("canvas.expr")

local MAX_BYTES = 512 * 1024
local MAX_NODES = 2000
local MAX_DEPTH = 24
local PLACES = { chat = true, panel = true, popup = true }
local NODE_FIELDS = { col = true, row = true, stack = true, draw = true, ["do"] = true, ["else"] = true, empty = true, children = true }
local STEPS = {
  set = true, toggle = true, add = true, push = true, remove = true, unset = true, run = true, stream = true,
  stop = true, refresh = true, after = true, ["if"] = true, call = true, emit = true, send = true, open = true,
  copy = true, notify = true, close = true, place = true, focus = true, flash = true, validate = true,
}
local STEP_OPTIONS = {
  into = true, as = true, busy = true, ["then"] = true, catch = true, timeout = true, try = true, name = true,
  append = true, keep = true, on_line = true, data = true, args = true, level = true, tone = true, ["do"] = true,
  ["else"] = true, state = true,
}
local STEP_CHILDREN = { ["then"] = true, catch = true, on_line = true, ["do"] = true, ["else"] = true }


local function size_error(value)
  local encoded_ok, s = pcall(bone.json.encode, value)
  if not encoded_ok then return "the canvas could not be encoded" end
  if #s > MAX_BYTES then return "the canvas is too large (over 512 KB); show less data" end
end

local function check_expr(src, path)
  if type(src) == "boolean" or type(src) == "number" then return nil end
  if type(src) ~= "string" then return path .. " must be an expression (text)" end
  local err = expr.check(src)
  if err then return path .. ": " .. tostring(err) end
end

local function template_error(s, path)
  local i = 1
  while true do
    local a = s:find("{=", i, true)
    if not a then return nil end
    if s:sub(a - 1, a - 1) == "\\" then
      i = a + 2
    else
      local depth, j = 1, a + 2
      while j <= #s and depth > 0 do
        local c = s:sub(j, j)
        if c == "{" then depth = depth + 1 elseif c == "}" then depth = depth - 1 end
        j = j + 1
      end
      if depth > 0 then return path .. ": unclosed {= in a template" end
      local err = expr.check(s:sub(a + 2, j - 2))
      if err then return path .. ": " .. tostring(err) end
      i = j
    end
  end
end

local function check_strings(v, path)
  if type(v) == "string" then return template_error(v, path) end
  if type(v) == "table" then
    for k, x in pairs(v) do
      local err = check_strings(x, path .. "." .. tostring(k))
      if err then return err end
    end
  end
end

local walk_actions
local walk_node

local function walk_step(st, path)
  if type(st) ~= "table" or st[1] ~= nil then return path .. " must be an action object" end
  local kind
  for k in pairs(st) do
    if STEPS[k] then
      if kind then return path .. " has two steps (" .. kind .. " and " .. k .. "): one per object" end
      kind = k
    elseif not STEP_OPTIONS[k] then
      return path .. ": unknown step '" .. tostring(k) .. "'"
    end
  end
  if not kind then return path .. " needs a step (set, toggle, add, push, remove, unset, run, stream, stop, refresh, after, if, call, emit, send, open, copy, notify, close, place, focus, flash or validate)" end
  for k, v in pairs(st) do
    local p = path .. "." .. tostring(k)
    local err
    if k == "if" then
      err = check_expr(v, p)
    elseif STEP_CHILDREN[k] then
      err = walk_actions(v, p)
    else
      err = check_strings(v, p)
    end
    if err then return err end
  end
end

function walk_actions(acts, path)
  if type(acts) ~= "table" then return path .. " must be an action or a list of actions" end
  if acts[1] == nil then
    if next(acts) == nil then return nil end
    return walk_step(acts, path)
  end
  for i, st in ipairs(acts) do
    local err = walk_step(st, path .. "[" .. i .. "]")
    if err then return err end
  end
end

local function walk_field(k, x, n, path, depth, ctx)
  if k == "if" or k == "each" then return check_expr(x, path) end
  if k == "key" and n.each ~= nil then return check_expr(x, path) end
  if NODE_FIELDS[k] then return walk_node(x, path, depth, ctx) end
  if k == "on_key" and type(x) == "table" then
    for name, acts in pairs(x) do
      local err = walk_actions(acts, path .. "." .. tostring(name))
      if err then return err end
    end
    return nil
  end
  if type(k) == "string" and k:sub(1, 3) == "on_" then return walk_actions(x, path) end
  return check_strings(x, path)
end

function walk_node(v, path, depth, ctx)
  if type(v) ~= "table" then return path .. " must be a node or a list of nodes" end
  if v[1] ~= nil then
    for i, item in ipairs(v) do
      local err = walk_node(item, path .. "[" .. i .. "]", depth, ctx)
      if err then return err end
    end
    return nil
  end
  ctx.count = ctx.count + 1
  if ctx.count > MAX_NODES then return path .. ": too many nodes (at most " .. MAX_NODES .. ")" end
  if depth > MAX_DEPTH then return path .. ": nested too deeply (at most " .. MAX_DEPTH .. " levels)" end
  for k, x in pairs(v) do
    local err = walk_field(k, x, v, path .. "." .. tostring(k), depth + 1, ctx)
    if err then return err end
  end
end

local function check_sources(list)
  for name, s in pairs(list) do
    local path = "sources." .. tostring(name)
    if type(s) ~= "table" then return path .. " must be an object" end
    local kinds = (s.run ~= nil and 1 or 0) + (s.stream ~= nil and 1 or 0) + (s["do"] ~= nil and 1 or 0)
    if kinds ~= 1 then return path .. " needs one of run, stream or do" end
    if s.every ~= nil and type(s.every) ~= "number" then return path .. ".every must be a number" end
    if s.when ~= nil then
      local err = check_expr(s.when, path .. ".when")
      if err then return err end
    end
    if s["do"] ~= nil then
      local err = walk_actions(s["do"], path .. ".do")
      if err then return err end
    end
    for _, k in ipairs({ "run", "stream" }) do
      if s[k] ~= nil then
        if type(s[k]) ~= "string" then return path .. "." .. k .. " must be a command" end
        local err = check_strings(s[k], path .. "." .. k)
        if err then return err end
      end
    end
  end
end

local function check_watch(list)
  for src, acts in pairs(list) do
    local path = "watch." .. tostring(src)
    local err = check_expr(src, path)
    if err then return err end
    if type(acts) == "table" and acts["do"] ~= nil then
      if acts.debounce ~= nil and type(acts.debounce) ~= "number" then return path .. ".debounce must be a number of ms" end
      err = walk_actions(acts["do"], path .. ".do")
    else
      err = walk_actions(acts, path)
    end
    if err then return err end
  end
end

local function check_spec(args)
  local err = size_error(args)
  if err then return err end
  if args.place ~= nil and not PLACES[args.place] then return "place must be chat, panel or popup" end
  if args.title ~= nil and type(args.title) ~= "string" then return "title must be text" end
  for _, field in ipairs({ "state", "computed", "sources", "watch", "on", "components" }) do
    if args[field] ~= nil and type(args[field]) ~= "table" then return field .. " must be an object" end
  end
  for name, src in pairs(args.computed or {}) do
    err = check_expr(src, "computed." .. tostring(name))
    if err then return err end
  end
  err = check_sources(args.sources or {})
  if err then return err end
  err = check_watch(args.watch or {})
  if err then return err end
  for name, acts in pairs(args.on or {}) do
    err = walk_actions(acts, "on." .. tostring(name))
    if err then return err end
  end
  local ctx = { count = 0 }
  for name, c in pairs(args.components or {}) do
    local path = "components." .. tostring(name)
    if type(c) ~= "table" or c.view == nil then return path .. " needs a view" end
    err = walk_node(c.view, path .. ".view", 1, ctx)
    if err then return err end
  end
  if args.view ~= nil then return walk_node(args.view, "view", 1, ctx) end
end

local function check_patch(args)
  if args.state ~= nil and type(args.state) ~= "table" then return "state must be an object" end
  if args.append ~= nil and type(args.append) ~= "table" then return "append must be an object" end
  if args.title ~= nil and type(args.title) ~= "string" then return "title must be text" end
  return size_error(args)
end

local function check_id(args)
  if type(args.id) ~= "string" or not args.id:match("^[%w_.%-]+$") or #args.id > 64 then
    return "id must be 1-64 letters, digits, _ . or -"
  end
end

local function check(args)
  local err = check_id(args)
  if err then return err end
  if args.read then return nil end
  if args.emit ~= nil then
    if type(args.emit) ~= "string" or args.emit == "" then return "emit must be an event name" end
    if args.data ~= nil and type(args.data) ~= "table" then return "data must be an object" end
    return nil
  end
  if P.is_patch(args) then return check_patch(args) end
  if args.view == nil then return "view is required (or give state or append to update a canvas)" end
  return check_spec(args)
end

local function open_app(saved, args)
  local spec = P.copy(saved)
  for k, v in pairs(args) do
    if k ~= "state" and k ~= "app" and k ~= "id" and v ~= nil then spec[k] = v end
  end
  spec.id = args.id or args.app
  spec.app = nil
  spec.state = P.copy(saved.state or {})
  for k, v in pairs(type(args.state) == "table" and args.state or {}) do spec.state[k] = P.copy(v) end
  return spec
end

return { check = check, spec = check_spec, open = open_app }
