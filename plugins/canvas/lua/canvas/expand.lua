local expr = require("canvas.expr")
local style = require("canvas.style")
local A = require("canvas.actions")

local M = {}
M.components = {}
local expand

local MAX_DEPTH = 24
local MAX_NODES = 4000
local MAX_WORK = 20000
local MAX_SHAPES = 2000
local MAX_POINTS = 4000
local MAX_PROP_DEPTH = 6
local MAX_SHAPE_DEPTH = 8

local KINDS = {
  "col", "row", "stack", "text", "spans", "input", "draw", "image", "markdown", "code",
  "space", "each", "slot", "error",
}

local CONTAINERS = { col = true, row = true, stack = true }

local RESERVED = {
  ["if"] = true, ["else"] = true, ["when"] = true, children = true, blocks = true, use = true, type = true,
}

local RAW = {
  ["do"] = true, view = true, children = true, blocks = true, ["else"] = true, ["then"] = true,
  catch = true, action = true, actions = true,
}

local WEAK = {}
for _, name in ipairs({
  "label", "text", "title", "value", "tone", "items", "columns", "rows", "unit", "prefix", "delta",
  "trend", "steps", "options", "labels", "series", "lines", "keys", "values",
}) do
  WEAK[name] = true
end

local NUMBER_FIELDS = {
  "width", "height", "min_width", "max_width", "min_height", "max_height", "grow", "shrink", "gap",
  "opacity", "animate",
}
local BOOL_FIELDS = { "wrap", "scroll", "bold", "italic", "underline", "strike", "truncate" }
local TEXT_FIELDS = {
  "align", "justify", "tone", "bg", "border", "border_color", "title", "size", "text_align", "tooltip",
  "cursor", "id",
}
local FIELD_KIND = { hover = "hover", padding = "box", margin = "box" }
for _, f in ipairs(NUMBER_FIELDS) do FIELD_KIND[f] = "num" end
for _, f in ipairs(BOOL_FIELDS) do FIELD_KIND[f] = "bool" end
for _, f in ipairs(TEXT_FIELDS) do FIELD_KIND[f] = "text" end

local EVENTS = { on_click = true, on_drag = true, on_hover = true, on_key = true, focusable = true }

local SHAPE_ORDER = { "rect", "line", "circle", "poly", "text", "arc" }
local SHAPES = {
  rect = { nums = { "x", "y", "w", "h" }, opt = { "radius", "width" }, colors = { "fill", "stroke" } },
  line = { nums = { "x1", "y1", "x2", "y2" }, opt = { "width" }, colors = { "color" } },
  circle = { nums = { "x", "y", "r" }, opt = { "width" }, colors = { "fill", "stroke" } },
  poly = { nums = {}, opt = { "width" }, colors = { "color", "fill" } },
  text = { nums = { "x", "y" }, opt = {}, colors = { "color" } },
  arc = { nums = { "x", "y", "r", "from" }, opt = { "width" }, colors = { "color" } },
}

local FORMATS = {
  email = { "^[^%s@]+@[^%s@]+%.[^%s@]+$", "must be an email address" },
  url = { "^https?://[^%s]+$", "must be a link (https://…)" },
  number = { "^%s*[%+%-]?%d*%.?%d+%s*$", "must be a number" },
  integer = { "^%s*[%+%-]?%d+%s*$", "must be a whole number" },
}

local stdlib_loaded = false

local function clamp(v, lo, hi)
  return math.max(lo, math.min(hi, tonumber(v) or lo))
end

local function need(v, err)
  if err ~= nil then error(err, 0) end
  return v
end

local function merge(a, b)
  local out = {}
  for k, v in pairs(a) do out[k] = v end
  for k, v in pairs(b) do out[k] = v end
  return out
end

local function append(out, items)
  for _, n in ipairs(items) do out[#out + 1] = n end
end

local function show(v)
  if v == nil then return "" end
  if type(v) == "table" then
    local ok, s = pcall(bone.json.encode, v)
    if ok then return s end
  end
  return tostring(v)
end

local function as_bool(x)
  if x == nil then return nil end
  if x == "false" then return false end
  return expr.truthy(x)
end

local function T(rt, locals, v)
  if type(v) ~= "string" then return v end
  return need(rt:template(v, locals))
end

local function raw_key(k)
  return type(k) == "string" and (RAW[k] or k:sub(1, 3) == "on_")
end

local function resolve(rt, locals, v, depth)
  if type(v) == "string" then return T(rt, locals, v) end
  if type(v) ~= "table" or depth > MAX_PROP_DEPTH then return v end
  local out = {}
  for k, x in pairs(v) do
    if raw_key(k) then out[k] = x else out[k] = resolve(rt, locals, x, depth + 1) end
  end
  return out
end

local function new_node(kind, key)
  return { kind = kind, key = key, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } }
end

local function error_node(key, msg)
  local n = new_node("error", key)
  n.text = (tostring(msg):gsub("\n.*", "")):sub(1, 240)
  return n
end

local function summary(node)
  local keys = {}
  for k in pairs(node) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  return table.concat(keys, ", ")
end

local function unknown(what)
  if M.stdlib_error then error("stdlib failed to load: " .. M.stdlib_error, 0) end
  error(what, 0)
end

local function fire(rt, actions, locals, event)
  if actions == nil then return rt:changed() end
  local ok, err = pcall(rt.run, rt, actions, locals, event)
  if not ok then
    rt.errors.action = tostring(err)
    rt:changed()
  end
end

local function handler(rt, actions, locals)
  return function(event)
    fire(rt, actions, locals, event)
  end
end

local function on_text(rt, bind, locals, actions)
  return function(text)
    rt:set(bind, text)
    fire(rt, actions, locals, { value = text })
  end
end

local function wire(rt, node, locals, out)
  if node.on_click ~= nil then out.on_click = handler(rt, node.on_click, locals) end
  if node.on_drag ~= nil then out.on_drag = handler(rt, node.on_drag, locals) end
  if node.on_hover ~= nil then
    out.on_hover = function(h) fire(rt, node.on_hover, locals, { hover = h }) end
  end
  if type(node.on_key) == "table" then
    out.on_key = {}
    for k, actions in pairs(node.on_key) do out.on_key[k] = handler(rt, actions, locals) end
  end
  local f = as_bool(T(rt, locals, node.focusable))
  if f ~= nil then
    out.focusable = f
  elseif out.focusable == nil and (out.on_click ~= nil or out.on_key ~= nil) then
    out.focusable = true
  end
  if out.focusable == nil then out.focusable = false end
end

local function number_or_percent(v)
  if v == true then return 1 end
  if v == false then return 0 end
  if type(v) == "number" then return v end
  if type(v) ~= "string" then return nil end
  local n = tonumber(v)
  if n then return n end
  if v:match("^%d+%.?%d*%%$") then return v end
  return nil
end

local function style_value(rt, locals, kind, v)
  if kind == "box" then return style.box(T(rt, locals, v)) end
  if kind == "num" then return number_or_percent(T(rt, locals, v)) end
  if kind == "bool" then return as_bool(T(rt, locals, v)) end
  if kind == "hover" then
    if type(v) ~= "table" then return nil end
    return { bg = T(rt, locals, v.bg), tone = T(rt, locals, v.tone), border_color = T(rt, locals, v.border_color) }
  end
  return T(rt, locals, v)
end

local function base(rt, node, locals, kind, key)
  local out = new_node(kind, key)
  for k, v in pairs(node) do
    local fk = FIELD_KIND[k]
    if fk then out[k] = style_value(rt, locals, fk, v) end
  end
  if type(node.native) == "table" then out.native = node.native end
  return out
end

function M.chars(s)
  local n = 0
  for _ in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
  return n
end

local function problem_of(rt, locals, node, value)
  local s = value == nil and "" or tostring(value)
  local message = T(rt, locals, node.message)
  if s == "" then
    if as_bool(T(rt, locals, node.required)) then return message or "required" end
    return nil
  end
  local min, max = tonumber(node.min_length), tonumber(node.max_length)
  local f = FORMATS[node.format]
  local msg
  if min and M.chars(s) < min then
    msg = ("at least %d characters"):format(min)
  elseif max and M.chars(s) > max then
    msg = ("at most %d characters"):format(max)
  elseif f and not s:match(f[1]) then
    msg = f[2]
  end
  if msg then return message or msg end
  return nil
end

local function spans_of(rt, list, locals)
  list = T(rt, locals, list)
  local out = {}
  for i, s in ipairs(type(list) == "table" and list or {}) do
    if type(s) == "table" then
      out[i] = {
        text = show(T(rt, locals, s.text)), tone = T(rt, locals, s.tone) or T(rt, locals, s.color),
        bold = s.bold, italic = s.italic, underline = s.underline, strike = s.strike, code = s.code,
        link = T(rt, locals, s.link),
      }
    else
      out[i] = { text = show(T(rt, locals, s)) }
    end
  end
  return out
end

local function unwrap(src)
  if type(src) ~= "string" then return src end
  return (src:gsub("^%s*{=(.*)}%s*$", "%1"))
end

local function lookup_path(rt, path, locals)
  local v, err = rt:eval(path, locals)
  if err ~= nil then return rt:get(path) end
  return v
end

local function same(a, b)
  if a == b then return true end
  if a == nil or b == nil then return false end
  return show(a) == show(b)
end

local function when_ok(rt, w, locals)
  if type(w) == "string" then
    local neg = w:sub(1, 1) == "!"
    local t = expr.truthy(lookup_path(rt, neg and w:sub(2) or w, locals))
    if neg then return not t end
    return t
  end
  if type(w) == "table" then
    for k, want in pairs(w) do
      if not same(lookup_path(rt, tostring(k), locals), want) then return false end
    end
    return true
  end
  return expr.truthy(w)
end

local function visible(rt, node, locals)
  if node["if"] ~= nil and not A.cond(rt, node["if"], locals) then return false end
  if node.when ~= nil and not when_ok(rt, node.when, locals) then return false end
  return true
end

local function shape_name(item)
  for _, name in ipairs(SHAPE_ORDER) do
    if item[name] ~= nil then return name end
  end
  return nil
end

local function resolve_shape(rt, item, locals, name)
  local def = SHAPES[name]
  local out = { shape = name, tooltip = T(rt, locals, item.tooltip) }
  for _, f in ipairs(def.nums) do out[f] = tonumber(T(rt, locals, item[f])) or 0 end
  for _, f in ipairs(def.opt) do out[f] = tonumber(T(rt, locals, item[f])) end
  for _, f in ipairs(def.colors) do out[f] = T(rt, locals, item[f]) end
  if name == "text" then
    out.text = show(T(rt, locals, item.text))
    out.align = T(rt, locals, item.align)
  elseif name == "arc" then
    out.to = tonumber(T(rt, locals, item.to)) or 360
  elseif name == "poly" then
    out.points, out.closed = {}, as_bool(T(rt, locals, item.closed)) == true
    local pts = T(rt, locals, item.poly)
    for i, p in ipairs(type(pts) == "table" and pts or {}) do
      if i > MAX_POINTS then break end
      local x, y = p, nil
      if type(p) == "table" then
        x, y = p[1], p[2]
        if x == nil then x = p.x end
        if y == nil then y = p.y end
      end
      out.points[i] = { tonumber(T(rt, locals, x)) or 0, tonumber(T(rt, locals, y)) or 0 }
    end
  end
  if item.on_click ~= nil then out.on_click = handler(rt, item.on_click, locals) end
  return out
end

local function as_items(v)
  if type(v) == "table" and v[1] == nil and next(v) ~= nil then return { v } end
  return type(v) == "table" and v or {}
end

function M.iterate(rt, node, locals)
  local src = node.each
  if type(src) == "string" then src = need(rt:eval(unwrap(src), locals)) end
  local out = {}
  if type(src) ~= "table" then return out end
  local items = {}
  if src[1] == nil and next(src) ~= nil then
    local keys = {}
    for k in pairs(src) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do
      items[i] = { item = { key = tostring(k), value = src[k] }, index = i, key = tostring(k) }
    end
  else
    for i, v in ipairs(src) do items[i] = { item = v, index = i } end
  end
  local as, idx = node.as or "item", node.index or "i"
  local limit = clamp(T(rt, locals, node.limit) or 500, 0, 4000)
  local seen = {}
  for _, it in ipairs(items) do
    if #out >= limit then break end
    local l = merge(locals, { [as] = it.item, [idx] = it.index })
    local id = it.key or it.index
    if node.key ~= nil then
      if type(node.key) == "string" then id = need(rt:eval(unwrap(node.key), l)) else id = node.key end
    end
    id = tostring(id)
    if seen[id] then
      seen[id] = seen[id] + 1
      id = id .. "#" .. seen[id]
    else
      seen[id] = 1
    end
    out[#out + 1] = { locals = l, key = id }
  end
  return out
end

local function expand_shapes(rt, list, locals, out, ctx, depth)
  if depth > MAX_SHAPE_DEPTH then error("shapes nested too deep", 0) end
  for _, item in ipairs(as_items(list)) do
    if type(item) == "table" and visible(rt, item, locals) then
      if item.each ~= nil then
        for _, e in ipairs(M.iterate(rt, item, locals)) do
          expand_shapes(rt, item["do"], e.locals, out, ctx, depth + 1)
        end
      else
        local name = shape_name(item)
        if name then
          ctx.shapes = ctx.shapes + 1
          if ctx.shapes > MAX_SHAPES then error("too many shapes", 0) end
          out[#out + 1] = resolve_shape(rt, item, locals, name)
        end
      end
    end
  end
  return out
end

local function expand_list(rt, list, locals, key, ctx, depth)
  local out = {}
  for i, node in ipairs(list) do
    append(out, expand(rt, node, locals, key .. "/" .. i, ctx, depth))
  end
  return out
end

local function expand_children(rt, v, locals, key, ctx, depth)
  if type(v) ~= "table" then return {} end
  if v[1] == nil then
    if next(v) == nil then return {} end
    return expand(rt, v, locals, key .. "/1", ctx, depth)
  end
  return expand_list(rt, v, locals, key, ctx, depth)
end

local function expand_each(rt, node, locals, key, ctx, depth)
  local out = {}
  for _, e in ipairs(M.iterate(rt, node, locals)) do
    append(out, expand(rt, node["do"], e.locals, key .. "/" .. e.key, ctx, depth))
  end
  if #out == 0 and node.empty ~= nil then
    append(out, expand(rt, node.empty, locals, key .. "/empty", ctx, depth))
  end
  return out
end

local function expand_slot(rt, locals, ctx, depth)
  local slot = locals["$slot"]
  if slot == nil then return {} end
  return expand(rt, slot.nodes, slot.locals, slot.key, ctx, depth)
end

local function lookup(rt, name)
  local own = type(rt.spec.components) == "table" and rt.spec.components[name]
  if type(own) == "table" then return own end
  return M.components[name]
end

local function declared(def)
  local set = {}
  local props = type(def.props) == "table" and def.props or {}
  if props[1] ~= nil then
    for _, p in ipairs(props) do set[p] = true end
  else
    for k in pairs(props) do set[k] = true end
  end
  if def.main ~= nil then set[def.main] = true end
  for k in pairs(type(def.own) == "table" and def.own or {}) do set[k] = true end
  return set
end

local function prop_list(def)
  local out = {}
  local props = type(def.props) == "table" and def.props or {}
  if props[1] ~= nil then
    for _, p in ipairs(props) do out[#out + 1] = { name = p } end
  else
    for k, v in pairs(props) do out[#out + 1] = { name = k, default = v } end
  end
  return out
end

local function pass(rt, locals, k, v)
  if raw_key(k) then return v end
  return resolve(rt, locals, v, 0)
end

local function build_props(rt, node, locals, def, name, main)
  local props = {}
  for k, v in pairs(node) do
    if not RESERVED[k] and not (main ~= nil and k == name) then props[k] = pass(rt, locals, k, v) end
  end
  if node.key ~= nil then props.key = T(rt, locals, node.key) end
  if def.main ~= nil and main ~= nil and not (main == true and node[def.main] ~= nil) then props[def.main] = pass(rt, locals, def.main, main) end
  if props.on_click == nil and props.action ~= nil then props.on_click = props.action end
  for _, p in ipairs(prop_list(def)) do
    if props[p.name] == nil then props[p.name] = p.default end
  end
  return props
end

local function as_children(v)
  if type(v) ~= "table" then return {} end
  if v[1] ~= nil then return v end
  if next(v) == nil then return {} end
  return { v }
end

local function decorate(rt, node, locals, out, def, name)
  local own = declared(def)
  own[name] = true
  local sub = {}
  for k, v in pairs(node) do
    if not own[k] and not RESERVED[k] and (FIELD_KIND[k] or EVENTS[k]) then sub[k] = v end
  end
  for k, v in pairs(sub) do
    local fk = FIELD_KIND[k]
    if fk then out[k] = style_value(rt, locals, fk, v) end
  end
  if out.focusable == false and sub.focusable == nil and (sub.on_click ~= nil or sub.on_key ~= nil) then
    out.focusable = nil
  end
  wire(rt, sub, locals, out)
end

local function component_call(rt, node, locals, key, ctx, depth, name, main)
  local def = lookup(rt, name)
  if def == nil then unknown("unknown component " .. tostring(name)) end
  local props = build_props(rt, node, locals, def, name, main)
  local children = as_children(node.children or node.blocks)
  local inner = merge(locals, props)
  inner["$slot"] = { nodes = children, locals = locals, key = key .. "/children" }
  local out
  if def.render ~= nil then
    local built = def.render(props, {
      rt = rt, key = key, width = ctx.width, children = children, scope = rt:scope(inner),
      eval = function(src) return rt:eval(src, inner) end, state = rt.state,
    })
    out = expand(rt, built, inner, key, ctx, depth + 1)
  elseif def.view ~= nil then
    out = expand(rt, def.view, inner, key, ctx, depth + 1)
  else
    error("component " .. tostring(name) .. " has no view", 0)
  end
  if #out == 1 and out[1].kind ~= "error" then decorate(rt, node, locals, out[1], def, name) end
  return out
end

local function shorthand(rt, node)
  local names, seen = {}, {}
  local function scan(tbl)
    for name in pairs(tbl) do
      if type(name) == "string" and node[name] ~= nil and not seen[name] and lookup(rt, name) ~= nil then
        seen[name] = true
        names[#names + 1] = name
      end
    end
  end
  scan(type(rt.spec.components) == "table" and rt.spec.components or {})
  scan(M.components)
  if #names == 0 then return nil end
  table.sort(names)
  if #names == 1 then return names[1] end
  local picked = {}
  for _, c in ipairs(names) do
    local owned = false
    for _, o in ipairs(names) do
      if o ~= c and declared(lookup(rt, o))[c] then owned = true end
    end
    if not owned then picked[#picked + 1] = c end
  end
  if #picked == 0 then picked = names end
  local strong = {}
  for _, c in ipairs(picked) do
    if not WEAK[c] then strong[#strong + 1] = c end
  end
  if #strong > 0 then picked = strong end
  return picked[1]
end

local function find_kind(rt, node)
  if type(node.type) == "string" then
    if CONTAINERS[node.type] and lookup(rt, node.type) == nil then return node.type end
    return "component", node.type, nil
  end
  if node.use ~= nil then return "component", tostring(node.use), nil end
  for _, k in ipairs(KINDS) do
    if node[k] ~= nil then return k end
  end
  local name = shorthand(rt, node)
  if name then return "component", name, node[name] end
  return nil
end

local function claim(ctx, key)
  ctx.count = ctx.count + 1
  if ctx.count <= MAX_NODES then return nil end
  if ctx.count == MAX_NODES + 1 then return { error_node(key, "too many nodes") } end
  return {}
end

local function element(rt, node, locals, kind, key, ctx, depth)
  local over = claim(ctx, key)
  if over then return over end
  local out = base(rt, node, locals, kind, key)
  if CONTAINERS[kind] then
    local list = node[kind]
    if list == nil then list = node.children or node.blocks end
    local parent = ctx.width
    local w = out.width or parent
    if type(w) == "string" then w = parent * tonumber(w:sub(1, -2)) / 100 end
    if not out.width then w = w - out.margin[2] - out.margin[4] end
    local cap = out.max_width
    if type(cap) == "string" then cap = parent * tonumber(cap:sub(1, -2)) / 100 end
    if cap then w = math.min(w, cap) end
    w = math.max(1, math.floor(w - out.padding[2] - out.padding[4] - (out.border and 2 or 0)))
    local minimum = kind == "row" and tonumber(T(rt, locals, node.min_item_width))
    if kind == "row" and type(list) == "table" and #list > 0 then
      local count, gap = #list, tonumber(out.gap) or 0
      if minimum then
        local fit = math.max(1, math.floor((w + gap) / math.max(1, minimum + gap)))
        count = math.min(count, fit)
        for _, item in ipairs(list) do
          if type(item) == "table" and item.each then count = fit break end
        end
        out.wrap, out.align = true, out.align or "stretch"
      end
      w = math.max(1, math.floor((w + gap) / count - gap))
    end
    ctx.width = w
    out.children = expand_children(rt, list, locals, key, ctx, depth + 1)
    ctx.width = parent
    if minimum then
      for _, child in ipairs(out.children) do
        child.width = child.width or math.max(1, w - child.margin[2] - child.margin[4])
        child.grow = child.grow or 1
      end
    end
  elseif kind == "text" then
    out.spans = { { text = show(T(rt, locals, node.text)) } }
  elseif kind == "spans" then
    out.spans = spans_of(rt, node.spans, locals)
    if node.on_click == nil and rt.host and rt.host.open then
      for _, span in ipairs(out.spans) do
        local url = span.link
        if type(url) == "string" and url ~= "" then
          out.tooltip = out.tooltip or url
          out.on_click = function() rt.host.open(url) end
          break
        end
      end
    end
  elseif kind == "input" then
    local bind = tostring(T(rt, locals, node.input))
    local v = rt:get(bind)
    out.bind, out.value = bind, show(v)
    out.placeholder = T(rt, locals, node.placeholder)
    out.multiline = as_bool(T(rt, locals, node.multiline))
    out.password = as_bool(T(rt, locals, node.password))
    if rt.checking then out.problem = problem_of(rt, locals, node, v) end
    out.on_change = on_text(rt, bind, locals, node.on_change)
    if node.on_submit ~= nil then out.on_submit = on_text(rt, bind, locals, node.on_submit) end
    if node.focusable == nil then out.focusable = true end
  elseif kind == "draw" then
    out.shapes = expand_shapes(rt, node.draw, locals, {}, ctx, 0)
  elseif kind == "image" then
    out.src, out.alt = show(T(rt, locals, node.image)), T(rt, locals, node.alt)
  elseif kind == "markdown" then
    out.text = show(T(rt, locals, node.markdown))
  elseif kind == "code" then
    out.text, out.lang = show(T(rt, locals, node.code)), T(rt, locals, node.lang)
  elseif kind == "space" then
    local sp = T(rt, locals, node.space)
    out.space = sp == true and true or tonumber(sp) or 0
  elseif kind == "error" then
    out.text = show(T(rt, locals, node.error))
  end
  wire(rt, node, locals, out)
  return { out }
end

local function expand_one(rt, node, locals, key, ctx, depth)
  if type(node) == "string" then node = { text = node } end
  if type(node) ~= "table" then error("a node must be an object", 0) end
  if not visible(rt, node, locals) then
    if node["else"] == nil then return {} end
    return expand(rt, node["else"], locals, key .. "/else", ctx, depth + 1)
  end
  if node.key ~= nil and node.each == nil then key = show(T(rt, locals, node.key)) end
  local kind, name, main = find_kind(rt, node)
  if kind == nil then unknown("unknown node (" .. summary(node) .. ")") end
  if kind == "component" then return component_call(rt, node, locals, key, ctx, depth, name, main) end
  if kind == "each" then return expand_each(rt, node, locals, key, ctx, depth) end
  if kind == "slot" then return expand_slot(rt, locals, ctx, depth) end
  return element(rt, node, locals, kind, key, ctx, depth)
end

function expand(rt, node, locals, key, ctx, depth)
  if node == nil then return {} end
  if type(node) == "table" then
    if node[1] ~= nil then return expand_list(rt, node, locals, key, ctx, depth) end
    if next(node) == nil then return {} end
  end
  if depth > MAX_DEPTH then return { error_node(key, "nested too deep") } end
  ctx.work = ctx.work + 1
  if ctx.work > MAX_WORK then
    if ctx.work == MAX_WORK + 1 then return { error_node(key, "too much to draw") } end
    return {}
  end
  local ok, out = pcall(expand_one, rt, node, locals, key, ctx, depth)
  if ok then return out end
  return { error_node(key, out) }
end

local function load_stdlib()
  if stdlib_loaded then return end
  stdlib_loaded = true
  local ok, lib = pcall(require, "canvas.stdlib")
  if not ok then
    M.stdlib_error = tostring(lib)
    return
  end
  if type(lib) ~= "table" then return end
  for name, def in pairs(lib) do
    if M.components[name] == nil then M.components[name] = def end
  end
end

function M.tree(rt, opts)
  opts = opts or {}
  load_stdlib()
  rt.width = opts.width or rt.width
  if rt.uncache then rt:uncache() end
  local view = rt.spec.view
  if type(view) ~= "table" or view[1] == nil then view = { view } end
  local ctx = { count = 0, work = 0, shapes = 0, width = rt.width or 80 }
  local root = new_node("col", "root")
  root.children = expand_list(rt, view, {}, "root", ctx, 0)
  return root
end

local function collect(nodes, found)
  for _, n in ipairs(nodes) do
    if n.problem ~= nil then found[#found + 1] = { key = n.key, text = n.problem } end
    if n.children then collect(n.children, found) end
  end
  return found
end

function M.problems(rt)
  local prev = rt.checking
  rt.checking = true
  local ok, root = pcall(M.tree, rt, { width = rt.width })
  rt.checking = prev
  if not ok then error(root, 0) end
  return collect(root.children, {})
end

return M
