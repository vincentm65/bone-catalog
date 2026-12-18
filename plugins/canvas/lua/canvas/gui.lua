local style = require("canvas.style")

local G = {}

local CW, CH, VERT = style.CELL_W, style.CELL_H, 6

local okStyle, nodeStyle = pcall(require, "bone.nodes.style")
local S = okStyle and nodeStyle or {
  size = { micro = 11, small = 12, caption = 13, body = 13, lead = 15, title = 20 },
  radius = { sm = 6, md = 8, lg = 8, xl = 14 },
}
local MOTION = S.motion or { fast = 120, base = 150, slow = 200 }
local SPACE = S.space or { xs = 2, sm = 4, md = 8, lg = 12, xl = 16 }

local okWidgets, W = pcall(require, "bone.nodes.widgets")
if not (okWidgets and type(W) == "table" and type(W.segmented) == "function" and type(W.switch) == "function") then
  W = nil
end

local BORDER = {
  round = { border = 1, radius = "lg" },
  single = { border = 1, radius = 2 },
  heavy = { border = 2, radius = 2 },
  double = { border = 1, radius = 3, double = true },
  dashed = { border = 1, radius = 2, border_style = "dashed" },
}

local function num(v)
  return type(v) == "number"
end

local function clamp01(v)
  return math.max(0, math.min(1, v))
end

local function tint()
  if S.hover then
    return S.hover()
  end
  return "#ffffff0a"
end

local function gid(c, n)
  return "canvas:" .. tostring(c.rt.key) .. ":" .. tostring(n.key)
end

local function find_id(n, want, depth)
  depth = depth or 0
  if type(n) ~= "table" or depth > 64 then return nil end
  if n.id == want then return n end
  for _, ch in ipairs(type(n.children) == "table" and n.children or {}) do
    local hit = find_id(ch, want, depth + 1)
    if hit then return hit end
  end
end

local function color(v)
  if v == nil then
    return nil
  end
  return style.group(v)
end

local function hex(name, field)
  local g = name ~= nil and style.group(name) or nil
  for _ = 1, 8 do
    if type(g) ~= "string" then
      return nil
    end
    if g:sub(1, 1) == "#" then
      return g
    end
    local h = bone.hl.get(g)
    if type(h) ~= "table" then
      return g
    end
    if h[field or "fg"] then
      return h[field or "fg"]
    end
    g = h.link
  end
  return nil
end

local function rgba(c)
  local r, g, b, a = tostring(c):match("^#(%x%x)(%x%x)(%x%x)(%x?%x?)$")
  if not r then
    return nil
  end
  return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), a ~= "" and tonumber(a, 16) or 255 }
end

local function mix(a, b, t)
  local pa, pb = rgba(a), rgba(b)
  if not pa or not pb then
    return b
  end
  local out = {}
  for i = 1, 4 do
    out[i] = math.floor(pa[i] + (pb[i] - pa[i]) * t + 0.5)
  end
  return string.format("#%02x%02x%02x%02x", out[1], out[2], out[3], out[4])
end

local function alpha(tone, aa, fallback)
  local h = hex(tone)
  if h and h:match("^#%x%x%x%x%x%x$") then
    return h .. aa
  end
  return fallback
end

local function ink_on(tone)
  local p = rgba(hex(tone) or "")
  if not p then
    return "#ffffff"
  end
  return (0.299 * p[1] + 0.587 * p[2] + 0.114 * p[3]) > 150 and "#111111" or "#ffffff"
end

local function rect(id)
  local ok, r = pcall(bone.gui.rect, id)
  if ok and type(r) == "table" then
    return r
  end
  return {}
end

local function place(v, total, per)
  if num(total) then
    return string.format("%.3f%%", v / total * 100)
  end
  return v * per
end

local function sized(v, per)
  if num(v) then
    return v * per
  end
  return v
end

local function sides(p)
  if type(p) ~= "table" or ((p[1] or 0) == 0 and (p[2] or 0) == 0 and (p[3] or 0) == 0 and (p[4] or 0) == 0) then
    return nil
  end
  return { (p[1] or 0) * VERT, (p[2] or 0) * CW, (p[3] or 0) * VERT, (p[4] or 0) * CW }
end

local function fsize(v)
  if v == nil or num(v) then
    return v
  end
  return S.size[v] or tonumber(v)
end

local function spans(list)
  local out = {}
  for i, sp in ipairs(list or {}) do
    local url = type(sp.link) == "string" and sp.link ~= ""
    out[i] = {
      text = sp.text, color = color(sp.tone) or (url and "MdLink") or nil,
      bold = sp.bold, italic = sp.italic, strike = sp.strike, code = sp.code,
      link = (sp.underline or url or sp.link == true) and true or nil,
    }
  end
  return out
end

local function hover(h)
  if type(h) ~= "table" then
    return nil
  end
  return { bg = h.bg and (hex(h.bg, "bg") or hex(h.bg)), color = color(h.tone), border_color = color(h.border_color) }
end

local function common(c, n, dir)
  local box = {
    width = sized(n.width, CW), height = sized(n.height, CH),
    min_width = sized(n.min_width, CW), max_width = sized(n.max_width, CW),
    min_height = sized(n.min_height, CH), max_height = sized(n.max_height, CH),
    grow = n.grow, shrink = n.shrink,
    padding = sides(n.padding), margin = sides(n.margin),
    align = n.align, justify = n.justify,
    flex_wrap = (n.wrap and dir == "row") or nil,
    overflow = n.scroll and "scroll" or nil,
    bg = n.bg and (hex(n.bg, "bg") or hex(n.bg)), color = color(n.tone),
    bold = n.bold, italic = n.italic, strike = n.strike,
    size = fsize(n.size), text_align = n.text_align,
    opacity = n.opacity, cursor = n.cursor, tooltip = n.tooltip,
    hover = hover(n.hover),
    transition = n.animate or (n.hover and MOTION.fast) or nil,
    id = n.animate and gid(c, n) or nil,
  }
  if num(n.gap) then
    if dir == "row" then
      box.gap = n.gap * CW
      box.row_gap = n.wrap and n.gap * VERT or nil
    else
      box.gap = n.gap * VERT
    end
  end
  local b = BORDER[n.border == true and "single" or n.border]
  if b then
    box.border, box.border_style = b.border, b.border_style
    box.radius = num(b.radius) and b.radius or S.radius[b.radius]
    box.border_color = color(n.border_color) or "PromptBorder"
    local pad = box.padding or { 0, 0, 0, 0 }
    box.padding = { math.max(pad[1], 4), pad[2], math.max(pad[3], 4), pad[4] }
    if b.double then
      box.outline = { width = 1, color = box.border_color, offset = 2 }
    end
  end
  box.radius = box.radius or (box.bg and S.radius.md) or nil
  return box
end

local function guard(c, fn)
  if not fn then
    return nil
  end
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then
      c.rt.errors = c.rt.errors or {}
      c.rt.errors.gui = tostring(err)
      bone.gui.invalidate()
    end
  end
end

local function spot(id, n, x, y)
  local r = rect(id)
  local w = r.w or (num(n.width) and n.width * CW) or 0
  local h = r.h or (num(n.height) and n.height * CH) or 0
  return {
    x = x / CW, y = y / CH, w = w / CW, h = h / CH,
    fx = w > 0 and x / w or 0, fy = h > 0 and y / h or 0,
  }
end

local function pinned(e)
  e.fx, e.fy = clamp01(e.fx), clamp01(e.fy)
  e.x, e.y = e.fx * e.w, e.fy * e.h
  return e
end

local function wire(c, n, box)
  local id = gid(c, n)
  if n.on_click then
    box.id, box.cursor = id, box.cursor or "pointer"
    box.on_click = guard(c, function(p)
      n.on_click(spot(id, n, p.x, p.y))
    end)
  end
  if n.on_drag then
    box.id = id
    box.on_drag = guard(c, function(p)
      local r = rect(id)
      n.on_drag(pinned(spot(id, n, p.x - (r.x or 0), p.y - (r.y or 0))))
    end)
    if not n.on_click then
      box.on_press = guard(c, function(p)
        n.on_drag(pinned(spot(id, n, p.x, p.y)))
      end)
    end
  end
  if n.scroll then
    box.id = id
  end
  if n.on_hover then
    box.on_hover = guard(c, function(h)
      n.on_hover(h and true or false)
    end)
  end
  if type(n.on_key) == "table" then
    box.on_key = function(k)
      local h = n.on_key[k]
      if h then
        guard(c, h)({ key = k })
        return true
      end
    end
  end
  local default = n.on_click ~= nil or n.on_key ~= nil
  if n.focusable ~= nil and n.focusable ~= default then
    box.focusable = n.focusable
  end
  return box
end

local function error_node(msg)
  return { spans = { { text = "canvas: " .. tostring(msg), color = "ErrorMsg" } }, size = S.size.small }
end

local function signature(v)
  if type(v) == "function" then
    return ""
  end
  if type(v) ~= "table" then
    return tostring(v)
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for i, k in ipairs(keys) do
    parts[i] = tostring(k) .. "=" .. signature(v[k])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function ease(t)
  if t <= 0 then
    return 0
  end
  if t >= 1 then
    return 1
  end
  return 1 - (1 - t) ^ 3
end

local function lerp(a, b, t)
  if a == b then
    return b
  end
  if type(a) == "number" and type(b) == "number" then
    return a + (b - a) * t
  end
  if type(a) == "string" and type(b) == "string" then
    return mix(a, b, t)
  end
  if type(a) == "table" and type(b) == "table" and #a == #b then
    local out = {}
    for i = 1, #b do
      out[i] = lerp(a[i], b[i], t)
    end
    return out
  end
  return b
end

local function frame(st, now)
  local t = ease((now - st.at) / st.ms)
  local out = {}
  for i, s in ipairs(st.to) do
    local from = st.from[i]
    if not from or from.shape ~= s.shape then
      out[i] = s
    else
      local item = {}
      for k, v in pairs(s) do
        item[k] = lerp(from[k], v, t)
      end
      out[i] = item
    end
  end
  return out
end

local function track(c, key, shapes, ms)
  local now = bone.now()
  local sig = signature(shapes)
  local st = c.ui.draws[key]
  if not st then
    st = { at = now, ms = ms, from = shapes, to = shapes, sig = sig }
    c.ui.draws[key] = st
  elseif st.sig ~= sig then
    st.from = frame(st, now)
    st.at, st.ms, st.to, st.sig = now, ms, shapes, sig
  end
  return st, st.from ~= st.to and now < st.at + st.ms
end

local function bake(list)
  local out = {}
  for i, s in ipairs(list) do
    local b = {}
    for k, v in pairs(s) do
      b[k] = v
    end
    for _, f in ipairs({ "fill", "stroke", "color" }) do
      if s[f] ~= nil then
        b[f] = hex(s[f])
      end
    end
    out[i] = b
  end
  return out
end

local function bounds(s)
  if s.shape == "rect" then
    return math.min(s.x, s.x + s.w), math.min(s.y, s.y + s.h), math.max(s.x, s.x + s.w), math.max(s.y, s.y + s.h)
  end
  if s.shape == "line" then
    return math.min(s.x1, s.x2), math.min(s.y1, s.y2), math.max(s.x1, s.x2), math.max(s.y1, s.y2)
  end
  if s.shape == "poly" then
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _, p in ipairs(s.points or {}) do
      x0, y0 = math.min(x0, p[1]), math.min(y0, p[2])
      x1, y1 = math.max(x1, p[1]), math.max(y1, p[2])
    end
    if x0 > x1 then
      return 0, 0, 1, 1
    end
    return x0, y0, x1, y1
  end
  if s.shape == "text" then
    local w = select(2, s.text:gsub("[^\128-\191]", ""))
    local x0 = s.align == "center" and s.x - w / 2 or s.align == "right" and s.x - w or s.x
    return x0, s.y, x0 + w, s.y + 1
  end
  return s.x - s.r, s.y - s.r, s.x + s.r, s.y + s.r
end

local function stroke_width(s)
  if num(s.width) and s.width > 0 then
    return s.width
  end
  return 2
end

local function arrow(s, kx, ky, D)
  local c = s.color or hex("Dim")
  local x, y = s.x * kx, (s.y + 0.5) * ky
  local pts
  if s.text == "▼" then
    local tip = (s.y + 1) * ky - 2
    pts = { { x, tip }, { x - 4.5, tip - 8 }, { x + 4.5, tip - 8 } }
  else
    pts = { { x + 1, y }, { x + 9, y - 4.5 }, { x + 9, y + 4.5 } }
  end
  return D.polyline({ points = pts, closed = true, fill = c, color = c, width = 1 })
end

local function shape_px(s, kx, ky, D, soft)
  local k = math.min(kx, ky)
  local flow = soft and soft.kind == "flow"
  if s.shape == "rect" then
    local fill, line = s.fill, s.stroke
    if not fill and not line then
      line = hex("Accent")
    end
    local x, y, w, h = s.x, s.y, s.w, s.h
    if w < 0 then
      x, w = x + w, -w
    end
    if h < 0 then
      y, h = y + h, -h
    end
    local px, py, pw, ph, radius = x * kx, y * ky, w * kx, h * ky, (s.radius or 0) * k
    local width = line and 1.5 or nil
    if soft then
      if flow and line and not fill then
        fill = line:match("^#%x%x%x%x%x%x$") and line .. "1c" or nil
        radius, width = 8, line == hex("Accent") and 2 or 1.2
        py, ph = py + 3, ph - 6
      elseif soft.kind == "heat" then
        px, py, pw, ph, radius = px + 1, py + 1, pw - 2, ph - 2, 2
      else
        radius = math.max(radius, math.min(3, pw / 3, ph / 3))
        if soft.kind == "bar" then
          py, ph = py + 2, ph - 4
        end
      end
    end
    return D.rect({ x = px, y = py, w = pw, h = ph, radius = radius, fill = fill, stroke = line, width = width })
  end
  if s.shape == "line" then
    local c, width = s.color or hex("Accent"), stroke_width(s)
    if soft and c == hex("Dim") then
      c, width = alpha("Dim", "40", c), 1
    end
    return D.line({ x1 = s.x1 * kx, y1 = s.y1 * ky, x2 = s.x2 * kx, y2 = s.y2 * ky, color = c, width = width })
  end
  if s.shape == "circle" then
    local fill, line = s.fill, s.stroke
    if not fill and not line then
      line = hex("Accent")
    end
    return D.circle({ x = s.x * kx, y = s.y * ky, r = s.r * k, fill = fill, stroke = line,
      width = line and 1.5 or nil })
  end
  if s.shape == "poly" then
    local pts = {}
    for i, p in ipairs(s.points or {}) do
      pts[i] = { p[1] * kx, p[2] * ky }
    end
    local line = s.color or (not s.fill and hex("Accent")) or "transparent"
    local fill, width = s.fill, stroke_width(s)
    if soft and soft.kind == "area" and fill and fill:match("^#%x%x%x%x%x%x$") then
      fill = fill .. "40"
    end
    if flow and line == hex("Dim") then
      line, width = alpha("Dim", "99", line), 1.5
    end
    return D.polyline({ points = pts, color = line, fill = fill, closed = s.closed, width = width })
  end
  if s.shape == "text" then
    if flow and (s.text == "▼" or s.text == "◀") then
      return arrow(s, kx, ky, D)
    end
    local size = S.size.caption
    if soft and not flow then
      size = S.size.small
    end
    return D.text({ x = s.x * kx, y = (s.y + 0.5) * ky, text = s.text, color = s.color or hex("Normal"),
      align = s.align, size = size, font = (not soft) and "mono" or nil, baseline = "middle" })
  end
  if s.shape == "arc" then
    local pts = {}
    local span = s.to - s.from
    local steps = math.max(2, math.ceil(math.abs(span) / 3))
    for i = 0, steps do
      local a = math.rad(s.from + span * i / steps)
      pts[i + 1] = { s.x * kx + math.sin(a) * s.r * k, s.y * ky - math.cos(a) * s.r * k }
    end
    return D.polyline({ points = pts, color = s.color or hex("Accent"), width = stroke_width(s) })
  end
end

local KIND = {}
local NATIVE = {}

local function map(c, n, parent)
  if type(n) ~= "table" then
    return nil
  end
  local build = KIND[n.kind]
  if not build then
    return error_node("unknown kind " .. tostring(n.kind))
  end
  local hint = W and type(n.native) == "table" and n.native or nil
  local native = hint and NATIVE[hint.is]
  local ok, out, done
  if native then
    ok, out, done = pcall(native, c, n, parent, hint)
  end
  if not ok then
    ok, out, done = pcall(build, c, n, parent)
  end
  if not ok then
    return error_node(out)
  end
  if out == nil or done then
    return out
  end
  return wire(c, n, out)
end

local function container(dir)
  return function(c, n)
    local box = common(c, n, dir)
    box.direction = dir
    for _, child in ipairs(n.children or {}) do
      box[#box + 1] = map(c, child, dir)
    end
    if n.title and box.border then
      table.insert(box, 1, { text = n.title, color = "Dim", bold = true, size = S.size.small, wrap = false,
        text_overflow = "ellipsis", margin = { 0, 0, VERT, 0 } })
    end
    return box
  end
end

KIND.col = container("column")
KIND.row = container("row")

KIND.stack = function(c, n)
  local box = common(c, n, "column")
  for i, child in ipairs(n.children or {}) do
    local m = map(c, child, "column")
    if m and i > 1 then
      m.position, m.top, m.right, m.bottom, m.left, m.z = "absolute", 0, 0, 0, 0, i
    end
    box[#box + 1] = m
  end
  return box
end

KIND.text = function(c, n)
  local box = common(c, n, "column")
  box.spans = spans(n.spans)
  if n.underline then
    for _, sp in ipairs(box.spans) do
      sp.link = true
    end
  end
  local chars, word = 0, 0
  for _, sp in ipairs(n.spans or {}) do
    local s = tostring(sp.text or "")
    chars = chars + select(2, s:gsub("[^\128-\191]", ""))
    for w in s:gmatch("%S+") do
      word = math.max(word, select(2, w:gsub("[^\128-\191]", "")))
    end
  end
  if not n.truncate and not box.min_width and not box.width and word > 0 then
    local pad = box.padding or { 0, 0, 0, 0 }
    box.min_width = word * CW + pad[2] + pad[4] + 2 * (box.border or 0)
  end
  if num(n.width) and chars <= n.width and not n.truncate then
    box.min_width, box.width, box.shrink = box.width, nil, box.shrink or 0
  end
  local one_word = word > 0 and word == chars
  if n.truncate or n.wrap == false or one_word or (num(n.width) and chars <= n.width) then
    box.wrap = false
  end
  if n.truncate then
    box.text_overflow = n.wrap == false and "clip" or "ellipsis"
    box.min_width = box.min_width or 0
  end
  return box
end

KIND.spans = KIND.text

KIND.input = function(c, n)
  local bad = n.problem ~= nil
  local field = common(c, n, "column")
  local outer = {}
  if bad then
    for _, f in ipairs({ "width", "height", "min_width", "max_width", "min_height", "max_height", "grow", "shrink", "margin" }) do
      outer[f], field[f] = field[f], nil
    end
  end
  field.id = gid(c, n)
  field.bg = field.bg or "InputBackground"
  field.radius = S.radius.lg
  field.border = 1
  field.border_color = bad and "ErrorMsg" or "PromptBorder"
  field.hover = field.hover or { border_color = bad and "ErrorMsg" or "Muted" }
  field.focus = { border_color = bad and "ErrorMsg" or "Accent" }
  field.transition = MOTION.base
  field.padding = field.padding or { 6, 12, 6, 12 }
  field.size = field.size or S.size.body
  field.cursor = field.cursor or "text"
  field.text_input = {
    value = n.value or "", placeholder = n.placeholder, multiline = n.multiline, password = n.password,
    max_rows = n.multiline and 8 or nil,
    on_change = guard(c, n.on_change), on_submit = guard(c, n.on_submit),
  }
  wire(c, n, field)
  if n.on_submit then
    local keys, submit = field.on_key, field.text_input.on_submit
    field.on_key = function(k)
      local multiline = n.multiline and (k == "ctrl+enter" or k == "ctrl+s") and not (n.on_key and n.on_key[k])
      if multiline or (not n.multiline and k == "enter") then
        submit(c.rt:get(n.bind) or n.value or "")
        return true
      end
      return keys and keys(k)
    end
  end
  if not bad then
    return field, true
  end
  outer.direction, outer.gap = "column", 4
  outer[1] = field
  outer[2] = { text = n.problem, color = "ErrorMsg", size = S.size.small, id = field.id .. ":problem",
    transition = { duration = 140, easing = "ease-out", enter = { dx = 0, dy = -3 } } }
  return outer, true
end

KIND.draw = function(c, n, parent, soft)
  local box = common(c, n, "column")
  if soft and soft.stretch and parent == "row" then
    box.grow, box.shrink, box.min_width, box.max_width = 1, 1, 0, nil
  elseif soft and soft.stretch then
    box.width, box.max_width = "100%", nil
  end
  local id = gid(c, n)
  local shapes = bake(n.shapes or {})
  local st, moving
  if n.animate then
    st, moving = track(c, id, shapes, n.animate)
  end
  if moving then
    bone.gui.invalidate(math.ceil(st.at + st.ms - bone.now()))
  end
  local function paint(ctx)
    local D = bone.gui.draw
    local list = st and frame(st, bone.now()) or shapes
    local kx = num(n.width) and ctx.width / n.width or CW
    local ky = num(n.height) and ctx.height / n.height or CH
    local out = {}
    for _, s in ipairs(list) do
      out[#out + 1] = shape_px(s, kx, ky, D, soft)
    end
    return out
  end
  local canvas = {
    fps = moving and 60 or 0,
    draw = function(ctx)
      local ok, out = pcall(paint, ctx)
      if ok then
        return out
      end
      return { bone.gui.draw.text({ x = 0, y = 0, text = "canvas: " .. tostring(out), size = S.size.small,
        color = "ErrorMsg" }) }
    end,
  }
  local overlays = {}
  for i, s in ipairs(shapes) do
    if s.on_click or s.tooltip then
      local x0, y0, x1, y1 = bounds(s)
      local bw, bh = math.max(x1 - x0, 1), math.max(y1 - y0, 1)
      local oid = id .. ":" .. i
      overlays[#overlays + 1] = {
        id = oid, position = "absolute", z = i,
        left = place(x0, n.width, CW), top = place(y0, n.height, CH),
        width = place(bw, n.width, CW), height = place(bh, n.height, CH),
        tooltip = s.tooltip, radius = S.radius.sm,
        cursor = s.on_click and "pointer" or nil,
        hover = s.on_click and { bg = tint() } or nil,
        transition = s.on_click and MOTION.fast or nil,
        on_click = guard(c, s.on_click and function(p)
          s.on_click(spot(oid, { width = bw, height = bh }, p.x, p.y))
        end),
      }
    end
  end
  if #overlays == 0 then
    box.canvas = canvas
    return box
  end
  box[1] = { width = "100%", height = "100%", canvas = canvas }
  for _, o in ipairs(overlays) do
    box[#box + 1] = o
  end
  return box
end

KIND.image = function(c, n)
  if n.src == nil or n.src == "" then
    error("image without a source", 0)
  end
  local box = common(c, n, "column")
  box.image = { path = n.src, fit = "contain" }
  box.max_width = box.max_width or "100%"
  box.radius = box.radius or S.radius.md
  box.tooltip = n.alt or box.tooltip
  return box
end

KIND.markdown = function(c, n)
  local box = common(c, n, "column")
  local ok, md = pcall(require, "bone.desktop.markdown")
  if ok and type(md.nodes) == "function" then
    local opts = { id = gid(c, n), width = c.width, size = fsize(n.size), redraw = function() bone.gui.invalidate() end }
    for _, m in ipairs(md.nodes(n.text, "Normal", opts)) do
      box[#box + 1] = m
    end
  else
    for para in (n.text .. "\n\n"):gmatch("(.-)\n\n+") do
      if para ~= "" then
        box[#box + 1] = { spans = { { text = para } } }
      end
    end
  end
  return box
end

local function code_tools(n, id)
  local tools = { direction = "row", align = "center", gap = 4, position = "absolute", top = 4, right = 4, z = 1 }
  if n.lang and n.lang ~= "" then
    tools[#tools + 1] = { text = n.lang, size = S.size.micro, font = "mono", color = "Dim", wrap = false }
  end
  local ok, widgets = pcall(require, "bone.nodes.widgets")
  if ok and type(widgets.copy_button) == "function" then
    local made, btn = pcall(widgets.copy_button, n.text, id, function() bone.gui.invalidate() end,
      { label = "Copy the code", box = 24, size = 14, hl = "Dim", radius = S.radius.sm })
    if made then
      tools[#tools + 1] = btn
    end
  end
  return #tools > 0 and tools or nil
end

KIND.code = function(c, n)
  local box = common(c, n, "column")
  local id = gid(c, n)
  local ok, md = pcall(require, "bone.desktop.markdown")
  if ok and type(md.band) == "function" then
    local band = md.band({ { text = n.text } }, { size = S.size.small, scroll = id .. ":scroll" })
    band[#band + 1] = code_tools(n, id)
    box[1] = band
    return box
  end
  box.bg = box.bg or "CodeBlock"
  box.radius = S.radius.sm
  box.padding = box.padding or { 8, 10, 8, 10 }
  box.overflow = "hidden"
  box[1] = { text = n.text, font = "mono", size = S.size.small, selectable = true }
  return box
end

KIND.space = function(c, n, parent)
  if n.space == true then
    return { grow = 1 }
  end
  if parent == "row" then
    return { width = n.space * CW, shrink = 0 }
  end
  return { height = n.space * CH, shrink = 0 }
end

KIND.error = function(c, n)
  return { spans = { { text = tostring(n.text), color = "ErrorMsg" } }, size = S.size.small }
end

local LAYOUT = { "width", "height", "min_width", "max_width", "min_height", "max_height", "grow", "shrink", "opacity", "tooltip" }

local function keep(c, n, box)
  local b = common(c, n, "column")
  for _, f in ipairs(LAYOUT) do
    if b[f] ~= nil then
      box[f] = b[f]
    end
  end
  local m = b.margin
  if m and m[1] + m[2] + m[3] + m[4] > 0 then
    box.margin = m
  end
  return box
end

local function words(n)
  local t = {}
  for _, sp in ipairs(type(n) == "table" and n.spans or {}) do
    t[#t + 1] = tostring(sp.text or "")
  end
  return (table.concat(t):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function press(c, k)
  if type(k) ~= "table" or not k.on_click then
    return nil
  end
  return guard(c, function()
    k.on_click({})
  end)
end

local function painter(fn)
  return { fps = 0, draw = function(ctx)
    local D = bone.gui.draw
    local ok, out = pcall(fn, ctx, D)
    if ok then
      return out
    end
    return { D.text({ x = 0, y = 0, text = "canvas: " .. tostring(out), size = S.size.small, color = hex("ErrorMsg") }) }
  end }
end

local function label(text)
  if text == nil or text == "" then
    return nil
  end
  return { text = tostring(text), color = "Normal", size = S.size.body }
end

local function cells(box, size)
  for _, cell in ipairs(box) do
    if num(cell.width) then
      cell.grow, cell.width, cell.min_width = cell.width, 0, 0
    end
    cell.size = cell.size or size
  end
  box.gap, box.align, box.radius = SPACE.lg, "center", nil
  return box
end

local function mono_w(text, size)
  return #tostring(text) * size * 0.62
end

local function stacks(ch)
  local out, pos, neg = {}, {}, {}
  for si, s in ipairs(ch.series) do
    local top, bot = {}, {}
    for i = 1, #ch.labels do
      local v = s.values[i] or 0
      local a = 0
      if ch.stacked then
        local t = v >= 0 and pos or neg
        a = t[i] or 0
        t[i] = a + v
      end
      top[i], bot[i] = a + v, a
    end
    out[si] = { top = top, bot = bot }
  end
  return out
end

local function axes(D, shapes, ctx, ch, pad, Y)
  for i, t in ipairs(ch.ticks) do
    local y = Y(t)
    local strong = t == ch.lo or (t == 0 and ch.lo < 0)
    shapes[#shapes + 1] = D.line({ x1 = pad.left, y1 = y, x2 = ctx.width, y2 = y,
      color = alpha("Dim", strong and "50" or "24", "#80808030"), width = 1 })
    shapes[#shapes + 1] = D.text({ x = pad.left - 6, y = y, text = tostring(ch.ylabels[i] or ""), size = 10, font = "mono",
      color = hex("Dim"), align = "right", baseline = "middle" })
  end
end

local function xlabels(D, shapes, ctx, labels, xs, pad)
  local n = #xs
  if n == 0 then
    return
  end
  local widest = 1
  for _, l in ipairs(labels) do
    widest = math.max(widest, mono_w(l, 10))
  end
  local gap = n > 1 and (xs[n] - xs[1]) / (n - 1) or ctx.width
  local stride = math.max(1, math.ceil((widest + 8) / math.max(gap, 1)))
  for i = 1, n, stride do
    shapes[#shapes + 1] = D.text({ x = xs[i], y = ctx.height - pad.bottom + 6, text = tostring(labels[i] or ""), size = 10,
      color = hex("Dim"), align = "center" })
  end
end

local function cartesian(c, n, h)
  local ch = h.chart
  local count = #ch.labels
  local w = 0
  for _, l in ipairs(ch.ylabels) do
    w = math.max(w, mono_w(l, 10))
  end
  local pad = { left = w + 10, top = 8, bottom = 22 }
  local span = ch.hi - ch.lo
  if span <= 0 then
    span = 1
  end
  local st = stacks(ch)
  local function paint(ctx, D)
    local base = ctx.height - pad.bottom
    local function Y(v)
      return base - (math.max(ch.lo, math.min(ch.hi, v)) - ch.lo) / span * (base - pad.top)
    end
    local shapes = {}
    axes(D, shapes, ctx, ch, pad, Y)
    local xs = {}
    if h.kind == "column" then
      local slot = (ctx.width - pad.left) / math.max(count, 1)
      local ns = ch.stacked and 1 or math.max(#ch.series, 1)
      local bw = ch.stacked and math.min(48, math.max(2, slot * 0.6)) or math.min(36, math.max(2, slot * 0.7 / ns))
      for g = 1, count do
        local cx = pad.left + (g - 0.5) * slot
        xs[g] = cx
        for si, s in ipairs(ch.series) do
          local y1 = Y(math.max(st[si].top[g], st[si].bot[g]))
          local y2 = Y(math.min(st[si].top[g], st[si].bot[g]))
          if y2 - y1 > 0.5 then
            local x = cx - bw * ns / 2 + (ch.stacked and 0 or (si - 1) * bw)
            shapes[#shapes + 1] = D.rect({ x = x, y = y1, w = math.max(1, bw - 2), h = y2 - y1,
              radius = math.min(ch.stacked and 2 or 3, bw / 3), fill = hex(s.tones and s.tones[g] or s.color) })
          end
        end
      end
    else
      local area = h.kind == "area"
      local x0, x1 = pad.left + 4, ctx.width - 4
      for g = 1, count do
        xs[g] = count > 1 and x0 + (g - 1) / (count - 1) * (x1 - x0) or (x0 + x1) / 2
      end
      for si, s in ipairs(ch.series) do
        local top, bot = {}, {}
        for g = 1, count do
          top[g] = { xs[g], Y(st[si].top[g]) }
          bot[g] = { xs[g], Y(st[si].bot[g]) }
        end
        local ink = hex(s.color)
        if count > 1 and (area or #ch.series == 1) then
          local poly = {}
          for _, p in ipairs(top) do
            poly[#poly + 1] = p
          end
          for g = count, 1, -1 do
            poly[#poly + 1] = bot[g]
          end
          local fill = alpha(s.color, area and (ch.stacked and "60" or "33") or "22")
          if fill then
            shapes[#shapes + 1] = D.polyline({ points = poly, closed = true, fill = fill, color = alpha(s.color, "00"), width = 0 })
          end
        end
        if count > 1 then
          shapes[#shapes + 1] = D.polyline({ points = top, color = ink, width = 2 })
        end
        if count <= 40 and not ch.stacked then
          for _, p in ipairs(top) do
            shapes[#shapes + 1] = D.circle({ x = p[1], y = p[2], r = count == 1 and 4 or 2.5, fill = ink })
          end
        end
      end
    end
    xlabels(D, shapes, ctx, ch.labels, xs, pad)
    return shapes
  end
  local box = { width = "100%", height = ch.height * 22, shrink = 0,
    { width = "100%", height = "100%", canvas = painter(paint) } }
  if count < 1 or count > 240 then
    return box, true
  end
  local o = { position = "absolute", top = pad.top, left = pad.left, right = 0, bottom = pad.bottom, direction = "row", z = 1 }
  for g = 1, count do
    local s = ch.hits[g] and (n.shapes or {})[ch.hits[g]]
    local click = s and s.on_click
    o[#o + 1] = { grow = 1, width = 0, radius = 3, tooltip = ch.tips[g],
      hover = { bg = alpha("Dim", "18", "#80808018") }, transition = 90,
      cursor = click and "pointer" or nil, on_click = click and guard(c, function() click({}) end) or nil }
  end
  box[2] = o
  return box, true
end

NATIVE.plot = function(c, n, parent, h)
  if type(h.chart) == "table" then
    return cartesian(c, n, h)
  end
  return KIND.draw(c, n, parent, h)
end

NATIVE.legend = function(_, _, _, h)
  local row = { direction = "row", gap = SPACE.lg, flex_wrap = true, align = "center" }
  for _, it in ipairs(h.items or {}) do
    row[#row + 1] = {
      direction = "row", gap = 5, align = "center",
      { width = 8, height = 8, radius = 2, bg = hex(it.color) },
      { text = it.name, color = "Dim", size = S.size.small },
    }
  end
  return row, true
end

NATIVE.donut = function(c, n, _, h)
  local items = h.items or {}
  local rows = ((n.children or {})[2] or {}).children or {}
  local size = 132
  local pie = { width = size, height = size, shrink = 0, canvas = painter(function(_, D)
    local sum = 0
    for _, it in ipairs(items) do
      sum = sum + it.v
    end
    local cx, cy, ro, ri = size / 2, size / 2, size / 2 - 2, size / 2 - 22
    local shapes, a = {}, -math.pi / 2
    for _, it in ipairs(items) do
      local sweep = sum > 0 and it.v / sum * 2 * math.pi or 0
      if sweep > 0.001 then
        local steps = math.max(2, math.ceil(sweep / 0.08))
        local pts = {}
        for k = 0, steps do
          local t = a + sweep * k / steps
          pts[#pts + 1] = { cx + math.cos(t) * ro, cy + math.sin(t) * ro }
        end
        for k = steps, 0, -1 do
          local t = a + sweep * k / steps
          pts[#pts + 1] = { cx + math.cos(t) * ri, cy + math.sin(t) * ri }
        end
        local ink = hex(it.color)
        shapes[#shapes + 1] = D.polyline({ points = pts, closed = true, fill = ink, color = ink, width = 0.5 })
      end
      a = a + sweep
    end
    shapes[#shapes + 1] = D.text({ x = cx, y = cy, text = tostring(h.total or ""), size = 14, font = "mono",
      color = hex("Normal"), align = "center", baseline = "middle" })
    return shapes
  end) }
  local keys = { direction = "column", gap = 1, justify = "center" }
  if h.wide then
    keys.grow, keys.width, keys.max_width = 1, 0, 300
  else
    keys.width, pie.align_self = "100%", "center"
  end
  for i, it in ipairs(items) do
    local click = press(c, rows[i])
    keys[#keys + 1] = {
      direction = "row", gap = SPACE.sm + 2, align = "center", padding = { 2, 4 }, radius = S.radius.sm,
      hover = { bg = alpha("Dim", "18", "#80808018") }, transition = 90, tooltip = it.tip,
      cursor = click and "pointer" or nil, on_click = click,
      { width = 9, height = 9, radius = 2, bg = hex(it.color), shrink = 0 },
      { text = it.label, size = S.size.caption, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
      { text = it.value, color = "Dim", size = S.size.small, font = "mono", shrink = 0 },
      { text = it.pct, color = "Dim", size = S.size.small, font = "mono", width = 48, text_align = "right", shrink = 0 },
    }
  end
  return { width = "100%", direction = h.wide and "row" or "column", gap = h.wide and SPACE.xl or SPACE.md, align = "center",
    pie, keys }, true
end

NATIVE.hide = function()
  return nil
end

NATIVE.divider = function()
  return W.divider({ margin = { 2, 0, 2, 0 } })
end

NATIVE.button = function(c, n, _, h)
  local node = W.button(words(n), nil, h.primary, false, { size = S.size.caption, padding = { 5, 12 } })
  node.align_self = "start"
  if not h.primary and h.tone and h.tone ~= "normal" and h.tone ~= "dim" then
    node.hl, node.color = nil, color(h.tone)
    node.border, node.border_color = 1, alpha(h.tone, "80", color(h.tone))
  end
  if h.disabled then
    node.opacity, node.cursor, node.hover = 0.45, "default", nil
  end
  return keep(c, n, node)
end

local function switch_row(c, n, mark, text)
  return keep(c, n, {
    direction = "row", gap = SPACE.md, align = "center", align_self = "start", padding = { 2, 4 },
    radius = S.radius.sm, hover = { bg = tint() }, transition = MOTION.fast,
    mark, label(text),
  })
end

NATIVE.toggle = function(c, n, _, h)
  return switch_row(c, n, W.switch(h.on == true), h.label)
end

NATIVE.check = function(c, n, _, h)
  return switch_row(c, n, W.checkbox(h.on == true), h.label)
end

local function segments(c, kids, labels, current)
  local seg = W.segmented(labels, current, function(i)
    local click = press(c, kids[i])
    if click then click() end
  end)
  seg.flex_wrap, seg.max_width, seg.row_gap = true, "100%", SPACE.xs
  for _, item in ipairs(seg) do item.shrink = 0 end
  return seg
end

NATIVE.choice = function(c, n, _, h)
  local kids, labels, on = n.children or {}, h.labels or {}, h.on or {}
  local chars = 0
  for _, l in ipairs(labels) do
    chars = chars + #tostring(l)
  end
  if not h.multiple and #labels <= 6 and chars <= 60 then
    local cur = 0
    for i = 1, #labels do
      if on[i] then
        cur = i
      end
    end
    return segments(c, kids, labels, cur)
  end
  local wrap = { direction = "row", gap = SPACE.lg, row_gap = 6, flex_wrap = true }
  for i, l in ipairs(labels) do
    local mark = W.checkbox(on[i] == true)
    if not h.multiple then
      mark.radius = 7
    end
    wrap[#wrap + 1] = {
      direction = "row", gap = 6, align = "center", padding = { 2, 4 }, radius = S.radius.sm,
      cursor = "pointer", hover = { bg = tint() }, transition = MOTION.fast, on_click = press(c, kids[i]),
      mark, { text = tostring(l), size = S.size.caption },
    }
  end
  return wrap
end

NATIVE.tabs = function(c, n, _, h)
  local seg = segments(c, n.children or {}, h.labels or {}, h.current or 1)
  seg.margin = { 0, 0, SPACE.sm, 0 }
  return seg
end

NATIVE.badge = function(c, n, _, h)
  local g = h.tone ~= nil and h.tone ~= "normal" and h.tone ~= "dim" and h.tone or nil
  return keep(c, n, {
    text = words(n), color = g and color(g) or "Normal", size = S.size.small, wrap = false,
    padding = { 2, 9 }, radius = S.radius.round or 10, shrink = 0, align_self = "start",
    bg = alpha(g or "Dim", g and "24" or "1c", "Selection"),
    border = 1, border_color = alpha(g or "Dim", g and "50" or "30", "WinSeparator"),
  })
end

NATIVE.tags = function(c, n)
  local box = KIND.row(c, n)
  box.gap, box.row_gap = 6, 6
  return box
end

NATIVE.kbd = function(c, n)
  return keep(c, n, {
    text = words(n), font = "mono", size = S.size.micro, color = "Dim", wrap = false, align_self = "start",
    border = 1, border_color = "PromptBorder", radius = math.max(2, (S.radius.sm or 6) - 2), padding = { 1, 5 },
  })
end

NATIVE.card = function(c, n)
  local box = KIND.col(c, n)
  box.bg = alpha("Dim", "0c")
  box.border = 1
  box.border_color = n.border_color and alpha(n.border_color, "66") or alpha("Dim", "22", "WinSeparator")
  box.radius, box.padding, box.gap = S.radius.lg, { 12, 14, 12, 14 }, SPACE.md
  if n.title and box[1] then
    box[1].color, box[1].size, box[1].margin = "Normal", S.size.caption, nil
  end
  return box
end

NATIVE.alert = function(c, n, _, h)
  local box = KIND.text(c, n)
  box.bg = alpha(h.tone, "14")
  box.border, box.border_color = 1, alpha(h.tone, "55", "PromptBorder")
  box.radius, box.padding = S.radius.md, { 8, 12, 8, 12 }
  return box
end

NATIVE.spinner = function(_, _, _, h)
  if type(W.spinner) ~= "function" then
    error("no spinner", 0)
  end
  return { direction = "row", gap = 6, align = "center", W.spinner(14, "Accent"), label(h.label) }
end

NATIVE.kv = function(c, n)
  local box = KIND.col(c, n)
  for i, row in ipairs(box) do
    row.padding, row.align, row.gap = { 4, 0, 4, 0 }, "start", SPACE.lg
    if i < #box then
      row.border, row.border_color = { 0, 0, 1, 0 }, alpha("Dim", "18", "WinSeparator")
    end
    if row[1] then
      row[1].size = S.size.small
    end
    if row[2] then
      row[2].size, row[2].selectable = S.size.caption, true
    end
  end
  return box
end

local function trend_line(values, tone)
  local lo, hi = math.huge, -math.huge
  for _, v in ipairs(values) do
    lo, hi = math.min(lo, v), math.max(hi, v)
  end
  local top = hi
  if hi <= lo then
    hi = lo + 1
  end
  return { width = "100%", height = 22, shrink = 0, margin = { 4, 0, 0, 0 },
    tooltip = string.format("min %s · max %s", tostring(lo), tostring(top)),
    canvas = painter(function(ctx, D)
      local n, pts = #values, {}
      for i, v in ipairs(values) do
        pts[i] = { 1 + (i - 1) / math.max(n - 1, 1) * (ctx.width - 5), ctx.height - 3 - (v - lo) / (hi - lo) * (ctx.height - 6) }
      end
      local out = {}
      local fill = alpha(tone, "24")
      if fill then
        local poly = {}
        for i, p in ipairs(pts) do
          poly[i] = p
        end
        poly[#poly + 1] = { pts[n][1], ctx.height }
        poly[#poly + 1] = { pts[1][1], ctx.height }
        out[#out + 1] = D.polyline({ points = poly, closed = true, fill = fill, color = alpha(tone, "00"), width = 0 })
      end
      out[#out + 1] = D.polyline({ points = pts, color = hex(tone), width = 1.5 })
      out[#out + 1] = D.circle({ x = pts[n][1], y = pts[n][2], r = 2.5, fill = hex(tone) })
      return out
    end) }
end

NATIVE.tile = function(c, n, _, h)
  local box = KIND.col(c, n)
  box.bg = alpha("Dim", "10", "Selection")
  box.border, box.border_color = 1, alpha("Dim", "22", "WinSeparator")
  box.radius, box.padding, box.gap = S.radius.lg, { 8, 12, 8, 12 }, 2
  box.hover, box.transition = { border_color = alpha("Accent", "70", "Accent") }, MOTION.base
  if h.foot then
    box[#box] = nil
    if h.delta then
      box[#box + 1] = { text = h.delta, color = color(h.delta_tone), size = S.size.small, wrap = false, text_overflow = "ellipsis" }
    end
    if h.trend then
      box[#box + 1] = trend_line(h.trend, h.tone)
    end
  end
  return box
end

NATIVE.value = function(c, n, _, h)
  local box = KIND.text(c, n)
  box.color = h.tone and color(h.tone) or "Normal"
  return box
end

NATIVE.tiles = function(c, n)
  local box = KIND.row(c, n)
  box.gap, box.row_gap = SPACE.md, SPACE.md
  return box
end

NATIVE.log = function(c, n)
  local box = KIND.col(c, n)
  box.bg = alpha("Dim", "0c")
  box.border_color = alpha("Dim", "22", "WinSeparator")
  box.radius, box.padding = S.radius.md, { 6, 10, 6, 10 }
  for _, line in ipairs(box) do
    line.font, line.size = "mono", S.size.small
  end
  return box
end

NATIVE.bar = function(_, _, _, h)
  local f = clamp01(tonumber(h.frac) or 0)
  return {
    grow = 1, width = 0, min_width = 60, height = 8, radius = 4, overflow = "hidden",
    bg = alpha("Dim", "26", "Selection"),
    { width = string.format("%.2f%%", f * 100), height = 8, radius = 4, bg = hex(h.tone or "accent") or "Accent",
      transition = 200 },
  }
end

NATIVE.gauge = function(_, n, _, h)
  local gw, thick = math.max(64, math.min(180, num(n.width) and n.width * CW or 180)), 14
  local R = gw / 2 - thick / 2 - 2
  local cy = R + thick / 2 + 2
  local f = clamp01(tonumber(h.frac) or 0)
  return { width = gw, min_width = 64, height = cy + 18, shrink = 1, canvas = painter(function(ctx, D)
    local cx = ctx.width / 2
    local R = math.min(R, cx - thick / 2 - 2)
    local function arc(a0, a1)
      local pts, steps = {}, math.max(2, math.ceil((a1 - a0) * 48))
      for k = 0, steps do
        local a = math.pi * (1 - (a0 + (a1 - a0) * k / steps))
        pts[#pts + 1] = { cx + math.cos(a) * R, cy - math.sin(a) * R }
      end
      return pts
    end
    local out = { D.polyline({ points = arc(0, 1), color = alpha("Dim", "30", "#80808030"), width = thick }) }
    if f > 0.004 then
      out[#out + 1] = D.polyline({ points = arc(0, f), color = hex(h.tone or "accent") or hex("Accent"), width = thick })
    end
    out[#out + 1] = D.text({ x = cx, y = cy - 4, text = tostring(h.text or ""), size = S.size.title,
      color = hex("Normal"), align = "center", baseline = "bottom" })
    out[#out + 1] = D.text({ x = cx - R - thick / 2, y = cy + 6, text = tostring(h.lo or ""), size = S.size.micro,
      color = hex("Dim"), align = "left" })
    out[#out + 1] = D.text({ x = cx + R + thick / 2, y = cy + 6, text = tostring(h.hi or ""), size = S.size.micro,
      color = hex("Dim"), align = "right" })
    return out
  end) }
end

NATIVE.slider = function(c, n, _, h)
  local f = clamp01(tonumber(h.frac) or 0)
  return {
    width = sized(n.width, CW), min_width = 80, height = 20, cursor = "pointer",
    canvas = painter(function(ctx, D)
      local y = ctx.height / 2
      local x = math.max(7, math.min(ctx.width - 7, f * ctx.width))
      return {
        D.rect({ x = 7, y = y - 2, w = ctx.width - 14, h = 4, radius = 2, fill = alpha("Dim", "40", "#80808040") }),
        D.rect({ x = 7, y = y - 2, w = math.max(0.1, x - 7), h = 4, radius = 2, fill = hex("Accent") }),
        D.circle({ x = x, y = y, r = 7, fill = hex("Accent") }),
      }
    end),
  }
end

NATIVE.field = function(c, n)
  local out = KIND.input(c, n)
  local f = out.text_input and out or out[1]
  f.padding, f.radius = { 6, 10, 6, 10 }, S.radius.md
  return out, true
end

NATIVE.stepper = function(c, n)
  local box = KIND.row(c, n)
  box.gap, box.align, box.height, box.shrink = 0, "stretch", 30, 0
  box.radius, box.overflow = S.radius.md, "hidden"
  box.border, box.border_color, box.bg = 1, "PromptBorder", "InputBackground"
  return box
end

NATIVE.step = function(c, n)
  local ok = n.on_click ~= nil
  return {
    width = 30, direction = "row", align = "center", justify = "center", opacity = ok and 1 or 0.35,
    hover = ok and { bg = alpha("Accent", "26", "Selection") } or nil, transition = 100,
    { text = words(n), color = ok and "Normal" or "Dim", size = S.size.lead, bold = true },
  }
end

NATIVE.stepval = function(c, n)
  return {
    min_width = 48, padding = { 0, 10 }, direction = "row", align = "center", justify = "center",
    border = { 0, 1, 0, 1 }, border_color = alpha("Dim", "26", "WinSeparator"),
    focus = { bg = alpha("Accent", "18") },
    { text = words(n), bold = true, size = S.size.caption, wrap = false },
  }
end

local DAY_W, DAY_H = 28, 22

NATIVE.date = function(c, n, _, h)
  local id = gid(c, n)
  c.ui.open = c.ui.open or {}
  local open = c.ui.open[id] == true
  local kids = n.children or {}
  local col = { direction = "column", gap = 4, align = "start" }
  local first = 1
  if h.labelled then
    col[1], first = map(c, kids[1], "column"), 2
  end
  col[#col + 1] = {
    id = id, direction = "row", gap = SPACE.md, align = "center", padding = { 6, 10, 6, 10 },
    bg = "InputBackground", radius = S.radius.md, border = 1, border_color = open and "Accent" or "PromptBorder",
    hover = { border_color = "Accent" }, transition = MOTION.base, cursor = "pointer",
    on_click = guard(c, function()
      c.ui.open[id] = (not open) or nil
      bone.gui.invalidate()
    end),
    { text = tostring(h.value or "Pick a date"), color = h.set and "Normal" or "Dim", size = S.size.caption },
    { text = open and "▴" or "▾", color = "Dim", size = S.size.small },
  }
  if open then
    local cal = {
      id = id .. ":cal", direction = "column", gap = 1, padding = { 6, 8, 6, 8 }, radius = S.radius.lg,
      bg = alpha("Dim", "10", "Selection"), border = 1, border_color = alpha("Dim", "26", "WinSeparator"),
      transition = { duration = 140, easing = "ease-out", enter = { dx = 0, dy = -4 } },
    }
    local prev = c.cal
    c.cal = id
    for i = first, #kids do
      cal[#cal + 1] = map(c, kids[i], "column")
    end
    c.cal = prev
    col[#col + 1] = cal
  end
  return col, true
end

NATIVE.calhead = function(c, n, _, h)
  local kids = n.children or {}
  local function nav(k, sym, tip)
    return {
      width = DAY_W, height = DAY_H, direction = "row", align = "center", justify = "center", radius = S.radius.sm,
      cursor = "pointer", hover = { bg = alpha("Accent", "22", "Selection") }, tooltip = tip, on_click = press(c, k),
      { text = sym, bold = true },
    }
  end
  return {
    direction = "row", align = "center", width = DAY_W * 7,
    nav(kids[1], "‹", "Previous month"),
    { text = tostring(h.title or ""), bold = true, grow = 1, width = 0, text_align = "center", size = S.size.caption },
    nav(kids[3], "›", "Next month"),
  }
end

NATIVE.calweek = function(_, n)
  local row = { direction = "row" }
  for _, k in ipairs(n.children or {}) do
    row[#row + 1] = { text = words(k), width = DAY_W, text_align = "center", size = S.size.micro, color = "Dim" }
  end
  return row
end

NATIVE.day = function(c, n, _, h)
  if not h.text then
    return { width = DAY_W, height = DAY_H }, true
  end
  local ring = h.today and not h.sel
  local node = {
    width = DAY_W, height = DAY_H, direction = "row", align = "center", justify = "center", radius = S.radius.sm,
    bg = h.sel and hex("Accent") or nil, opacity = h.ok and 1 or 0.3,
    border = ring and 1 or nil, border_color = ring and alpha("Accent", "90", "Accent") or nil,
    { text = h.text, size = S.size.caption, bold = h.sel or nil, color = h.sel and ink_on("Accent") or "Normal" },
  }
  if h.ok and n.on_click then
    local cal = c.cal
    node.cursor, node.transition = "pointer", 90
    node.hover = not h.sel and { bg = alpha("Accent", "26", "Selection") } or nil
    node.on_click = guard(c, function()
      if cal then
        c.ui.open[cal] = nil
      end
      n.on_click({})
    end)
  end
  return node, true
end

NATIVE.table = function(c, n)
  local box = KIND.col(c, n)
  box.radius, box.border, box.overflow, box.gap = S.radius.md, 1, "hidden", 0
  box.border_color = alpha("Dim", "22", "WinSeparator")
  box.padding = nil
  return box
end

NATIVE.thead = function(c, n)
  local box = cells(KIND.row(c, n), S.size.small)
  box.padding, box.bg = { 5, 10, 5, 10 }, alpha("Dim", "14")
  for _, cell in ipairs(box) do
    if cell.on_click then
      cell.hover = { color = "Accent" }
    end
  end
  return box
end

NATIVE.trow = function(c, n, _, h)
  local box = cells(KIND.row(c, n), S.size.caption)
  box.padding = { 5, 10, 5, 10 }
  for _, cell in ipairs(box) do
    if cell.color and cell.color ~= "Dim" and cell.color ~= "Normal" then
      cell.bold = true
    end
  end
  if h.sel then
    box.bg = alpha("Accent", "2a", "Selection")
    box.border, box.border_color, box.padding = { 0, 0, 0, 3 }, hex("Accent"), { 5, 10, 5, 7 }
  else
    box.bg = h.odd and alpha("Dim", "0c") or nil
  end
  box.hover, box.transition = { bg = alpha("Accent", "16", tint()) }, 120
  return box
end

NATIVE.pager = function(c, n)
  local k = n.children or {}
  local function btn(node, sym)
    local click = press(c, node)
    return {
      padding = { 1, 9 }, radius = S.radius.sm, opacity = click and 1 or 0.35, cursor = click and "pointer" or nil,
      hover = click and { bg = alpha("Accent", "22", "Selection") } or nil, transition = 100, on_click = click,
      { text = sym, color = click and "Normal" or "Dim", size = S.size.caption },
    }
  end
  return {
    direction = "row", justify = "between", align = "center", padding = { 3, 6, 3, 10 },
    border = { 1, 0, 0, 0 }, border_color = alpha("Dim", "22", "WinSeparator"),
    { text = words(k[4]), color = "Dim", size = S.size.small },
    { direction = "row", gap = 4, align = "center",
      btn(k[1], "‹"), { text = words(k[2]), color = "Dim", size = S.size.small }, btn(k[3], "›") },
  }
end

function G.render(rt, root, width_px, ui)
  ui.draws = ui.draws or {}
  local c = { rt = rt, width = width_px, ui = ui }
  local want = rt.focus_request
  if want then
    rt.focus_request = nil
    local found = find_id(root, want)
    if found then
      local id = gid(c, found)
      bone.defer(0, function() pcall(bone.gui.focus, id) end)
    end
  end
  local box = map(c, root, nil) or { direction = "column" }
  if root.key == "root" and not box.gap then box.gap = SPACE.md end
  return box
end

return G
