local model = require("canvas.model")

local N = {}
local B = {}

local floor, max, min = math.floor, math.max, math.min
local ANIM = 420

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

local charts = {}

function charts.bar(E, b, labels, series, path)
  local st, moving = track(E, path, series)
  local _, hi = model.range(series, b)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local ns = max(#series, 1)
  local thick = ns > 1 and 10 or 16
  local rowh = thick * ns + 10
  local lw = 0
  for i = 1, count do lw = max(lw, cw(labels[i] or "", 12)) end
  local unit = b.unit
  return canvas(count * rowh, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    local cur = values_at(st)
    local labw = min(lw, ctx.width * 0.35)
    local x0 = labw > 0 and labw + 10 or 0
    local vw = 0
    for _, s in ipairs(series) do
      for _, v in ipairs(s.values) do vw = max(vw, cw(model.num(v, unit), 11)) end
    end
    local room = max(10, ctx.width - x0 - vw - 8)
    for i = 1, count do
      local y = (i - 1) * rowh + 5
      if labw > 0 then
        shapes[#shapes + 1] = D.text({ x = 0, y = y + thick * ns / 2 - 1, text = labels[i] or "", size = 12,
          color = color("Dim"), baseline = "middle" })
      end
      for si, s in ipairs(cur) do
        local v = s.values[i] or 0
        local w = max(0, v / hi * room)
        local by = y + (si - 1) * thick
        shapes[#shapes + 1] = D.rect({ x = x0, y = by, w = room, h = thick - 2, radius = 3, fill = alpha("Dim", "18") or "#80808018" })
        if w > 0.5 then
          shapes[#shapes + 1] = D.rect({ x = x0, y = by, w = w, h = thick - 2, radius = 3, fill = color(s.group) })
        end
        shapes[#shapes + 1] = D.text({ x = x0 + w + 6, y = by + (thick - 2) / 2, text = model.num(series[si].values[i] or 0, unit),
          size = 11, font = "mono", color = color("Dim"), baseline = "middle" })
      end
    end
    return shapes
  end)
end

local function axes(D, shapes, ctx, lo, hi, unit, pad)
  local top, bottom = pad.top, ctx.height - pad.bottom
  for k = 0, 3 do
    local y = top + (bottom - top) * k / 3
    local v = hi - (hi - lo) * k / 3
    shapes[#shapes + 1] = D.line({ x1 = pad.left, y1 = y, x2 = ctx.width, y2 = y, color = alpha("Dim", "30") or "#80808030", width = 1 })
    shapes[#shapes + 1] = D.text({ x = pad.left - 6, y = y, text = model.num(v, unit), size = 10, font = "mono",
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

local function axis_pad(lo, hi, unit)
  local w = max(cw(model.num(hi, unit), 10), cw(model.num(lo, unit), 10), cw(model.num((hi + lo) / 2, unit), 10))
  return { left = w + 10, top = 6, bottom = 22 }
end

function charts.column(E, b, labels, series, path)
  local st, moving = track(E, path, series)
  local lo, hi = model.range(series, b)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local h = model.clamp(b.height or 8, 3, 30) * 22
  local unit = b.unit
  return canvas(h, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    local pad = axis_pad(lo, hi, unit)
    axes(D, shapes, ctx, lo, hi, unit, pad)
    local cur = values_at(st)
    local slot = (ctx.width - pad.left) / max(count, 1)
    local ns = max(#cur, 1)
    local bw = min(36, max(2, (slot * 0.7) / ns))
    local base = ctx.height - pad.bottom
    local span = base - pad.top
    local xs = {}
    for g = 1, count do
      local cx = pad.left + (g - 0.5) * slot
      xs[g] = cx
      local x = cx - bw * ns / 2
      for si, s in ipairs(cur) do
        local v = model.clamp(s.values[g] or lo, lo, hi)
        local hh = (v - lo) / (hi - lo) * span
        if hh > 0.5 then
          shapes[#shapes + 1] = D.rect({ x = x + (si - 1) * bw, y = base - hh, w = max(1, bw - 2), h = hh,
            radius = min(3, bw / 3), fill = color(s.group) })
        end
      end
    end
    xlabels(D, shapes, ctx, labels, xs, pad)
    return shapes
  end)
end

function charts.line(E, b, labels, series, path)
  local st, moving = track(E, path, series)
  local lo, hi = model.range(series, b)
  local h = model.clamp(b.height or 8, 2, 30) * 22
  local unit = b.unit
  return canvas(h, moving, function(ctx)
    local D = bone.gui.draw
    local shapes = {}
    local pad = axis_pad(lo, hi, unit)
    axes(D, shapes, ctx, lo, hi, unit, pad)
    local cur = values_at(st)
    local base = ctx.height - pad.bottom
    local span = base - pad.top
    local x0, x1 = pad.left + 4, ctx.width - 4
    local xs = {}
    for _, s in ipairs(cur) do
      local n = #s.values
      local pts = {}
      for i, v in ipairs(s.values) do
        local x = n > 1 and x0 + (i - 1) / (n - 1) * (x1 - x0) or (x0 + x1) / 2
        xs[i] = x
        pts[i] = { x, base - (model.clamp(v, lo, hi) - lo) / (hi - lo) * span }
      end
      local ink = color(s.group)
      if #cur == 1 and n > 1 then
        local area = { { pts[1][1], base } }
        for _, p in ipairs(pts) do area[#area + 1] = p end
        area[#area + 1] = { pts[n][1], base }
        local fill = alpha(s.group, "26")
        if fill then
          shapes[#shapes + 1] = D.polyline({ points = area, closed = true, fill = fill, color = alpha(s.group, "00"), width = 0 })
        end
      end
      if n > 1 then shapes[#shapes + 1] = D.polyline({ points = pts, color = ink, width = 2 }) end
      if n <= 40 then
        for _, p in ipairs(pts) do shapes[#shapes + 1] = D.circle({ x = p[1], y = p[2], r = n == 1 and 4 or 2.5, fill = ink }) end
      end
    end
    xlabels(D, shapes, ctx, labels, xs, pad)
    return shapes
  end)
end

function charts.spark(E, b, _, series, path)
  local st, moving = track(E, path, series)
  local col = { direction = "column", gap = S.space.sm }
  for si, s in ipairs(series) do
    local lo, hi = model.range({ s }, { chart = "spark", min = b.min, max = b.max })
    col[#col + 1] = {
      direction = "row", gap = S.space.md, align = "center",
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
  local keys = { direction = "column", gap = 3, grow = 1, width = 0, min_width = 140, justify = "center" }
  for i, v in ipairs(values) do
    keys[#keys + 1] = {
      direction = "row", gap = S.space.sm + 2, align = "center",
      { width = 9, height = 9, radius = 2, bg = color(groups[i]), shrink = 0 },
      txt(labels[i] or ("#" .. i), "Normal", { size = S.size.caption, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" }),
      txt(model.num(v, b.unit), "Dim", { size = S.size.small, font = "mono", shrink = 0 }),
      txt(("%.1f%%"):format(max(v, 0) / total * 100), "Dim", { size = S.size.small, font = "mono", width = 48, text_align = "right", shrink = 0 }),
    }
  end
  return { direction = "row", gap = S.space.xl, align = "center", flex_wrap = true, pie, keys }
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

function B.progress(E, b)
  local v = tonumber(model.data(b, "value", E.state)) or 0
  local top = tonumber(b.max) or (v > 1 and 100 or 1)
  local frac = model.clamp(v / (top ~= 0 and top or 1), 0, 1)
  local label = model.text(b.label, E.state)
  local right = b.text and model.text(b.text, E.state) or (("%d%%"):format(floor(frac * 100 + 0.5)))
  return {
    direction = "row", gap = S.space.md, align = "center",
    label ~= "" and small(label, "Dim", { shrink = 0, max_width = "40%" }) or nil,
    { grow = 1, width = 0, height = 8, radius = 4, bg = alpha("Dim", "26") or "Selection", overflow = "hidden",
      { width = ("%.2f%%"):format(frac * 100), height = 8, radius = 4, bg = color(model.tone(b.tone, "Accent")) } },
    small(right, "Dim", { font = "mono", shrink = 0 }),
  }
end

local function delta(d, good)
  if d == nil or d == "" or d == bone.json.null then return nil end
  local n = tonumber(d) or tonumber(tostring(d):match("^[%+%-]?[%d%.]+"))
  local s = type(d) == "number" and ((d > 0 and "+" or "") .. model.num(d)) or tostring(d)
  if not n or n == 0 then return s, "Dim" end
  local up = n > 0
  local fine = (good == "down") ~= up
  return (up and "▲ " or "▼ ") .. s:gsub("^[%+%-]", ""), fine and "Success" or "ErrorMsg"
end

function B.stats(E, b)
  local row = { direction = "row", gap = S.space.md, flex_wrap = true }
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local value = it.bind and model.get(E.state, it.bind) or it.value
      local shown = type(value) == "number" and model.num(value, it.unit) or (model.text(value, E.state) .. (it.unit or ""))
      local d, dg = delta(it.delta, it.good or b.good)
      row[#row + 1] = {
        direction = "column", gap = 2, grow = 1, min_width = 120, padding = { 8, 12 },
        radius = S.radius.lg, bg = alpha("Dim", "12") or "Selection",
        border = 1, border_color = alpha("Dim", "22") or "WinSeparator",
        small(model.text(it.label, E.state), "Dim", { wrap = false, text_overflow = "ellipsis" }),
        txt(shown, it.tone and model.tone(it.tone) or "CanvasValue", { bold = true, size = S.size.title, wrap = false }),
        d and small(d, dg) or nil,
      }
    end
  end
  return row
end

local function cell(v)
  if type(v) == "number" then
    if v == floor(v) and math.abs(v) < 1e15 then return ("%d"):format(v) end
    return (("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", ""))
  end
  if v == nil or v == bone.json.null then return "" end
  if type(v) == "boolean" then return v and "yes" or "no" end
  if type(v) == "table" then return bone.json.encode(v) end
  return tostring(v)
end

function B.table(E, b)
  local cols = model.list(b.columns)
  local rows = model.list(model.data(b, "rows", E.state))
  if #cols == 0 and type(rows[1]) == "table" then
    if #rows[1] > 0 then
      for i = 1, #rows[1] do cols[i] = "" end
    else
      for k in pairs(rows[1]) do cols[#cols + 1] = k end
      table.sort(cols)
    end
  end
  local n = #cols
  if n == 0 then return nil end
  local limit = model.clamp(b.max or 40, 1, 500)
  local grid, numeric, w = {}, {}, {}
  for j = 1, n do numeric[j], w[j] = true, max(3, #cell(cols[j])) end
  for i, r in ipairs(rows) do
    if i > limit then break end
    local line = {}
    for j = 1, n do
      local v = type(r) == "table" and (r[j] ~= nil and r[j] or r[cols[j]]) or (j == 1 and r or nil)
      line[j] = cell(v)
      if line[j] ~= "" and type(v) ~= "number" and not tonumber(line[j]) then numeric[j] = false end
      w[j] = max(w[j], min(#line[j], 40))
    end
    grid[#grid + 1] = line
  end
  local function row(values, head)
    local r = { direction = "row", gap = S.space.lg, padding = { 4, 8 } }
    for j = 1, n do
      r[#r + 1] = txt(values[j], head and "CanvasHeader" or "Normal", {
        grow = w[j], width = 0, size = head and S.size.small or S.size.caption, bold = head or nil,
        font = (numeric[j] and not head) and "mono" or nil, text_align = numeric[j] and "right" or "left",
        wrap = false, text_overflow = "ellipsis",
      })
    end
    return r
  end
  local col = { direction = "column", radius = S.radius.md, border = 1, border_color = alpha("Dim", "22") or "WinSeparator",
    overflow = "hidden" }
  local has_head = false
  for j = 1, n do has_head = has_head or cell(cols[j]) ~= "" end
  if has_head then
    local head = {}
    for j = 1, n do head[j] = cell(cols[j]) end
    local h = row(head, true)
    h.bg = alpha("Dim", "14")
    col[#col + 1] = h
  end
  for i, line in ipairs(grid) do
    local r = row(line)
    if i % 2 == 0 then r.bg = alpha("Dim", "0c") end
    col[#col + 1] = r
  end
  if #rows > limit then col[#col + 1] = small(("… %d more rows"):format(#rows - limit), "Dim", { padding = { 4, 8 } }) end
  return col
end

function B.button(E, b)
  local c = E.c
  local label = model.text(b.label or "OK", E.state)
  local node = W.button(label, function() model.press(c, b.action, label) end, b.primary == true, false,
    { size = S.size.caption, padding = { 5, 12 } })
  node.align_self = "start"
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
  return W.press({ direction = "row", gap = S.space.md, align = "center", align_self = "start", padding = { 2, 4 },
    radius = S.radius.sm, W.switch(on), txt(label) }, flip, "switch", false)
end

function B.input(E, b)
  local c = E.c
  local value = model.get(E.state, b.key)
  value = value == nil and "" or tostring(value)
  local label = b.label and model.text(b.label, E.state) or nil
  local id = ("canvas:%s:%s:%s"):format(E.container, c.key, b.key)
  local field = {
    id = id, padding = { 6, 10 }, bg = "InputBackground", radius = S.radius.md, border = 1,
    border_color = "PromptBorder", grow = 1, width = 0,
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
  if not label then return field end
  return { direction = "column", gap = 4, small(label), { direction = "row", field } }
end

function B.choice(E, b)
  local c = E.c
  local opts = model.options(b, E.state)
  local col = { direction = "column", gap = 6 }
  if b.label then col[#col + 1] = small(model.text(b.label, E.state)) end
  local chars = 0
  for _, o in ipairs(opts) do chars = chars + #o.label end
  if not b.multiple and #opts <= 6 and chars <= 60 then
    local names, current = {}, 0
    for i, o in ipairs(opts) do
      names[i] = o.label
      if model.chosen(b, E.state, o.value) then current = i end
    end
    col[#col + 1] = W.segmented(names, current, function(i) model.choose(c, b, opts[i].value) end)
    return col
  end
  local wrap = { direction = "row", gap = S.space.lg, row_gap = 6, flex_wrap = true }
  for _, o in ipairs(opts) do
    local on = model.chosen(b, E.state, o.value)
    local mark = W.checkbox(on)
    if not b.multiple then mark.radius = 7 end
    wrap[#wrap + 1] = W.press({ direction = "row", gap = 6, align = "center", padding = { 2, 4 }, radius = S.radius.sm,
      mark, txt(o.label, "Normal", { size = S.size.caption }) }, function() model.choose(c, b, o.value) end, "option", false)
  end
  col[#col + 1] = wrap
  return col
end

function B.slider(E, b)
  local c = E.c
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local v = model.clamp(tonumber(model.get(E.state, b.key)) or lo, lo, hi)
  local frac = (v - lo) / (hi - lo)
  local label = model.text(b.label or b.key, E.state)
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
    small(label, "Dim", { shrink = 0, max_width = "35%" }),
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
    txt(model.num(v, b.unit), "CanvasValue", { font = "mono", size = S.size.caption, bold = true, shrink = 0, min_width = 36,
      text_align = "right" }),
  }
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
  return { direction = "column", gap = S.space.md, seg, body }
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
  local row = { direction = "row", gap = all_inline and S.space.md or S.space.xl, row_gap = S.space.md,
    flex_wrap = true, align = all_inline and "center" or "start" }
  for _, k in ipairs(kids) do
    local node = N.block(E, k[1], path .. "." .. k[2])
    if node then
      if all_inline then
        row[#row + 1] = node
      else
        row[#row + 1] = { direction = "column", grow = 1, width = 0, min_width = 200, node }
      end
    end
  end
  return row
end

function B.column(E, b, path)
  return N.blocks(E, b.blocks, path)
end

function N.block(E, b, path)
  local fn = B[b.type]
  if not fn then return small("canvas: unknown block " .. tostring(b.type), "ErrorMsg") end
  local ok, node = pcall(fn, E, b, path)
  if not ok then return small("canvas: " .. tostring(node), "ErrorMsg") end
  return node
end

function N.blocks(E, list, path)
  local col = { direction = "column", gap = S.space.lg }
  for i, b in ipairs(model.list(list)) do
    if type(b) == "table" and model.visible(b, E.state) then
      col[#col + 1] = N.block(E, b, (path or "") .. "." .. i)
    end
  end
  return col
end

local function ago(ms)
  local s = floor(ms / 1000)
  if s < 60 then return s .. "s ago" end
  return floor(s / 60) .. "m ago"
end

function N.status(E)
  local c = E.c
  local col = { direction = "column", gap = S.space.sm }
  if model.waiting(c) then
    col[#col + 1] = small("◆ waiting for you: a button sends your answer", "Accent")
  elseif c.submitted then
    col[#col + 1] = small("✓ sent", "Success")
  end
  if type(c.refresh) == "table" and c.refresh.command then
    local every = model.clamp(c.refresh.every or 5, 1, 3600)
    local toggle = E.toggle_live
    col[#col + 1] = {
      direction = "row", gap = S.space.md, align = "center",
      c.live and { width = 7, height = 7, radius = 4, bg = color("Success") } or nil,
      small(c.live and ("live · every " .. every .. "s" .. (c.updated and (" · " .. ago(bone.now() - c.updated)) or ""))
        or "paused"),
      W.button(c.live and "Stop" or "▶ Live", function() if toggle then toggle(c) end end, false, false,
        { size = S.size.small, padding = { 2, 8 } }),
    }
    if c.live_error then col[#col + 1] = small("! " .. c.live_error, "ErrorMsg") end
  end
  if #col == 0 then return nil end
  return col
end

function N.render(c, width, opts)
  opts = opts or {}
  local E = { c = c, state = c.state, container = opts.container or "chat", width = width, toggle_live = opts.toggle_live }
  local body = N.blocks(E, c.blocks, "")
  body[#body + 1] = N.status(E)
  return body, E.anim
end

N.S, N.W, N.color, N.small, N.txt = S, W, color, small, txt

return N
