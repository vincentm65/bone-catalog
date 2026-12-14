local model = require("canvas.model")

local N = {}
local B = {}

local floor, max, min = math.floor, math.max, math.min
local ANIM = 420
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local WEEKDAYS = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }

local has_w, W = pcall(require, "bone.nodes.widgets")
local has_s, S = pcall(require, "bone.nodes.style")
if not (has_w and has_s and type(W.button) == "function" and type(W.switch) == "function") then
  S = { size = { micro = 11, small = 12, caption = 13, body = 13, lead = 15, title = 20 },
    radius = { sm = 6, md = 8, lg = 8, xl = 14 }, space = { xs = 2, sm = 4, md = 8, lg = 12, xl = 16 } }
  local function press(node, click)
    node.on_click, node.cursor = click, "pointer"
    return node
  end
  W = {
    press = press,
    button = function(label, click, primary)
      return press({ text = label, hl = primary and "Accent" or "Normal", bg = "Selection", padding = { 6, 12 }, radius = 6 }, click)
    end,
    switch = function(on, click)
      return press({ text = on and "◉" or "○", hl = on and "Accent" or "Dim" }, click)
    end,
    checkbox = function(on) return { text = on and "☑" or "☐", hl = on and "Accent" or "Dim" } end,
    segmented = function(names, current, pick)
      local row = { direction = "row", gap = 12, flex_wrap = true }
      for i, name in ipairs(names) do
        row[i] = press({ text = name, hl = i == current and "Accent" or "Dim", bold = i == current },
          function() pick(i) end)
      end
      return row
    end,
    divider = function() return { height = 1, bg = "WinSeparator", margin = { 4, 0 } } end,
    pill = function(text) return { text = text, hl = "Dim", size = 11 } end,
  }
end

local function resolve(group, field)
  local seen = 0
  while type(group) == "string" and seen < 8 do
    if group:sub(1, 1) == "#" then return group end
    local h = bone.hl.get(group)
    if type(h) ~= "table" then return nil end
    if h[field or "fg"] then return h[field or "fg"] end
    group, seen = h.link, seen + 1
  end
  return nil
end

local function color(group, fallback)
  return resolve(group, "fg") or fallback or "#888888"
end

local function alpha(group, aa)
  local c = resolve(group, "fg")
  if c and c:match("^#%x%x%x%x%x%x$") then return c .. aa end
  return nil
end

local function ink_on(group)
  local c = resolve(group, "fg")
  local r, g, b = tostring(c or ""):match("^#(%x%x)(%x%x)(%x%x)")
  if not r then return "#ffffff" end
  local lum = 0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16)
  return lum > 150 and "#111111" or "#ffffff"
end

local function txt(value, hl, extra)
  local node = { text = tostring(value), hl = hl or "Normal", size = S.size.body }
  for k, v in pairs(extra or {}) do node[k] = v end
  return node
end

local function small(value, hl, extra)
  extra = extra or {}
  extra.size = extra.size or S.size.small
  return txt(value, hl or "Dim", extra)
end

local function press(node, click, role)
  return W.press(node, click, role or "button", false)
end

local function problem(E, b)
  local p = model.problem_shown(E.c, b)
  if not p then return nil end
  return small("! " .. p, "ErrorMsg", { id = ("canvas-err:%s:%s:%s"):format(E.container, E.c.key, tostring(b.key)),
    transition = { duration = 140, enter = { dx = 0, dy = -3 } } })
end

local function ease(t)
  t = model.clamp(t, 0, 1)
  return 1 - (1 - t) ^ 3
end

local function signature(series)
  local parts = {}
  for _, s in ipairs(series) do parts[#parts + 1] = table.concat(s.values, ",") end
  return table.concat(parts, "|")
end

local function track(E, path, series)
  local c = E.c
  c.charts = c.charts or {}
  local now = bone.now()
  local st = c.charts[path]
  local sig = signature(series)
  if not st then
    local from = {}
    for si, s in ipairs(series) do
      from[si] = {}
      for i = 1, #s.values do from[si][i] = 0 end
    end
    st = { series = series, sig = sig, from = from, at = now }
    c.charts[path] = st
  elseif st.sig ~= sig then
    local from = {}
    local t = ease((now - st.at) / ANIM)
    for si, s in ipairs(series) do
      from[si] = {}
      local old = st.series[si]
      for i = 1, #s.values do
        local a = st.from[si] and st.from[si][i]
        local b = old and old.values[i]
        if a and b then from[si][i] = a + (b - a) * t else from[si][i] = b or s.values[i] end
      end
    end
    st.series, st.sig, st.from, st.at = series, sig, from, now
  else
    st.series = series
  end
  local left = st.at + ANIM - now
  if left > 0 then E.anim = max(E.anim or 0, left) end
  return st, left > 0
end

local function values_at(st)
  local t = ease((bone.now() - st.at) / ANIM)
  local out = {}
  for si, s in ipairs(st.series) do
    local vals = {}
    for i, v in ipairs(s.values) do
      local a = st.from[si] and st.from[si][i] or v
      vals[i] = a + (v - a) * t
    end
    out[si] = { values = vals, group = s.group, name = s.name }
  end
  return out
end

local function canvas(height, moving, draw)
  return { width = "100%", height = height, shrink = 0,
    canvas = { fps = moving and 60 or 0, draw = function(ctx)
      local ok, shapes = pcall(draw, ctx)
      if ok then return shapes end
      return { bone.gui.draw.text({ x = 0, y = 0, text = "canvas: " .. tostring(shapes), size = 12, color = color("ErrorMsg") }) }
    end } }
end

local function layered(node, overlay)
  if not overlay then return node end
  return { width = "100%", height = node.height, shrink = 0, node, overlay }
end

local function legend(series)
  if #series < 2 and not (series[1] and series[1].name) then return nil end
  local row = { direction = "row", gap = S.space.lg, flex_wrap = true, align = "center" }
  for i, s in ipairs(series) do
    row[#row + 1] = {
      direction = "row", gap = 5, align = "center",
      { width = 8, height = 8, radius = 2, bg = color(s.group) },
      small(s.name or ("series " .. i)),
    }
  end
  return row
end

local function cw(text, size)
  return #tostring(text) * (size or 11) * 0.62
end

local function point_tip(labels, series, i, unit, stacked)
  local head, parts = model.point_text(labels, series, i, unit)
  if stacked then
    local sum = 0
    for _, s in ipairs(series) do sum = sum + (s.values[i] or 0) end
    parts[#parts + 1] = "total " .. model.num(sum, unit)
  end
  return head .. "   " .. table.concat(parts, " · ")
end

local function overlay(labels, series, count, unit, stacked, box)
  if count < 1 or count > 240 then return nil end
  local across = box.direction ~= "column"
  local o = { position = "absolute", top = box.top or 0, left = box.left or 0, right = box.right or 0,
    bottom = box.bottom or 0, direction = across and "row" or "column", z = 1 }
  for i = 1, count do
    o[#o + 1] = { grow = 1, width = across and 0 or nil, height = (not across) and 0 or nil, radius = 3,
      tooltip = point_tip(labels, series, i, unit, stacked),
      hover = { bg = alpha("Dim", "18") or "#80808018" }, transition = 90 }
  end
  return o
end

local charts = {}

function charts.bar(E, b, labels, series, path)
  local st, moving = track(E, path, series)
  local lo, hi = model.range(series, b)
  local stacked = model.stacked(b, series)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local ns = stacked and 1 or max(#series, 1)
  local thick = ns > 1 and 10 or 16
  local rowh = thick * ns + 10
  local lw = 0
  for i = 1, count do lw = max(lw, cw(labels[i] or "", 12)) end
  local unit = b.unit
  local texts, vw = {}, 0
  for i = 1, count do
    texts[i] = {}
    if stacked then
      local sum = 0
      for _, s in ipairs(series) do sum = sum + (s.values[i] or 0) end
      texts[i][1] = model.num(sum, unit)
    else
      for si, s in ipairs(series) do texts[i][si] = model.num(s.values[i] or 0, unit) end
    end
    for _, t in ipairs(texts[i]) do vw = max(vw, cw(t, 11)) end
  end
  local node = canvas(count * rowh, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    local cur = values_at(st)
    local spans = model.spans(b, cur)
    local labw = min(lw, ctx.width * 0.35)
    local x0 = labw > 0 and labw + 10 or 0
    local room = max(10, ctx.width - x0 - vw - 8)
    local function X(v) return x0 + (model.clamp(v, lo, hi) - lo) / (hi - lo) * room end
    local zero = X(0)
    local back = alpha("Dim", "18") or "#80808018"
    for i = 1, count do
      local y = (i - 1) * rowh + 5
      if labw > 0 then
        shapes[#shapes + 1] = D.text({ x = 0, y = y + thick * ns / 2 - 1, text = labels[i] or "", size = 12,
          color = color("Dim"), baseline = "middle" })
      end
      for k = 1, ns do
        shapes[#shapes + 1] = D.rect({ x = x0, y = y + (k - 1) * thick, w = room, h = thick - 2, radius = 3, fill = back })
      end
      local far = zero
      for si, s in ipairs(cur) do
        local sp = spans[si]
        local a, z = X(sp.lo[i] or 0), X(sp.hi[i] or 0)
        local by = stacked and y or y + (si - 1) * thick
        if z - a > 0.5 then
          shapes[#shapes + 1] = D.rect({ x = a, y = by, w = z - a, h = thick - 2, radius = stacked and 2 or 3, fill = color(s.group) })
        end
        far = max(far, z)
        if not stacked then
          shapes[#shapes + 1] = D.text({ x = max(z, zero) + 6, y = by + (thick - 2) / 2, text = texts[i][si] or "",
            size = 11, font = "mono", color = color("Dim"), baseline = "middle" })
        end
      end
      if stacked then
        shapes[#shapes + 1] = D.text({ x = far + 6, y = y + (thick - 2) / 2, text = texts[i][1] or "",
          size = 11, font = "mono", color = color("Dim"), baseline = "middle" })
      end
      if lo < 0 and hi > 0 then
        shapes[#shapes + 1] = D.line({ x1 = zero, y1 = y - 2, x2 = zero, y2 = y + thick * ns,
          color = alpha("Dim", "70") or "#80808070", width = 1 })
      end
    end
    return shapes
  end)
  return layered(node, overlay(labels, series, count, unit, stacked, { direction = "column" }))
end

local function axes(D, shapes, ctx, lo, hi, ticks, unit, pad)
  local top, bottom = pad.top, ctx.height - pad.bottom
  for _, t in ipairs(ticks) do
    local y = bottom - (t - lo) / (hi - lo) * (bottom - top)
    local strong = t == lo or (t == 0 and lo < 0)
    shapes[#shapes + 1] = D.line({ x1 = pad.left, y1 = y, x2 = ctx.width, y2 = y,
      color = alpha("Dim", strong and "50" or "24") or "#80808030", width = 1 })
    shapes[#shapes + 1] = D.text({ x = pad.left - 6, y = y, text = model.num(t, unit), size = 10, font = "mono",
      color = color("Dim"), align = "right", baseline = "middle" })
  end
end

local function xlabels(D, shapes, ctx, labels, xs, pad)
  local n = #xs
  if n == 0 or #labels == 0 then return end
  local widest = 1
  for _, l in ipairs(labels) do widest = max(widest, cw(l, 10)) end
  local gap = n > 1 and (xs[n] - xs[1]) / (n - 1) or ctx.width
  local stride = max(1, math.ceil((widest + 8) / max(gap, 1)))
  for i = 1, n, stride do
    if labels[i] then
      shapes[#shapes + 1] = D.text({ x = xs[i], y = ctx.height - pad.bottom + 6, text = labels[i], size = 10,
        color = color("Dim"), align = "center" })
    end
  end
end

local function axis_pad(ticks, unit)
  local w = 0
  for _, t in ipairs(ticks) do w = max(w, cw(model.num(t, unit), 10)) end
  return { left = w + 10, top = 8, bottom = 22 }
end

function charts.column(E, b, labels, series, path)
  local st, moving = track(E, path, series)
  local lo, hi, ticks = model.axis(series, b, 4)
  local stacked = model.stacked(b, series)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local h = model.clamp(b.height or 8, 3, 30) * 22
  local unit = b.unit
  local pad = axis_pad(ticks, unit)
  local node = canvas(h, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    axes(D, shapes, ctx, lo, hi, ticks, unit, pad)
    local cur = values_at(st)
    local spans = model.spans(b, cur)
    local slot = (ctx.width - pad.left) / max(count, 1)
    local ns = stacked and 1 or max(#cur, 1)
    local bw = stacked and min(48, max(2, slot * 0.6)) or min(36, max(2, (slot * 0.7) / ns))
    local base = ctx.height - pad.bottom
    local span = base - pad.top
    local function Y(v) return base - (model.clamp(v, lo, hi) - lo) / (hi - lo) * span end
    local xs = {}
    for g = 1, count do
      local cx = pad.left + (g - 0.5) * slot
      xs[g] = cx
      local x = cx - bw * ns / 2
      for si, s in ipairs(cur) do
        local sp = spans[si]
        local y1, y2 = Y(sp.hi[g] or 0), Y(sp.lo[g] or 0)
        if y2 - y1 > 0.5 then
          shapes[#shapes + 1] = D.rect({ x = stacked and x or x + (si - 1) * bw, y = y1, w = max(1, bw - 2), h = y2 - y1,
            radius = min(stacked and 2 or 3, bw / 3), fill = color(s.group) })
        end
      end
    end
    xlabels(D, shapes, ctx, labels, xs, pad)
    return shapes
  end)
  return layered(node, overlay(labels, series, count, unit, stacked,
    { left = pad.left, top = pad.top, bottom = pad.bottom }))
end

local function plot(E, b, labels, series, path, area)
  local st, moving = track(E, path, series)
  local lo, hi, ticks = model.axis(series, b, 4)
  local stacked = area and model.stacked(b, series)
  local h = model.clamp(b.height or 8, 2, 30) * 22
  local unit = b.unit
  local pad = axis_pad(ticks, unit)
  local count = 0
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local node = canvas(h, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    axes(D, shapes, ctx, lo, hi, ticks, unit, pad)
    local cur = values_at(st)
    local spans = stacked and model.spans(b, cur) or nil
    local base = ctx.height - pad.bottom
    local span = base - pad.top
    local function Y(v) return base - (model.clamp(v, lo, hi) - lo) / (hi - lo) * span end
    local zero = Y(0)
    local x0, x1 = pad.left + 4, ctx.width - 4
    local xs = {}
    for si, s in ipairs(cur) do
      local n = #s.values
      local top, bot = {}, {}
      for i, v in ipairs(s.values) do
        local x = n > 1 and x0 + (i - 1) / (n - 1) * (x1 - x0) or (x0 + x1) / 2
        xs[i] = x
        if stacked then
          top[i] = { x, Y(spans[si].hi[i] or 0) }
          bot[i] = { x, Y(spans[si].lo[i] or 0) }
        else
          top[i] = { x, Y(v) }
        end
      end
      local ink = color(s.group)
      if n > 1 and (area or #cur == 1) then
        local poly = {}
        for _, p in ipairs(top) do poly[#poly + 1] = p end
        if stacked then
          for i = n, 1, -1 do poly[#poly + 1] = bot[i] end
        else
          poly[#poly + 1] = { top[n][1], zero }
          poly[#poly + 1] = { top[1][1], zero }
        end
        local fill = alpha(s.group, area and (stacked and "60" or "33") or "22")
        if fill then
          shapes[#shapes + 1] = D.polyline({ points = poly, closed = true, fill = fill, color = alpha(s.group, "00"), width = 0 })
        end
      end
      if n > 1 then shapes[#shapes + 1] = D.polyline({ points = top, color = ink, width = 2 }) end
      if n <= 40 and not stacked then
        for _, p in ipairs(top) do shapes[#shapes + 1] = D.circle({ x = p[1], y = p[2], r = n == 1 and 4 or 2.5, fill = ink }) end
      end
    end
    xlabels(D, shapes, ctx, labels, xs, pad)
    return shapes
  end)
  return layered(node, overlay(labels, series, count, unit, stacked,
    { left = pad.left, top = pad.top, bottom = pad.bottom }))
end

function charts.line(E, b, labels, series, path)
  return plot(E, b, labels, series, path, false)
end

function charts.area(E, b, labels, series, path)
  return plot(E, b, labels, series, path, true)
end

function charts.spark(E, b, _, series, path)
  local st, moving = track(E, path, series)
  local col = { direction = "column", gap = S.space.sm }
  for si, s in ipairs(series) do
    local lo, hi = model.range({ s }, { chart = "spark", min = b.min, max = b.max })
    local a, z
    for _, v in ipairs(s.values) do
      a = (a == nil or v < a) and v or a
      z = (z == nil or v > z) and v or z
    end
    col[#col + 1] = {
      direction = "row", gap = S.space.md, align = "center",
      tooltip = a and ("min %s · max %s · %d points"):format(model.num(a, b.unit), model.num(z, b.unit), #s.values) or nil,
      s.name and small(s.name, "Dim", { width = 90, shrink = 0, wrap = false, text_overflow = "ellipsis" }) or nil,
      { grow = 1, width = 0, canvas(28, moving, function(ctx)
        local D = bone.gui.draw
        local vals = values_at(st)[si].values
        local n = #vals
        local pts = {}
        for i, v in ipairs(vals) do
          pts[i] = { n > 1 and 2 + (i - 1) / (n - 1) * (ctx.width - 6) or ctx.width / 2,
            ctx.height - 3 - (model.clamp(v, lo, hi) - lo) / (hi - lo) * (ctx.height - 6) }
        end
        local out = {}
        if n > 1 then out[1] = D.polyline({ points = pts, color = color(s.group), width = 1.5 }) end
        if n > 0 then out[#out + 1] = D.circle({ x = pts[n][1], y = pts[n][2], r = 2.5, fill = color(s.group) }) end
        return out
      end) },
      txt(model.num(s.values[#s.values], b.unit), "CanvasValue", { font = "mono", size = S.size.caption, bold = true, shrink = 0 }),
    }
  end
  return col
end

function charts.pie(E, b, labels, series, path)
  local first = series[1] and { series[1] } or {}
  local values = first[1] and first[1].values or {}
  local total = 0
  for _, v in ipairs(values) do total = total + max(v, 0) end
  if total <= 0 then return small("(no data)") end
  local groups = {}
  for i = 1, #values do groups[i] = model.series_group(i) end
  local st, moving = track(E, path, first)
  local size = 132
  local pie = { width = size, height = size, shrink = 0, canvas = { fps = moving and 60 or 0, draw = function()
    local D = bone.gui.draw
    local vals = values_at(st)[1].values
    local sum = 0
    for _, v in ipairs(vals) do sum = sum + max(v, 0) end
    if sum <= 0 then return {} end
    local cx, cy, ro, ri = size / 2, size / 2, size / 2 - 2, size / 2 - 22
    local shapes, a = {}, -math.pi / 2
    for i, v in ipairs(vals) do
      local sweep = max(v, 0) / sum * 2 * math.pi
      if sweep > 0.001 then
        local steps = max(2, math.ceil(sweep / 0.08))
        local pts = {}
        for k = 0, steps do
          local t = a + sweep * k / steps
          pts[#pts + 1] = { cx + math.cos(t) * ro, cy + math.sin(t) * ro }
        end
        for k = steps, 0, -1 do
          local t = a + sweep * k / steps
          pts[#pts + 1] = { cx + math.cos(t) * ri, cy + math.sin(t) * ri }
        end
        local ink = color(groups[i])
        shapes[#shapes + 1] = D.polyline({ points = pts, closed = true, fill = ink, color = ink, width = 0.5 })
      end
      a = a + sweep
    end
    shapes[#shapes + 1] = D.text({ x = cx, y = cy, text = model.num(total, b.unit), size = 14, font = "mono",
      color = color("Normal"), align = "center", baseline = "middle" })
    return shapes
  end } }
  local wide = (E.width or 600) >= size + S.space.xl + 200
  local keys = { direction = "column", gap = 1, justify = "center" }
  if wide then keys.grow, keys.width, keys.max_width = 1, 0, 300 else keys.width = "100%" end
  for i, v in ipairs(values) do
    local pct = ("%.1f%%"):format(max(v, 0) / total * 100)
    keys[#keys + 1] = {
      direction = "row", gap = S.space.sm + 2, align = "center", padding = { 2, 4 }, radius = S.radius.sm,
      hover = { bg = alpha("Dim", "18") or "#80808018" }, transition = 90,
      tooltip = (labels[i] or ("#" .. i)) .. "   " .. model.num(v, b.unit) .. " · " .. pct,
      { width = 9, height = 9, radius = 2, bg = color(groups[i]), shrink = 0 },
      txt(labels[i] or ("#" .. i), "Normal", { size = S.size.caption, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }),
      txt(model.num(v, b.unit), "Dim", { size = S.size.small, font = "mono", shrink = 0 }),
      txt(pct, "Dim", { size = S.size.small, font = "mono", width = 48, text_align = "right", shrink = 0 }),
    }
  end
  if not wide then pie.align_self = "center" end
  return { direction = wide and "row" or "column", gap = wide and S.space.xl or S.space.md, align = "center", pie, keys }
end

function B.chart(E, b, path)
  local labels, series = model.chart(b, E.state)
  if #series == 0 then return small("(no data)") end
  local kind = charts[b.chart or "bar"] and (b.chart or "bar") or "bar"
  local col = { direction = "column", gap = S.space.sm }
  if b.title then col[#col + 1] = txt(model.text(b.title, E.state), "CanvasHeading", { bold = true }) end
  if kind ~= "pie" and kind ~= "spark" then col[#col + 1] = legend(series) end
  col[#col + 1] = charts[kind](E, b, labels, series, path)
  return col
end

function B.text(E, b)
  return txt(model.text(b.text, E.state), b.strong and "CanvasStrong" or model.tone(b.tone),
    { bold = b.strong or nil })
end

function B.heading(E, b)
  return txt(model.text(b.text, E.state), "CanvasHeading", { bold = true, size = S.size.lead })
end

function B.markdown(E, b)
  local text = model.text(b.text, E.state)
  local ok, md = pcall(require, "bone.desktop.markdown")
  if ok and md.nodes then
    local ok2, list = pcall(md.nodes, text, "Normal", { width = E.width })
    if ok2 and type(list) == "table" then
      local col = { direction = "column" }
      for _, n in ipairs(list) do col[#col + 1] = n end
      return col
    end
  end
  return txt(text)
end

function B.code(E, b)
  return { bg = "CodeBlock", radius = S.radius.md, padding = { 8, 10 }, overflow = "hidden",
    txt(model.text(b.text, E.state), "Normal", { font = "mono", size = S.size.small, selectable = true }) }
end

function B.list(E, b)
  local col = { direction = "column", gap = 3 }
  for i, it in ipairs(model.list(model.data(b, "items", E.state))) do
    local text, tone = it, nil
    if type(it) == "table" then text, tone = it.text or it.label, it.tone end
    col[#col + 1] = {
      direction = "row", gap = 6, align = "start",
      txt(b.ordered and (i .. ".") or "•", "Dim", { shrink = 0, width = b.ordered and 18 or 10 }),
      txt(model.text(text, E.state), model.tone(tone), { grow = 1, width = 0 }),
    }
  end
  return col
end

function B.divider()
  return W.divider({ margin = { 2, 0, 2, 0 } })
end

local function run_label(E, text, which, extra)
  local run = E.run or {}
  local w = (which == "lw" and run.lw or run.rw) or cw(text, S.size.small)
  local node = small(text, "Dim", extra or {})
  node.wrap, node.text_overflow = false, "ellipsis"
  if which == "rw" then
    return { direction = "row", justify = "end", width = w + 4, shrink = 0, node }
  end
  return { direction = "row", width = min(w + 4, (E.width or 400) * 0.4), shrink = 0, node }
end

function B.progress(E, b)
  local label, right, frac = model.progress(b, E.state)
  local run = E.run or {}
  local row = { direction = "row", gap = S.space.md, align = "center" }
  if label ~= "" or (run.lw or 0) > 0 then row[#row + 1] = run_label(E, label, "lw") end
  row[#row + 1] = { grow = 1, width = 0, height = 8, radius = 4, bg = alpha("Dim", "26") or "Selection", overflow = "hidden",
      { width = ("%.2f%%"):format(frac * 100), height = 8, radius = 4, bg = color(model.tone(b.tone, "Accent")),
        transition = 200 } }
  row[#row + 1] = run_label(E, right, "rw", { font = "mono" })
  return row
end

local function trend_line(values, group)
  local lo, hi = math.huge, -math.huge
  for _, v in ipairs(values) do lo, hi = min(lo, v), max(hi, v) end
  local raw_hi = hi
  if hi <= lo then hi = lo + 1 end
  return { width = "100%", height = 22, shrink = 0, margin = { 4, 0, 0, 0 },
    tooltip = ("min %s · max %s"):format(model.num(lo), model.num(raw_hi)),
    canvas = { fps = 0, draw = function(ctx)
      local D = bone.gui.draw
      local n = #values
      local pts = {}
      for i, v in ipairs(values) do
        pts[i] = { 1 + (i - 1) / max(n - 1, 1) * (ctx.width - 5), ctx.height - 3 - (v - lo) / (hi - lo) * (ctx.height - 6) }
      end
      local out = {}
      local fill = alpha(group, "24")
      if fill then
        local poly = {}
        for i, p in ipairs(pts) do poly[i] = p end
        poly[#poly + 1] = { pts[n][1], ctx.height }
        poly[#poly + 1] = { pts[1][1], ctx.height }
        out[#out + 1] = D.polyline({ points = poly, closed = true, fill = fill, color = alpha(group, "00"), width = 0 })
      end
      out[#out + 1] = D.polyline({ points = pts, color = color(group), width = 1.5 })
      out[#out + 1] = D.circle({ x = pts[n][1], y = pts[n][2], r = 2.5, fill = color(group) })
      return out
    end } }
end

local function tile(E, b, it)
  local d, dg = model.delta(it.delta, it.good or b.good)
  local trend = model.numbers(it.trend, E.state)
  return {
    direction = "column", gap = 2, grow = 1, width = 0, padding = { 8, 12 },
    radius = S.radius.lg, bg = alpha("Dim", "12") or "Selection",
    border = 1, border_color = alpha("Dim", "22") or "WinSeparator",
    hover = { border_color = alpha("Accent", "70") or "Accent" }, transition = 150,
    small(model.text(it.label, E.state), "Dim", { wrap = false, text_overflow = "ellipsis" }),
    txt(model.value(it, E.state), it.tone and model.tone(it.tone) or "CanvasValue",
      { bold = true, size = S.size.title, wrap = false, text_overflow = "ellipsis" }),
    d and small(d, dg, { wrap = false, text_overflow = "ellipsis" }) or nil,
    #trend > 1 and trend_line(trend, model.tone(it.tone, "Accent")) or nil,
  }
end

function B.stats(E, b)
  local tiles = {}
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then tiles[#tiles + 1] = tile(E, b, it) end
  end
  if #tiles == 0 then return nil end
  local gap = S.space.md
  local per = max(1, min(#tiles, floor(((E.width or 600) + gap) / (110 + gap))))
  per = math.ceil(#tiles / math.ceil(#tiles / per))
  local grid = { direction = "column", gap = gap }
  for start = 1, #tiles, per do
    local row = { direction = "row", gap = gap }
    for i = start, start + per - 1 do row[#row + 1] = tiles[i] or { grow = 1, width = 0 } end
    grid[#grid + 1] = row
  end
  return grid
end

local function pager_button(sym, ok, click)
  return press({ padding = { 1, 9 }, radius = S.radius.sm, opacity = ok and 1 or 0.35,
    hover = ok and { bg = alpha("Accent", "22") or "Selection" } or nil, transition = 100,
    txt(sym, ok and "Normal" or "Dim", { size = S.size.caption }) }, function() if ok then click() end end)
end

function B.table(E, b)
  local c = E.c
  local t = model.table(b, E.state, model.view(c, b))
  local n = #t.cols
  if n == 0 then return nil end
  local numeric, w = t.numeric, {}
  for j = 1, n do w[j] = max(3, t.head and #t.cols[j] + (t.sortable and 2 or 0) or 0) end
  for _, r in ipairs(t.rows) do
    for j = 1, n do w[j] = max(w[j], min(#r[j].text, 40)) end
  end
  local function cells(r, line)
    for j = 1, n do
      local cl = line[j]
      local node = txt(cl.text, cl.tone and model.tone(cl.tone) or "Normal", {
        size = S.size.caption, bold = (cl.tone and cl.tone ~= "dim") or nil,
        font = numeric[j] and "mono" or nil, wrap = false, text_overflow = "ellipsis",
      })
      r[#r + 1] = { direction = "row", justify = numeric[j] and "end" or "start", grow = w[j], width = 0, node }
    end
    return r
  end
  local col = { direction = "column", radius = S.radius.md, border = 1, border_color = alpha("Dim", "22") or "WinSeparator",
    overflow = "hidden" }
  if t.head then
    local h = { direction = "row", gap = S.space.lg, padding = { 5, 10 }, align = "center", bg = alpha("Dim", "14") }
    for j = 1, n do
      local on = t.sort == j
      local label = t.cols[j] .. (on and (t.desc and " ▼" or " ▲") or "")
      local cell = { direction = "row", justify = numeric[j] and "end" or "start", grow = w[j], width = 0,
        txt(label, on and "Accent" or "CanvasHeader", { size = S.size.small, bold = true, wrap = false, text_overflow = "ellipsis" }) }
      if t.sortable then
        cell = press(cell, function() model.sort_by(c, b, j) end)
        cell.tooltip = on and (t.desc and "Sorted high to low · click to clear" or "Sorted low to high · click to reverse")
          or ("Sort by " .. (t.cols[j] ~= "" and t.cols[j] or ("column " .. j)))
        cell.hover = { color = color("Accent") }
      end
      h[#h + 1] = cell
    end
    col[#col + 1] = h
  end
  for i, line in ipairs(t.rows) do
    local r = cells({ direction = "row", gap = S.space.lg, padding = { 5, 10 }, align = "center" }, line)
    if line.selected then
      r.bg = alpha("Accent", "2a") or "Selection"
      r.border, r.border_color = { 0, 0, 0, 3 }, color("Accent")
      r.padding = { 5, 10, 5, 7 }
    else
      r.bg = i % 2 == 0 and alpha("Dim", "0c") or nil
    end
    r.hover, r.transition = { bg = alpha("Accent", "16") or alpha("Dim", "1c") }, 120
    if t.selectable then
      r = press(r, function() model.select_row(c, b, t, line) end)
      r.focus = { bg = alpha("Accent", "22") or "Selection" }
    end
    col[#col + 1] = r
  end
  if t.pages > 1 then
    col[#col + 1] = {
      direction = "row", justify = "between", align = "center", padding = { 3, 6, 3, 10 },
      border = { 1, 0, 0, 0 }, border_color = alpha("Dim", "22") or "WinSeparator",
      small(("%d rows"):format(t.total), "Dim"),
      { direction = "row", gap = 4, align = "center",
        pager_button("‹", t.page > 1, function() model.turn_page(c, b, t.page - 1) end),
        small(("%d / %d"):format(t.page, t.pages), "Dim", { font = "mono" }),
        pager_button("›", t.page < t.pages, function() model.turn_page(c, b, t.page + 1) end) },
    }
  end
  if t.more > 0 then col[#col + 1] = small(("… %d more rows"):format(t.more), "Dim", { padding = { 4, 10 } }) end
  return col
end

local function action_tip(action, state)
  if type(action) ~= "table" then return nil end
  if type(action.open) == "string" then return "Open " .. model.text(action.open, state) end
  if type(action.copy) == "string" then return "Copy to the clipboard" end
  return nil
end

function B.button(E, b)
  local c = E.c
  local label = model.text(b.label or "OK", E.state)
  local node = W.button(label, function() model.press(c, b.action, label) end, b.primary == true, false,
    { size = S.size.caption, padding = { 5, 12 } })
  node.align_self = "start"
  node.tooltip = node.tooltip or action_tip(b.action, E.state)
  if not b.primary and model.TONES[b.tone] and b.tone ~= "normal" then
    node.hl = model.tone(b.tone)
    node.border, node.border_color = 1, alpha(model.tone(b.tone), "80") or color(model.tone(b.tone))
  end
  return node
end

function B.toggle(E, b)
  local c = E.c
  local on = model.truthy(model.get(E.state, b.key))
  local label = model.text(b.label or b.key, E.state)
  local function flip()
    model.set(c.state, b.key, not on)
    if b.action then model.press(c, b.action, label) else model.changed(c) end
  end
  local bad = model.problem_shown(c, b)
  local node = W.press({ direction = "row", gap = S.space.md, align = "center", align_self = "start", padding = { 2, 4 },
    radius = S.radius.sm, W.switch(on), txt(label, bad and "ErrorMsg" or "Normal") }, flip, "switch", false)
  if not bad then return node end
  return { direction = "column", gap = 2, node, problem(E, b) }
end

function B.input(E, b)
  local c = E.c
  local value = model.get(E.state, b.key)
  value = value == nil and "" or tostring(value)
  local label = b.label and model.text(b.label, E.state) or nil
  local bad = model.problem_shown(c, b)
  local id = ("canvas:%s:%s:%s"):format(E.container, c.key, b.key)
  local field = {
    id = id, padding = { 6, 10 }, bg = "InputBackground", radius = S.radius.md, border = 1,
    border_color = bad and "ErrorMsg" or "PromptBorder", focus = { border_color = bad and "ErrorMsg" or "Accent" },
    transition = 120, grow = 1, width = 0,
    text_input = {
      value = value, placeholder = model.text(b.placeholder or "", E.state), multiline = b.multiline == true,
      max_rows = 6,
      on_change = function(text)
        model.set(c.state, b.key, text)
        model.changed(c)
      end,
      on_submit = function(text)
        model.set(c.state, b.key, text)
        if b.action then model.press(c, b.action, label or b.key) else model.changed(c) end
      end,
    },
  }
  if not label and not bad then return field end
  return { direction = "column", gap = 4,
    label and small(label .. (b.required and " *" or ""), bad and "ErrorMsg" or "Dim") or nil,
    { direction = "row", field }, problem(E, b) }
end

function B.choice(E, b)
  local c = E.c
  local opts = model.options(b, E.state)
  local bad = model.problem_shown(c, b)
  local col = { direction = "column", gap = 6 }
  if b.label then col[#col + 1] = small(model.text(b.label, E.state) .. (b.required and " *" or ""), bad and "ErrorMsg" or "Dim") end
  local chars = 0
  for _, o in ipairs(opts) do chars = chars + #o.label end
  if not b.multiple and #opts <= 6 and chars <= 60 then
    local names, current = {}, 0
    for i, o in ipairs(opts) do
      names[i] = o.label
      if model.chosen(b, E.state, o.value) then current = i end
    end
    col[#col + 1] = W.segmented(names, current, function(i) model.choose(c, b, opts[i].value) end)
  else
    local wrap = { direction = "row", gap = S.space.lg, row_gap = 6, flex_wrap = true }
    for _, o in ipairs(opts) do
      local on = model.chosen(b, E.state, o.value)
      local mark = W.checkbox(on)
      if not b.multiple then mark.radius = 7 end
      wrap[#wrap + 1] = W.press({ direction = "row", gap = 6, align = "center", padding = { 2, 4 }, radius = S.radius.sm,
        mark, txt(o.label, "Normal", { size = S.size.caption }) }, function() model.choose(c, b, o.value) end, "option", false)
    end
    col[#col + 1] = wrap
  end
  col[#col + 1] = problem(E, b)
  return col
end

function B.slider(E, b)
  local c = E.c
  local label, vt, v, lo, hi = model.slider(b, E.state)
  local frac = (v - lo) / (hi - lo)
  local id = ("canvas-slider:%s:%s:%s"):format(E.container, c.key, b.key)
  local function at(x)
    local r = bone.gui.rect(id)
    if not r or not r.w or r.w <= 0 then return end
    model.slide(c, b, lo + model.clamp((x - 7) / max(r.w - 14, 1), 0, 1) * (hi - lo))
  end
  local accent = color("Accent")
  local step = tonumber(b.step) or ((hi - lo) / 20)
  return {
    direction = "row", gap = S.space.md, align = "center",
    run_label(E, label, "lw"),
    {
      id = id, grow = 1, width = 0, height = 20, cursor = "pointer", focusable = true,
      on_click = function(p) at(p.x) end,
      on_drag = function(p)
        local r = bone.gui.rect(id)
        if r then at(p.x - r.x) end
      end,
      on_key = function(k)
        if k == "left" then model.slide(c, b, v - step) return true end
        if k == "right" then model.slide(c, b, v + step) return true end
        return false
      end,
      canvas = { fps = 0, draw = function(ctx)
        local D = bone.gui.draw
        local x = 7 + frac * (ctx.width - 14)
        local y = ctx.height / 2
        return {
          D.rect({ x = 7, y = y - 2, w = ctx.width - 14, h = 4, radius = 2, fill = alpha("Dim", "40") or "#80808040" }),
          D.rect({ x = 7, y = y - 2, w = max(0.1, x - 7), h = 4, radius = 2, fill = accent }),
          D.circle({ x = x, y = y, r = 7, fill = accent }),
        }
      end },
    },
    { direction = "row", justify = "end", shrink = 0, width = max(36, (E.run and E.run.rw or cw(vt, S.size.caption)) + 4),
      txt(vt, "CanvasValue", { font = "mono", size = S.size.caption, bold = true, wrap = false }) },
  }
end

local function step_button(sym, ok, click, tip)
  return press({ width = 30, align = "center", justify = "center", focusable = false, opacity = ok and 1 or 0.35,
    hover = ok and { bg = alpha("Accent", "26") or "Selection" } or nil, transition = 100, tooltip = ok and tip or nil,
    txt(sym, ok and "Normal" or "Dim", { size = S.size.lead, bold = true }) }, function() if ok then click() end end)
end

function B.number(E, b)
  local c = E.c
  local label, vt, v, lo, hi = model.number(b, E.state)
  local bad = model.problem_shown(c, b)
  local step = tonumber(b.step) or 1
  local vw = max(48, (E.run and E.run.rw or cw(vt, S.size.caption)) + 20)
  local box = {
    direction = "row", align = "stretch", height = 30, radius = S.radius.md, overflow = "hidden", shrink = 0,
    border = 1, border_color = bad and "ErrorMsg" or "PromptBorder", bg = "InputBackground",
    focusable = true, focus = { border_color = "Accent" }, transition = 120,
    on_key = function(k)
      if k == "left" or k == "-" or k == "h" then model.step(c, b, -1) return true end
      if k == "right" or k == "+" or k == "=" or k == "l" then model.step(c, b, 1) return true end
      return false
    end,
    step_button("−", v > lo, function() model.step(c, b, -1) end, "−" .. model.num(step, b.unit)),
    { width = vw, align = "center", justify = "center", border = { 0, 1 }, border_color = alpha("Dim", "26") or "WinSeparator",
      txt(vt, bad and "ErrorMsg" or "CanvasValue", { font = "mono", size = S.size.caption, bold = true, wrap = false }) },
    step_button("+", v < hi, function() model.step(c, b, 1) end, "+" .. model.num(step, b.unit)),
  }
  local row = { direction = "row", gap = S.space.md, align = "center", run_label(E, label, "lw"), box }
  if not bad then return row end
  return { direction = "column", gap = 3, row, problem(E, b) }
end

local function calendar(E, b, view, v)
  local c = E.c
  local weeks, title = model.month(view.month or v)
  local today = model.today()
  local cell, tall = 28, 22
  local function shift(dm)
    view.month = model.date_add(view.month or v or today, 0, dm)
    model.changed(c)
  end
  local function nav(sym, dm, tip)
    return press({ width = cell, height = tall, align = "center", justify = "center", radius = S.radius.sm,
      hover = { bg = alpha("Accent", "22") or "Selection" }, tooltip = tip, txt(sym, "Normal", { bold = true }) },
      function() shift(dm) end)
  end
  local box = {
    id = ("canvas-cal:%s:%s:%s"):format(E.container, c.key, b.key),
    transition = { duration = 140, easing = "ease-out", enter = { dx = 0, dy = -4 } },
    direction = "column", gap = 1, padding = { 6, 8 }, align_self = "start", radius = S.radius.lg,
    bg = alpha("Dim", "10") or "Selection", border = 1, border_color = alpha("Dim", "26") or "WinSeparator",
    { direction = "row", align = "center", width = cell * 7,
      nav("‹", -1, "Previous month"),
      txt(title, "CanvasStrong", { bold = true, grow = 1, width = 0, text_align = "center", size = S.size.caption }),
      nav("›", 1, "Next month") },
  }
  local head = { direction = "row" }
  for _, d in ipairs(WEEKDAYS) do head[#head + 1] = small(d, "Dim", { width = cell, text_align = "center", size = S.size.micro }) end
  box[#box + 1] = head
  for _, week in ipairs(weeks) do
    local row = { direction = "row" }
    for _, day in ipairs(week) do
      if day then
        local ok = model.date_ok(b, day)
        local on = day == v
        local node = { width = cell, height = tall, align = "center", justify = "center", radius = S.radius.sm,
          bg = on and color("Accent") or nil,
          border = (day == today and not on) and 1 or nil, border_color = (day == today and not on) and (alpha("Accent", "90") or "Accent") or nil,
          opacity = ok and 1 or 0.3,
          txt(tostring(tonumber(day:sub(9, 10))), on and "Normal" or (ok and "Normal" or "Dim"),
            { size = S.size.caption, bold = on or nil, color = on and ink_on("Accent") or nil }) }
        if ok then
          node.hover = not on and { bg = alpha("Accent", "26") or "Selection" } or nil
          node.transition = 90
          node = press(node, function()
            view.open = false
            model.set_date(c, b, day)
          end)
        end
        row[#row + 1] = node
      else
        row[#row + 1] = { width = cell, height = tall }
      end
    end
    box[#box + 1] = row
  end
  local foot = { direction = "row", gap = S.space.md, justify = "end", margin = { 2, 0, 0, 0 } }
  if model.date_ok(b, today) then
    foot[#foot + 1] = press({ padding = { 2, 8 }, radius = S.radius.sm, hover = { bg = alpha("Accent", "22") or "Selection" },
      small("Today", "Accent") }, function()
        view.open = false
        model.set_date(c, b, today)
      end)
  end
  foot[#foot + 1] = press({ padding = { 2, 8 }, radius = S.radius.sm, hover = { bg = alpha("Dim", "22") or "Selection" },
    small("Close", "Dim") }, function()
      view.open = false
      model.changed(c)
    end)
  box[#box + 1] = foot
  return box
end

function B.date(E, b)
  local c = E.c
  local view = model.view(c, b)
  local v = model.date_value(b, E.state)
  local label = model.text(b.label or b.key, E.state) .. (b.required and " *" or "")
  local bad = model.problem_shown(c, b)
  local shown = v and model.date_label(v) or model.text(b.placeholder or "Pick a date", E.state)
  local field = press({
    direction = "row", gap = S.space.md, align = "center", align_self = "start", padding = { 6, 10 },
    bg = "InputBackground", radius = S.radius.md, border = 1,
    border_color = bad and "ErrorMsg" or (view.open and "Accent" or "PromptBorder"),
    hover = { border_color = "Accent" }, focus = { border_color = "Accent" }, transition = 120,
    tooltip = "Click for a calendar · ←→ change the day",
    on_key = function(k)
      local d = (k == "left" or k == "h") and -1 or ((k == "right" or k == "l") and 1) or nil
      if not d then return false end
      model.set_date(c, b, model.date_add(v or model.today(), v and d or 0))
      return true
    end,
    txt(shown, v and "Normal" or "Dim", { size = S.size.caption }),
    small(view.open and "▴" or "▾", "Dim"),
  }, function()
    view.open = not view.open
    view.month = v or view.month
    model.changed(c)
  end)
  local col = { direction = "column", gap = 4, small(label, bad and "ErrorMsg" or "Dim"), field, problem(E, b) }
  if view.open then col[#col + 1] = calendar(E, b, view, v) end
  return col
end

local function expand(path)
  if path:sub(1, 2) == "~/" then
    local home = (bone.util and type(bone.util.home_dir) == "function" and bone.util.home_dir()) or os.getenv("HOME") or "~"
    return home .. path:sub(2)
  end
  return path
end

local function exists(path)
  if not (io and io.open) then return true end
  local ok, f = pcall(io.open, path, "rb")
  if not ok then return true end
  if not f then return false end
  f:close()
  return true
end

function B.image(E, b)
  local c = E.c
  local path = expand(model.text(b.path, E.state))
  local alt = model.text(b.alt or "", E.state)
  local name = path:match("[^/\\]+$") or path
  if not exists(path) then
    return small("▣ image not found: " .. path, "ErrorMsg", { wrap = false, text_overflow = "ellipsis" })
  end
  local full = E.width or 600
  local w = tonumber(b.width)
  local h = tonumber(b.height)
  local node = {
    width = min(w or full, full), height = h, max_height = 480, radius = S.radius.md, align_self = "start",
    image = { path = path, fit = "contain" },
    tooltip = (alt ~= "" and (alt .. " · ") or "") .. name .. " · click to open",
    cursor = "pointer", on_click = function() model.open(c, path) end,
  }
  if alt == "" then return node end
  return { direction = "column", gap = 4, align = "start", node, small(alt, "Dim") }
end

function B.kv(E, b)
  local items, lw = {}, 0
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local label = model.text(it.label or it.key, E.state)
      items[#items + 1] = { label = label, value = model.value(it, E.state), tone = it.tone }
      lw = max(lw, cw(label, S.size.small))
    end
  end
  if #items == 0 then return nil end
  lw = min(lw + 12, (E.width or 600) * 0.4)
  local col = { direction = "column" }
  for i, it in ipairs(items) do
    col[#col + 1] = {
      direction = "row", gap = S.space.lg, align = "start", padding = { 4, 0 },
      border = i < #items and { 0, 0, 1, 0 } or nil, border_color = alpha("Dim", "18") or "WinSeparator",
      small(it.label, "Dim", { width = lw, shrink = 0 }),
      txt(it.value, it.tone and model.tone(it.tone) or "Normal", { grow = 1, width = 0, size = S.size.caption, selectable = true }),
    }
  end
  return col
end

function B.tags(E, b)
  local row = { direction = "row", gap = 6, row_gap = 6, flex_wrap = true }
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    local text, tone = it, nil
    if type(it) == "table" then text, tone = it.text or it.label, it.tone end
    local g = model.TONES[tone] and tone ~= "normal" and model.tone(tone) or nil
    row[#row + 1] = { padding = { 2, 9 }, radius = 999, shrink = 0,
      bg = alpha(g or "Dim", g and "24" or "1c") or "Selection",
      border = 1, border_color = alpha(g or "Dim", g and "50" or "30") or "WinSeparator",
      txt(model.text(text, E.state), g or "Normal", { size = S.size.small, wrap = false }) }
  end
  if #row == 0 then return nil end
  return row
end

function B.gauge(E, b, path)
  local v = tonumber(model.data(b, "value", E.state)) or 0
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local frac = model.clamp((v - lo) / (hi - lo), 0, 1)
  local st, moving = track(E, path, { { values = { frac } } })
  local gw = min(E.width or 300, 220)
  local thick = 14
  local R = gw / 2 - thick / 2 - 2
  local cy = R + thick / 2 + 2
  local gh = cy + 18
  local value = (b.prefix and model.text(b.prefix, E.state) or "") .. model.num(v) .. (b.unit and model.text(b.unit, E.state) or "")
  local group = model.tone(b.tone, "Accent")
  local label = model.text(b.label, E.state)
  local node = { width = gw, height = gh, shrink = 0,
    tooltip = (label ~= "" and (label .. ": ") or "") .. value .. ("  (%d%% of %s–%s)"):format(floor(frac * 100 + 0.5), model.num(lo), model.num(hi)),
    canvas = { fps = moving and 60 or 0, draw = function(ctx)
      local D = bone.gui.draw
      local f = values_at(st)[1].values[1]
      local cx = ctx.width / 2
      local function arc(from, to)
        local pts = {}
        local steps = max(2, math.ceil((to - from) * 48))
        for k = 0, steps do
          local a = math.pi * (1 - (from + (to - from) * k / steps))
          pts[#pts + 1] = { cx + math.cos(a) * R, cy - math.sin(a) * R }
        end
        return pts
      end
      local out = {
        D.polyline({ points = arc(0, 1), color = alpha("Dim", "30") or "#80808030", width = thick }),
      }
      if f > 0.004 then out[#out + 1] = D.polyline({ points = arc(0, f), color = color(group), width = thick }) end
      out[#out + 1] = D.text({ x = cx, y = cy - 4, text = value, size = 20, font = "mono", color = color("CanvasValue", color("Normal")),
        align = "center", baseline = "bottom" })
      out[#out + 1] = D.text({ x = cx - R, y = cy + 6, text = model.num(lo), size = 10, color = color("Dim"), align = "center" })
      out[#out + 1] = D.text({ x = cx + R, y = cy + 6, text = model.num(hi), size = 10, color = color("Dim"), align = "center" })
      return out
    end } }
  return { direction = "column", align = "center", align_self = "start", width = gw, gap = 2, node,
    label ~= "" and small(label, "Dim") or nil }
end

function B.timeline(E, b)
  local items, tw = {}, 0
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local t = { time = model.text(it.time or "", E.state), title = model.text(it.title or it.label or "", E.state),
        text = model.text(it.text or "", E.state), tone = it.tone }
      tw = max(tw, cw(t.time, S.size.small))
      items[#items + 1] = t
    end
  end
  if #items == 0 then return nil end
  tw = min(tw + 6, (E.width or 600) / 3)
  local col = { direction = "column" }
  for i, it in ipairs(items) do
    local last = i == #items
    local dot = color(model.tone(it.tone, "Accent"))
    col[#col + 1] = {
      direction = "row", gap = S.space.md, align = "stretch",
      tw > 6 and small(it.time, "Dim", { width = tw, shrink = 0, text_align = "right", wrap = false, margin = { 1, 0, 0, 0 } }) or nil,
      { direction = "column", align = "center", width = 12, shrink = 0,
        not last and { position = "absolute", top = 17, bottom = -3, left = 5, width = 2, radius = 1,
          bg = alpha("Dim", "40") or "WinSeparator" } or nil,
        { width = 10, height = 10, radius = 5, bg = dot, margin = { 4, 0, 0, 0 }, shrink = 0 } },
      { direction = "column", gap = 2, grow = 1, width = 0, padding = { 0, 0, last and 0 or 12, 0 },
        txt(it.title, it.tone and model.tone(it.tone) or "CanvasStrong", { bold = true, size = S.size.caption }),
        it.text ~= "" and small(it.text, "Dim") or nil },
    }
  end
  return col
end

local HEAT = { "50", "85", "bb", "ff" }

local function heat_bg(lvl)
  if lvl <= 0 then return alpha("Dim", "22") or "#80808022" end
  return alpha("Accent", HEAT[lvl]) or color("Accent")
end

local function heat_cell(w, h, lvl, tip)
  return { width = w, height = h, shrink = 0, radius = 2, bg = heat_bg(lvl), tooltip = tip,
    border = 1, border_color = "transparent", hover = { border_color = color("Normal") } }
end

function B.heatmap(E, b)
  local h = model.heat(b, E.state)
  local full = E.width or 600
  if h.kind == "matrix" then
    local ncol = 0
    for _, row in ipairs(h.cells) do ncol = max(ncol, #row) end
    if ncol == 0 then return small("(no data)") end
    local rlw = 0
    for _, r in ipairs(h.rows) do rlw = max(rlw, cw(r, S.size.small)) end
    if rlw > 0 then rlw = min(rlw + 8, full / 3) end
    local size = model.clamp(floor((full - rlw) / ncol) - 3, 10, 44)
    local col = { direction = "column", gap = 3, align = "start" }
    if #h.cols > 0 then
      local head = { direction = "row", gap = 3 }
      if rlw > 0 then head[1] = { width = rlw, shrink = 0 } end
      for j = 1, ncol do
        head[#head + 1] = small(h.cols[j] or "", "Dim", { width = size, shrink = 0, text_align = "center", wrap = false,
          text_overflow = "ellipsis", size = S.size.micro })
      end
      col[#col + 1] = head
    end
    for i, row in ipairs(h.cells) do
      local r = { direction = "row", gap = 3, align = "center" }
      if rlw > 0 then r[1] = small(h.rows[i] or "", "Dim", { width = rlw, shrink = 0, wrap = false, text_overflow = "ellipsis" }) end
      for j = 1, ncol do
        local v = row[j]
        local tip = (h.rows[i] or ("row " .. i)) .. " · " .. (h.cols[j] or ("col " .. j)) .. ": " .. (v and model.num(v, b.unit) or "–")
        r[#r + 1] = heat_cell(size, min(size, 22), model.level(v, h.max), tip)
      end
      col[#col + 1] = r
    end
    return col
  end
  local weeks = h.weeks
  local gap, lead = 3, 28
  local avail = full - lead
  local size = model.clamp(floor(avail / #weeks) - gap, 8, 13)
  local nw = min(#weeks, max(1, floor((avail + gap) / (size + gap))))
  local first = #weeks - nw + 1
  local step = size + gap
  local months = { height = 14, width = lead + nw * step, shrink = 0 }
  local last_at = -100
  local total = 0
  for w = first, #weeks do
    for r = 1, 7 do
      local d = weeks[w][r]
      if d then
        total = total + (d.value or 0)
        if d.day:sub(9, 10) == "01" then
          local at = lead + (w - first) * step
          if at - last_at >= 30 then
            months[#months + 1] = small(MONTHS[tonumber(d.day:sub(6, 7))], "Dim",
              { position = "absolute", left = at, top = 0, size = S.size.micro, wrap = false })
            last_at = at
          end
        end
      end
    end
  end
  local grid = { direction = "row", gap = gap }
  local names = { direction = "column", gap = gap, width = lead - gap, shrink = 0 }
  for r = 1, 7 do
    names[r] = small((r == 1 or r == 3 or r == 5) and WEEKDAYS[r] or "", "Dim",
      { height = size, size = min(S.size.micro, size + 1), wrap = false })
  end
  grid[1] = names
  for w = first, #weeks do
    local colw = { direction = "column", gap = gap, shrink = 0 }
    for r = 1, 7 do
      local d = weeks[w][r]
      if d then
        colw[r] = heat_cell(size, size, model.level(d.value, h.max),
          model.date_label(d.day, true) .. ": " .. model.num(d.value, b.unit))
      else
        colw[r] = { width = size, height = size, shrink = 0 }
      end
    end
    grid[#grid + 1] = colw
  end
  local key = { direction = "row", gap = 3, align = "center", margin = { 2, 0, 0, lead } }
  key[#key + 1] = small("less", "Dim", { size = S.size.micro, margin = { 0, 3, 0, 0 } })
  for lvl = 0, 4 do key[#key + 1] = { width = size, height = size, radius = 2, bg = heat_bg(lvl), shrink = 0 } end
  key[#key + 1] = small("more", "Dim", { size = S.size.micro, margin = { 0, 0, 0, 3 } })
  key[#key + 1] = small("·  " .. model.num(total, b.unit) .. " in " .. nw .. " weeks", "Dim", { size = S.size.micro, margin = { 0, 0, 0, 8 } })
  return { direction = "column", gap = 2, align = "start", months, grid, key }
end

function B.tabs(E, b, path)
  local c = E.c
  local tabs = model.list(b.tabs)
  if #tabs == 0 then return nil end
  local key = b.key or "tab"
  local cur = model.clamp(tonumber(model.get(E.state, key)) or 1, 1, #tabs)
  local names = {}
  for i, tab in ipairs(tabs) do names[i] = model.text(type(tab) == "table" and tab.label or ("Tab " .. i), E.state) end
  local seg = W.segmented(names, cur, function(i)
    model.set(c.state, key, i)
    model.changed(c)
  end)
  local tab = tabs[cur]
  local body = N.blocks(E, type(tab) == "table" and tab.blocks or {}, path .. ".t" .. cur)
  body.id = ("canvas-tab:%s:%s%s.%d"):format(E.container, E.c.key, path, cur)
  body.transition = { duration = 180, easing = "ease-out", enter = { dx = 0, dy = 4 } }
  return { direction = "column", gap = S.space.lg, seg, body }
end

local INLINE = { button = true, toggle = true }

function B.row(E, b, path)
  local kids = {}
  for i, k in ipairs(model.list(b.blocks)) do
    if type(k) == "table" and model.visible(k, E.state) then kids[#kids + 1] = { k, i } end
  end
  if #kids == 0 then return nil end
  local all_inline = true
  for _, k in ipairs(kids) do all_inline = all_inline and INLINE[k[1].type] == true end
  if all_inline then
    local row = { direction = "row", gap = S.space.md, row_gap = S.space.md, flex_wrap = true, align = "center" }
    for _, k in ipairs(kids) do row[#row + 1] = N.block(E, k[1], path .. "." .. k[2]) end
    return row
  end
  local gap, n, full = S.space.xl, #kids, E.width or 600
  local each = (full - gap * (n - 1)) / n
  local side = each >= 240
  local box = { direction = side and "row" or "column", gap = side and gap or S.space.lg, align = side and "start" or "stretch" }
  E.width = side and each or full
  for _, k in ipairs(kids) do
    local node = N.block(E, k[1], path .. "." .. k[2])
    if node then
      box[#box + 1] = side and { direction = "column", grow = 1, width = 0, node } or node
    end
  end
  E.width = full
  return box
end

function B.column(E, b, path)
  return N.blocks(E, b.blocks, path)
end

local function rounded(points, r)
  local out = { points[1] }
  for i = 2, #points - 1 do
    local a, p, z = points[i - 1], points[i], points[i + 1]
    local dx1, dy1, dx2, dy2 = p[1] - a[1], p[2] - a[2], z[1] - p[1], z[2] - p[2]
    local l1, l2 = math.sqrt(dx1 * dx1 + dy1 * dy1), math.sqrt(dx2 * dx2 + dy2 * dy2)
    if l1 > 0.01 and l2 > 0.01 and math.abs(dx1 * dy2 - dy1 * dx2) > 0.01 then
      local k = min(r, l1 / 2, l2 / 2)
      local s = { p[1] - dx1 / l1 * k, p[2] - dy1 / l1 * k }
      local e = { p[1] + dx2 / l2 * k, p[2] + dy2 / l2 * k }
      for t = 0, 4 do
        local u = t / 4
        out[#out + 1] = { (1 - u) ^ 2 * s[1] + 2 * (1 - u) * u * p[1] + u ^ 2 * e[1],
          (1 - u) ^ 2 * s[2] + 2 * (1 - u) * u * p[2] + u ^ 2 * e[2] }
      end
    end
  end
  out[#out + 1] = points[#points]
  return out
end

function B.flow(E, b)
  local c = E.c
  local F = model.flow(b, E.state)
  if #F.boxes == 0 then return small("(no nodes)") end
  local cols = F.w
  for _, wire in ipairs(F.wires) do
    if wire.label then cols = max(cols, wire.label.x + #wire.label.text + 1) end
  end
  local CX, CY, inset = model.clamp(floor((E.width or 600) / max(cols, 1)), 5, 9), 15, 3
  local function X(x) return (x + 0.5) * CX end
  local function Y(y) return (y + 0.5) * CY end
  local wires = {}
  for _, wire in ipairs(F.wires) do
    if not wire.tone then wires[#wires + 1] = wire end
  end
  for _, wire in ipairs(F.wires) do
    if wire.tone then wires[#wires + 1] = wire end
  end
  local node = { width = cols * CX, height = F.h * CY, shrink = 0, canvas = { fps = 0, draw = function()
    local D = bone.gui.draw
    local shapes = {}
    local muted = alpha("Dim", "99") or color("Dim")
    for _, wire in ipairs(wires) do
      local ink = wire.tone and color(model.tone(wire.tone)) or muted
      local pts = {}
      for i, p in ipairs(wire.points) do pts[i] = { X(p[1]), Y(p[2]) } end
      local top, bot = pts[1], pts[#pts]
      local sx = wire.side == "right" and 1 or wire.side == "left" and -1 or 0
      if sx ~= 0 then
        top[1] = top[1] - sx * CX / 2
      else
        top[2] = top[2] - CY / 2 - inset
      end
      bot[2] = bot[2] + CY / 2 + inset
      local head = wire.up and top or bot
      local dx, dy = 0, wire.up and 1 or -1
      if wire.up and sx ~= 0 then dx, dy = sx, 0 end
      local tip = { head[1] + dx * 5, head[2] + dy * 5 }
      head[1], head[2] = head[1] + dx * 11, head[2] + dy * 11
      shapes[#shapes + 1] = D.polyline({ points = rounded(pts, 8), color = ink, width = 1.5 })
      shapes[#shapes + 1] = D.polyline({ points = { tip, { tip[1] + dx * 8 - dy * 4.5, tip[2] + dy * 8 - dx * 4.5 },
        { tip[1] + dx * 8 + dy * 4.5, tip[2] + dy * 8 + dx * 4.5 } }, closed = true, fill = ink, color = ink, width = 1 })
      local l = wire.label
      if l then
        local tc = wire.tone and ink or color("Dim")
        if l.over then
          shapes[#shapes + 1] = D.text({ x = X(l.x) - CX / 2 + #l.text * CX / 2, y = Y(l.y) - 10, text = l.text, size = 11,
            color = tc, align = "center", baseline = "middle" })
        else
          shapes[#shapes + 1] = D.text({ x = X(l.x) - CX / 2, y = Y(l.y), text = l.text, size = 11, color = tc,
            align = "left", baseline = "middle" })
        end
      end
    end
    for _, box in ipairs(F.boxes) do
      local group = box.tone and model.tone(box.tone) or nil
      local dim = box.tone == "dim" or not group
      local x, y, w, h = box.x * CX, box.y * CY + inset, box.w * CX, 3 * CY - 2 * inset
      shapes[#shapes + 1] = D.rect({ x = x, y = y, w = w, h = h, radius = 8,
        fill = dim and (alpha("Dim", "12") or "#80808012") or (alpha(group, box.current and "30" or "1c") or color(group)),
        stroke = dim and (alpha("Dim", group and "66" or "99") or color("Dim")) or color(group),
        width = box.current and 2 or 1.2 })
      local ink = group and color(group) or color("Normal")
      local cx, cy = x + w / 2, y + h / 2
      if box.current then
        local tw = cw(box.label, 13)
        cx = cx + 6
        local tx = cx - tw / 2 - 12
        shapes[#shapes + 1] = D.polyline({ points = { { tx, cy - 4.5 }, { tx + 7, cy }, { tx, cy + 4.5 } }, closed = true,
          fill = ink, color = ink, width = 1 })
      end
      shapes[#shapes + 1] = D.text({ x = cx, y = cy, text = box.label, size = 13, color = ink, align = "center",
        baseline = "middle" })
    end
    return shapes
  end } }
  local holder = { width = cols * CX, height = F.h * CY, shrink = 0, align_self = "start", node }
  for _, box in ipairs(F.boxes) do
    if box.action then
      holder[#holder + 1] = press({ position = "absolute", left = box.x * CX, top = box.y * CY + inset, width = box.w * CX,
        height = 3 * CY - 2 * inset, radius = 8, z = 1, hover = { bg = alpha("Accent", "22") or "#80808022" },
        transition = 120 }, function() model.press(c, box.action, box.label) end)
    end
  end
  return holder
end

function N.block(E, b, path)
  local fn = B[b.type]
  if not fn then return small("canvas: unknown block " .. tostring(b.type), "ErrorMsg") end
  local ok, node = pcall(fn, E, b, path)
  if not ok then return small("canvas: " .. tostring(node), "ErrorMsg") end
  return node
end

local function measure(s)
  return cw(s, S.size.small)
end

function N.blocks(E, list, path)
  local col = { direction = "column", gap = S.space.lg }
  local saved = E.run
  E.run = nil
  list = model.list(list)
  for i, b in ipairs(list) do
    if type(b) == "table" and model.visible(b, E.state) then
      if model.runs(b.type) then
        if not E.run or E.run.type ~= b.type then E.run = model.run(list, i, E.state, measure) end
      else
        E.run = nil
      end
      col[#col + 1] = N.block(E, b, (path or "") .. "." .. i)
    end
  end
  E.run = saved
  return col
end

local function ago(ms)
  local s = floor(ms / 1000)
  if s < 60 then return s .. "s ago" end
  return floor(s / 60) .. "m ago"
end

function N.live(c, toggle)
  if type(c.refresh) ~= "table" or type(c.refresh.command) ~= "string" then return nil end
  local every = model.clamp(c.refresh.every or 5, 1, 3600)
  local on = c.live ~= nil
  local tone = on and "Success" or "Dim"
  local tip = on and ("Updates every " .. every .. "s" .. (c.updated and (", last " .. ago(bone.now() - c.updated)) or ""))
    or "Live updates are paused"
  local click = function() if toggle then toggle(c) end end
  return W.press({
    direction = "row", gap = 6, align = "center", padding = { 3, 10, 3, 8 }, radius = 999, shrink = 0,
    bg = alpha(tone, "1c") or "Selection", hover = { bg = alpha(tone, "34") or "Selection" }, transition = 150,
    tooltip = tip .. (on and " · click to stop" or " · click to resume"),
    { width = 7, height = 7, radius = 4, bg = color(tone), shrink = 0 },
    small(on and ("live · " .. every .. "s") or "paused", tone, { wrap = false }),
    small(on and "■" or "▶", tone, { size = S.size.micro }),
  }, click, "button", false)
end

function N.flash(c)
  local f, tone = model.flashing(c)
  if not f then return nil end
  return small(f, tone or "Success", { wrap = false, text_overflow = "ellipsis", shrink = 1,
    id = "canvas-flash:" .. c.key .. ":" .. tostring(c.flash and c.flash.at),
    transition = { duration = 160, enter = { dx = 6, dy = 0 } } })
end

function N.status(E)
  local c = E.c
  local col = { direction = "column", gap = S.space.sm }
  if model.waiting(c) then
    col[#col + 1] = small("◆ waiting for you: a button sends your answer", "Accent")
  elseif c.submitted then
    col[#col + 1] = small("✓ sent", "Success")
  end
  if not E.header then
    col[#col + 1] = N.flash(c)
    local live = N.live(c, E.toggle_live)
    if live then
      live.align_self = "start"
      col[#col + 1] = live
    end
  end
  if c.live_error then col[#col + 1] = small("! " .. c.live_error, "ErrorMsg") end
  if #col == 0 then return nil end
  return col
end

function N.render(c, width, opts)
  opts = opts or {}
  local E = { c = c, state = c.state, container = opts.container or "chat", width = width, toggle_live = opts.toggle_live,
    header = opts.header }
  local body = N.blocks(E, c.blocks, "")
  body[#body + 1] = N.status(E)
  return body, E.anim
end

N.S, N.W, N.color, N.small, N.txt = S, W, color, small, txt

return N
