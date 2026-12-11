local P = require("canvas.patch")

local M = {}

M.canvases = {}
M.listeners = {}
M.saved = {}

M.TONES = {
  normal = "Normal", dim = "Dim", accent = "Accent", success = "Success",
  warning = "WarningMsg", error = "ErrorMsg",
}
M.SERIES = { "CanvasSeries1", "CanvasSeries2", "CanvasSeries3", "CanvasSeries4", "CanvasSeries5", "CanvasSeries6" }

for i, link in ipairs({ "Accent", "Success", "WarningMsg", "ErrorMsg", "ToolPath", "MdLink" }) do
  bone.hl.set(M.SERIES[i], { link = link, default = true })
end
bone.hl.set("CanvasTitle", { link = "Accent", bold = true, default = true })
bone.hl.set("CanvasHeading", { link = "Normal", bold = true, default = true })
bone.hl.set("CanvasStrong", { link = "Normal", bold = true, default = true })
bone.hl.set("CanvasHeader", { link = "Dim", bold = true, default = true })
bone.hl.set("CanvasValue", { link = "Normal", bold = true, default = true })

M.get, M.set, M.copy = P.get, P.set, P.copy

function M.tone(t, fallback)
  return M.TONES[t] or fallback or "Normal"
end

function M.series_group(i, tone)
  return M.TONES[tone] or M.SERIES[(i - 1) % #M.SERIES + 1]
end

function M.clamp(v, lo, hi)
  v = tonumber(v) or lo
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function M.truthy(v)
  return v ~= nil and v ~= false and v ~= "" and v ~= 0 and v ~= bone.json.null
end

function M.num(v, unit)
  if type(v) ~= "number" then
    if v == nil or v == bone.json.null then return "" end
    return tostring(v) .. (unit or "")
  end
  local a, s = math.abs(v), nil
  if a >= 1e9 then
    s = ("%.1fB"):format(v / 1e9)
  elseif a >= 1e6 then
    s = ("%.1fM"):format(v / 1e6)
  elseif a >= 1e4 then
    s = ("%.1fk"):format(v / 1e3)
  elseif v == math.floor(v) then
    s = ("%d"):format(v)
  else
    s = ("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", "")
  end
  s = s:gsub("%.0([kMB])$", "%1")
  return s .. (unit or "")
end

function M.ticks(lo, hi, count)
  count = count or 4
  local span = hi - lo
  if span <= 0 then span = math.abs(hi) > 0 and math.abs(hi) or 1 end
  local raw = span / count
  local mag = 10 ^ math.floor(math.log10(raw))
  local f = raw / mag
  local step = (f <= 1 and 1 or f <= 2 and 2 or f <= 2.5 and 2.5 or f <= 5 and 5 or 10) * mag
  local a = math.floor(lo / step + 1e-9) * step
  local z = math.ceil(hi / step - 1e-9) * step
  if z <= a then z = a + step end
  local list = {}
  for k = 0, math.floor((z - a) / step + 0.5) do
    list[#list + 1] = math.floor((a + k * step) / step + 0.5) * step
  end
  return a, z, list
end

function M.value(it, state)
  local v = it.value
  if it.bind ~= nil then
    local b = M.get(state, it.bind)
    if b ~= nil then v = b end
  end
  local s = type(v) == "number" and M.num(v) or M.text(v, state)
  return (it.prefix and M.text(it.prefix, state) or "") .. s .. (it.unit and M.text(it.unit, state) or "")
end

function M.numbers(v, state)
  if type(v) == "string" then v = M.get(state, v) end
  local out = {}
  if type(v) ~= "table" then return out end
  for _, x in ipairs(v) do out[#out + 1] = tonumber(x) or 0 end
  return out
end

function M.delta(d, good)
  if d == nil or d == "" or d == bone.json.null then return nil end
  local n = tonumber(d) or tonumber(tostring(d):match("^[%+%-]?[%d%.]+"))
  local s = type(d) == "number" and M.num(math.abs(d)) or tostring(d):gsub("^[%+%-]", "")
  if not n or n == 0 then return s, "Dim" end
  local up = n > 0
  local fine = (good == "down") ~= up
  return (up and "▲ " or "▼ ") .. s, fine and "Success" or "ErrorMsg"
end

local function cell_text(v)
  if type(v) == "number" then
    if v == math.floor(v) and math.abs(v) < 1e15 then return ("%d"):format(v) end
    return (("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", ""))
  end
  if v == nil or v == bone.json.null then return "" end
  if type(v) == "boolean" then return v and "yes" or "no" end
  if type(v) == "table" then return bone.json.encode(v) end
  return tostring(v)
end

function M.cell(v)
  if type(v) == "table" and (v.text ~= nil or v.value ~= nil) then
    local raw = v.value ~= nil and v.value or v.text
    return cell_text(v.text ~= nil and v.text or v.value), v.tone, raw
  end
  return cell_text(v), nil, v
end

function M.view(c, b)
  c.views = c.views or setmetatable({}, { __mode = "k" })
  local v = c.views[b]
  if not v then
    v = {}
    c.views[b] = v
  end
  return v
end

local function finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function sort_key(raw, text)
  if finite(raw) then return raw end
  local n = tonumber((tostring(text):gsub("[%%,$€£%s]", "")))
  if finite(n) then return n end
  return tostring(text):lower()
end

local function before(a, b)
  local na, nb = type(a) == "number", type(b) == "number"
  if na ~= nb then return na end
  return a < b
end

local function encode(v)
  local ok, s = pcall(bone.json.encode, v)
  return ok and s or tostring(v)
end

function M.table(b, state, view)
  view = view or {}
  local cols = {}
  for i, c in ipairs(M.list(b.columns)) do cols[i] = M.cell(c) end
  local rows = M.list(M.data(b, "rows", state))
  local keys = {}
  if #cols == 0 and type(rows[1]) == "table" then
    if #rows[1] > 0 then
      for i = 1, #rows[1] do cols[i] = "" end
    else
      for k in pairs(rows[1]) do keys[#keys + 1] = k end
      table.sort(keys)
      for i, k in ipairs(keys) do cols[i] = k end
    end
  end
  local n = #cols
  local out = { cols = cols, rows = {}, numeric = {}, head = false, more = 0, page = 1, pages = 1, total = 0 }
  if n == 0 then return out end
  for j = 1, n do
    out.numeric[j] = true
    out.head = out.head or cols[j] ~= ""
  end
  local limit = M.clamp(b.max or 500, 1, 500)
  local any, all = {}, {}
  for i, r in ipairs(rows) do
    if i > limit then
      out.more = #rows - limit
      break
    end
    local line = { index = i, raw = r }
    for j = 1, n do
      local v
      if type(r) == "table" then
        v = r[j]
        if v == nil then v = r[keys[j] or cols[j]] end
      elseif j == 1 then
        v = r
      end
      local text, tone, raw = M.cell(v)
      line[j] = { text = text, tone = tone, key = sort_key(raw, text) }
      if text ~= "" then
        any[j] = true
        if not finite(raw) and not finite(tonumber((text:gsub("[%%,$€£]", "")))) then out.numeric[j] = false end
      end
    end
    all[#all + 1] = line
  end
  for j = 1, n do out.numeric[j] = out.numeric[j] and any[j] == true end
  out.total = #all
  out.sortable = b.sort ~= false and out.head and #all > 1
  out.selectable = type(b.select) == "string"
  local sj = out.sortable and tonumber(view.sort)
  if sj and sj >= 1 and sj <= n then
    out.sort, out.desc = sj, view.desc == true
    table.sort(all, function(x, y)
      local a, z = x[sj].key, y[sj].key
      if a == z then return x.index < y.index end
      if out.desc then return before(z, a) end
      return before(a, z)
    end)
  end
  local per = b.page == nil and 10 or M.clamp(b.page, 0, 500)
  if per == 0 then per = 500 end
  out.per = per
  out.pages = math.max(1, math.ceil(#all / per))
  out.page = M.clamp(view.page or 1, 1, out.pages)
  local want = out.selectable and M.get(state, b.select)
  want = want ~= nil and encode(want) or nil
  for i = (out.page - 1) * per + 1, math.min(#all, out.page * per) do
    local line = all[i]
    if want and encode(M.row_value(b, out, line.raw)) == want then line.selected = true end
    out.rows[#out.rows + 1] = line
  end
  return out
end

function M.row_value(b, t, raw)
  if type(raw) ~= "table" or raw[1] == nil or not t.head then return raw end
  local obj = {}
  for j, name in ipairs(t.cols) do
    local _, _, v = M.cell(raw[j])
    obj[name ~= "" and name or tostring(j)] = v
  end
  return obj
end

function M.sort_by(c, b, j)
  local v = M.view(c, b)
  if v.sort == j then
    if v.desc then v.sort, v.desc = nil, nil else v.desc = true end
  else
    v.sort, v.desc = j, false
  end
  v.page = 1
  M.changed(c)
end

function M.turn_page(c, b, to)
  M.view(c, b).page = to
  M.changed(c)
end

function M.select_row(c, b, t, line)
  M.set(c.state, b.select, M.copy(M.row_value(b, t, line.raw)))
  if b.action then M.press(c, b.action, "row " .. line.index) else M.changed(c) end
end

function M.progress(b, state)
  local v = tonumber(M.data(b, "value", state)) or 0
  local top = tonumber(b.max) or (v > 1 and 100 or 1)
  local frac = M.clamp(v / (top ~= 0 and top or 1), 0, 1)
  local right = b.text and M.text(b.text, state) or (("%d%%"):format(math.floor(frac * 100 + 0.5)))
  return M.text(b.label, state), right, frac
end

function M.slider(b, state)
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local v = M.clamp(tonumber(M.get(state, b.key)) or lo, lo, hi)
  return M.text(b.label or b.key, state), M.num(v, b.unit), v, lo, hi
end

function M.number(b, state)
  local lo, hi = tonumber(b.min) or -math.huge, tonumber(b.max) or math.huge
  local v = tonumber(M.get(state, b.key)) or (lo > -math.huge and lo or 0)
  return M.text(b.label or b.key, state), M.num(v, b.unit), v, lo, hi
end

function M.step(c, b, dir)
  local _, _, v, lo, hi = M.number(b, c.state)
  local step = tonumber(b.step) or 1
  if step <= 0 then step = 1 end
  local base = lo > -math.huge and lo or 0
  local nv = M.clamp(v + dir * step, lo, hi)
  nv = base + math.floor((nv - base) / step + 0.5) * step
  nv = M.clamp(tonumber(("%.10g"):format(nv)), lo, hi)
  M.set(c.state, b.key, nv)
  if b.action then M.press(c, b.action, M.text(b.label or b.key, c.state)) else M.changed(c) end
end

local RUN = { progress = M.progress, slider = M.slider, number = M.number }

function M.run(list, i, state, measure)
  local kind = list[i].type
  local run = { type = kind, lw = 0, rw = 0 }
  for j = i, #list do
    local b = list[j]
    if type(b) ~= "table" then break end
    if M.visible(b, state) then
      if b.type ~= kind then break end
      local l, r = RUN[kind](b, state)
      run.lw, run.rw = math.max(run.lw, measure(l)), math.max(run.rw, measure(r))
    end
  end
  return run
end

function M.runs(kind)
  return RUN[kind] ~= nil
end

function M.flashing(c)
  if c.flash and bone.now() - c.flash.at < 2500 then return c.flash.text, c.flash.tone or "Success" end
  return nil
end

function M.text(s, state)
  if type(s) == "number" then return M.num(s) end
  if s == nil or s == bone.json.null then return "" end
  if type(s) ~= "string" then return tostring(s) end
  return (s:gsub("{([%w_][%w_%.]*)}", function(p)
    local v = M.get(state, p)
    if v == nil then return nil end
    if type(v) == "number" then return M.num(v) end
    if type(v) == "table" then return bone.json.encode(v) end
    return tostring(v)
  end))
end

function M.data(b, field, state)
  if b.bind ~= nil then
    local v = M.get(state, b.bind)
    if v ~= nil then return v end
  end
  return b[field]
end

function M.visible(b, state)
  local w = b.when
  if w == nil then return true end
  if type(w) == "string" then
    if w:sub(1, 1) == "!" then return not M.truthy(M.get(state, w:sub(2))) end
    return M.truthy(M.get(state, w))
  end
  if type(w) == "table" then
    for k, v in pairs(w) do
      if M.get(state, k) ~= v then return false end
    end
  end
  return true
end

function M.list(v)
  return type(v) == "table" and v or {}
end

function M.chart(b, state)
  local d = b.bind ~= nil and M.get(state, b.bind) or nil
  local labels, series, items = b.labels, b.series, b.items
  if type(d) == "table" then
    if d.series or d.labels or d.values or d.items then
      labels = d.labels or labels
      items = d.items or items
      series = d.series or (d.values and { { name = b.name, values = d.values } }) or series
    elseif type(d[1]) == "number" then
      series = { { name = b.name, values = d } }
    elseif type(d[1]) == "table" and d[1].values then
      series = d
    elseif type(d[1]) == "table" then
      items = d
    end
  end
  if not series and b.values then series = { { name = b.name, values = b.values } } end
  if type(items) == "table" and #items > 0 and not series then
    local ls, vs = {}, {}
    for i, it in ipairs(items) do
      ls[i] = M.text(type(it) == "table" and it.label or "", state)
      vs[i] = type(it) == "table" and it.value or it
    end
    labels, series = ls, { { name = b.name, values = vs } }
  end
  local out = {}
  for _, s in ipairs(M.list(series)) do
    if type(s) == "table" then
      local vals = {}
      for j, v in ipairs(M.list(s.values)) do vals[j] = tonumber(v) or 0 end
      out[#out + 1] = { name = s.name and M.text(s.name, state) or nil, values = vals, group = M.series_group(#out + 1, s.tone) }
    end
  end
  local ls = {}
  for i, l in ipairs(M.list(labels)) do ls[i] = M.text(l, state) end
  return ls, out
end

function M.stacked(b, series)
  return b.stacked == true and #series > 1 and b.chart ~= "line" and b.chart ~= "spark" and b.chart ~= "pie"
end

function M.stack(series)
  local n = 0
  for _, s in ipairs(series) do n = math.max(n, #s.values) end
  local pos, neg, out = {}, {}, {}
  for si, s in ipairs(series) do
    local lo, hi = {}, {}
    for i = 1, n do
      local v = s.values[i] or 0
      if v >= 0 then
        lo[i] = pos[i] or 0
        hi[i] = lo[i] + v
        pos[i] = hi[i]
      else
        hi[i] = neg[i] or 0
        lo[i] = hi[i] + v
        neg[i] = lo[i]
      end
    end
    out[si] = { lo = lo, hi = hi }
  end
  return out, n
end

function M.spans(b, series)
  if M.stacked(b, series) then return M.stack(series) end
  local out = {}
  for si, s in ipairs(series) do
    local lo, hi = {}, {}
    for i, v in ipairs(s.values) do lo[i], hi[i] = math.min(0, v), math.max(0, v) end
    out[si] = { lo = lo, hi = hi }
  end
  return out
end

function M.range(series, b)
  local lo, hi
  local function see(v)
    lo = (lo == nil or v < lo) and v or lo
    hi = (hi == nil or v > hi) and v or hi
  end
  if M.stacked(b, series) then
    for _, s in ipairs(M.stack(series)) do
      for i = 1, #s.lo do see(s.lo[i]) see(s.hi[i]) end
    end
  else
    for _, s in ipairs(series) do
      for _, v in ipairs(s.values) do see(v) end
    end
  end
  lo, hi = lo or 0, hi or 0
  if b.chart ~= "line" and b.chart ~= "spark" then
    lo, hi = math.min(lo, 0), math.max(hi, 0)
  end
  if tonumber(b.min) then lo = tonumber(b.min) end
  if tonumber(b.max) then hi = tonumber(b.max) end
  if hi <= lo then hi = lo + 1 end
  return lo, hi
end

function M.axis(series, b, count)
  local lo, hi = M.range(series, b)
  local a, z, ticks = M.ticks(lo, hi, count)
  if tonumber(b.min) then a = lo end
  if tonumber(b.max) then z = hi end
  local keep = {}
  for _, t in ipairs(ticks) do
    if t >= a - 1e-9 and t <= z + 1e-9 then keep[#keep + 1] = t end
  end
  return a, z, keep
end

function M.point_text(labels, series, i, unit)
  local parts = {}
  for _, s in ipairs(series) do
    local v = s.values[i]
    if v ~= nil then
      parts[#parts + 1] = ((#series > 1 or s.name) and ((s.name or "value") .. " ") or "") .. M.num(v, unit)
    end
  end
  local head = labels[i] and labels[i] ~= "" and labels[i] or ("#" .. i)
  return head, parts
end

function M.options(b, state)
  local out = {}
  for i, o in ipairs(M.list(M.data(b, "options", state))) do
    if type(o) == "table" then
      out[i] = { label = M.text(o.label or o.value, state), value = o.value == nil and o.label or o.value }
    else
      out[i] = { label = M.text(o, state), value = o }
    end
  end
  return out
end

function M.chosen(b, state, value)
  local v = M.get(state, b.key)
  if b.multiple then
    for _, x in ipairs(M.list(v)) do
      if x == value then return true end
    end
    return false
  end
  return v == value
end

function M.choose(c, b, value)
  if b.multiple then
    local cur, out, had = M.list(M.get(c.state, b.key)), {}, false
    for _, x in ipairs(cur) do
      if x == value then had = true else out[#out + 1] = x end
    end
    if not had then out[#out + 1] = value end
    M.set(c.state, b.key, out)
  else
    M.set(c.state, b.key, value)
  end
  if b.action then M.press(c, b.action, M.text(b.label or b.key, c.state)) else M.changed(c) end
end

function M.slide(c, b, value)
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local step = tonumber(b.step) or ((hi - lo) / 20)
  if step <= 0 then step = 1 end
  value = M.clamp(value, lo, hi)
  value = lo + math.floor((value - lo) / step + 0.5) * step
  value = M.clamp(tonumber(("%.10g"):format(value)), lo, hi)
  if value == math.floor(value) then value = math.floor(value) end
  M.set(c.state, b.key, value)
  if b.action then M.press(c, b.action, M.text(b.label or b.key, c.state)) else M.changed(c) end
end

local function stamp(y, m, d)
  return os.time({ year = y, month = m, day = d, hour = 12 })
end

local function ymd(s)
  if type(s) ~= "string" then return nil end
  local y, m, d = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if y < 1900 or y > 9999 or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
  local t = stamp(y, m, d)
  if not t or os.date("%Y-%m-%d", t) ~= ("%04d-%02d-%02d"):format(y, m, d) then return nil end
  return y, m, d
end

function M.today()
  return os.date("%Y-%m-%d")
end

function M.date_value(b, state)
  local v = M.get(state, b.key)
  if ymd(v) then return v:sub(1, 10) end
  return nil
end

function M.date_add(s, days, months)
  local y, m, d = ymd(s or M.today())
  if not y then y, m, d = ymd(M.today()) end
  if months and months ~= 0 then
    m = m + months
    while m > 12 do m, y = m - 12, y + 1 end
    while m < 1 do m, y = m + 12, y - 1 end
    local last = tonumber(os.date("%d", stamp(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - 86400))
    d = math.min(d, last)
  end
  return os.date("%Y-%m-%d", stamp(y, m, d) + (days or 0) * 86400)
end

function M.date_label(s, short)
  local y, m, d = ymd(s)
  if not y then return "" end
  return os.date(short and "%d %b %Y" or "%a %d %b %Y", stamp(y, m, d))
end

function M.month(s)
  local y, m = ymd(s or M.today())
  if not y then y, m = ymd(M.today()) end
  local first = stamp(y, m, 1)
  local lead = (tonumber(os.date("%w", first)) + 6) % 7
  local days = tonumber(os.date("%d", stamp(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - 86400))
  local weeks, week = {}, {}
  for _ = 1, lead do week[#week + 1] = false end
  for d = 1, days do
    week[#week + 1] = ("%04d-%02d-%02d"):format(y, m, d)
    if #week == 7 then
      weeks[#weeks + 1] = week
      week = {}
    end
  end
  if #week > 0 then
    while #week < 7 do week[#week + 1] = false end
    weeks[#weeks + 1] = week
  end
  return weeks, os.date("%B %Y", first)
end

function M.date_ok(b, s)
  if type(b.min) == "string" and s < b.min then return false end
  if type(b.max) == "string" and s > b.max then return false end
  return true
end

function M.set_date(c, b, s)
  if not ymd(s) or not M.date_ok(b, s) then return end
  M.set(c.state, b.key, s)
  local v = M.view(c, b)
  v.month = s
  if b.action then M.press(c, b.action, M.text(b.label or b.key, c.state)) else M.changed(c) end
end

function M.heat(b, state)
  local v = M.data(b, "values", state)
  local out = { cells = {}, max = 0 }
  if type(v) == "table" and type(v[1]) == "table" then
    out.kind = "matrix"
    out.rows, out.cols = {}, {}
    for i, r in ipairs(M.list(b.rows)) do out.rows[i] = M.text(r, state) end
    for i, r in ipairs(M.list(b.columns)) do out.cols[i] = M.text(r, state) end
    for i, row in ipairs(v) do
      out.cells[i] = {}
      for j, x in ipairs(M.list(row)) do
        local n = tonumber(x) or 0
        out.cells[i][j] = n
        out.max = math.max(out.max, n)
      end
    end
    out.max = tonumber(b.max) or out.max
    return out
  end
  out.kind = "calendar"
  local days = type(v) == "table" and v or {}
  local last
  for k, x in pairs(days) do
    if ymd(k) then
      out.max = math.max(out.max, tonumber(x) or 0)
      if not last or k > last then last = k end
    end
  end
  last = (type(b["end"]) == "string" and ymd(b["end"]) and b["end"]) or last or M.today()
  local weeks = math.floor(M.clamp(b.weeks or 26, 1, 53))
  local y, m, d = ymd(last)
  local wd = (tonumber(os.date("%w", stamp(y, m, d))) + 6) % 7
  local start = M.date_add(last, -(weeks - 1) * 7 - wd)
  out.weeks = {}
  for w = 1, weeks do
    local col = {}
    for r = 1, 7 do
      local day = M.date_add(start, (w - 1) * 7 + r - 1)
      col[r] = day <= last and { day = day, value = tonumber(days[day]) or 0 } or false
    end
    out.weeks[w] = col
  end
  out.max = tonumber(b.max) or out.max
  return out
end

function M.level(v, top)
  if not v or v <= 0 or top <= 0 then return 0 end
  return M.clamp(math.ceil(v / top * 4), 1, 4)
end

local FORMATS = {
  email = { "^[^%s@]+@[^%s@]+%.[^%s@]+$", "must be an email address" },
  url = { "^https?://[^%s]+$", "must be a link (https://…)" },
  number = { "^%s*[%+%-]?%d*%.?%d+%s*$", "must be a number" },
  integer = { "^%s*[%+%-]?%d+%s*$", "must be a whole number" },
}

local function chars(s)
  local n = 0
  for _ in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
  return n
end

function M.problem(b, state)
  local t = b.type
  if t ~= "input" and t ~= "number" and t ~= "date" and t ~= "choice" and t ~= "toggle" and t ~= "slider" then return nil end
  local v = M.get(state, b.key)
  local empty = v == nil or v == "" or (type(v) == "table" and next(v) == nil) or (t == "toggle" and not M.truthy(v))
  if empty then
    if b.required then return b.message or (t == "toggle" and "must be on" or "required") end
    return nil
  end
  if t == "input" then
    local s = tostring(v)
    if tonumber(b.min_length) and chars(s) < tonumber(b.min_length) then return ("at least %d characters"):format(b.min_length) end
    if tonumber(b.max_length) and chars(s) > tonumber(b.max_length) then return ("at most %d characters"):format(b.max_length) end
    local f = FORMATS[b.format]
    if f and not s:match(f[1]) then return b.message or f[2] end
  elseif t == "number" then
    local n = tonumber(v)
    if not n then return "must be a number" end
    if tonumber(b.min) and n < tonumber(b.min) then return "at least " .. M.num(tonumber(b.min), b.unit) end
    if tonumber(b.max) and n > tonumber(b.max) then return "at most " .. M.num(tonumber(b.max), b.unit) end
  elseif t == "date" then
    if not ymd(v) then return "must be a date (YYYY-MM-DD)" end
    if not M.date_ok(b, v) then return "out of range" end
  end
  return nil
end

function M.problem_shown(c, b)
  if not c.checking then return nil end
  return M.problem(b, c.state)
end

local function problems(c)
  local found = {}
  local function walk(list, trail)
    for _, b in ipairs(M.list(list)) do
      if type(b) == "table" and M.visible(b, c.state) then
        local p = M.problem(b, c.state)
        if p then found[#found + 1] = { block = b, text = p, trail = trail } end
        walk(b.blocks, trail)
        for i, tab in ipairs(M.list(b.tabs)) do
          if type(tab) == "table" then
            local t = {}
            for k, x in ipairs(trail) do t[k] = x end
            t[#t + 1] = { key = b.key or "tab", i = i }
            walk(tab.blocks, t)
          end
        end
      end
    end
  end
  walk(c.blocks, {})
  return found
end

M.problems = problems

function M.session_id()
  local s = bone.chat.session()
  return s and s.session_id or ""
end

local function order(item)
  local n = type(item.key) == "string" and tonumber(item.key:match("%d+"))
  return n or item.index or 0
end

local function blank(key, session, id)
  return { key = key, session = session, id = id, title = id, place = "chat", state = {}, ui = {}, applied = {}, ops = {} }
end

function M.restore(c)
  local s = M.saved[c.key]
  if not s or not c.call_id or c.restored == c.call_id then return false end
  if not s.known[c.call_id] then return false end
  c.restored = c.call_id
  c.state = M.copy(type(s.state) == "table" and s.state or {})
  table.sort(c.ops, function(x, y) return x.order < y.order end)
  for _, o in ipairs(c.ops) do
    if o.order > (c.order or 0) and not s.known[o.id] then
      P.apply(c.state, o.op)
      if c.last_order == nil or o.order >= c.last_order then
        c.last_call, c.last_order = o.id, o.order
      end
    end
  end
  for id in pairs(s.known) do c.applied[id] = true end
  c.synced = encode(c.state)
  return true
end

function M.load_saved(entries)
  for key, e in pairs(type(entries) == "table" and entries or {}) do
    if type(e) == "table" then
      local known = {}
      for _, id in ipairs(M.list(e.calls)) do known[id] = true end
      M.saved[key] = { state = e.state, known = known }
      local c = M.canvases[key]
      if c and M.restore(c) then M.changed(c) end
    end
  end
end

local function patch(item, a, session)
  if not item.done or item.is_error then return nil end
  local key = session .. "|" .. a.id
  local c = M.canvases[key]
  if not c then
    c = blank(key, session, a.id)
    M.canvases[key] = c
  end
  if c.applied[item.id] then return c end
  c.applied[item.id] = true
  local n = order(item)
  local op = { state = a.state, append = a.append, keep = a.keep }
  local title = type(a.title) == "string" and a.title or nil
  c.ops[#c.ops + 1] = { id = item.id, order = n, op = op, title = title }
  if title and (c.title_order == nil or n >= c.title_order) then
    c.title, c.title_order = title, n
  end
  if c.order == nil or n > c.order then
    P.apply(c.state, op)
    if c.last_order == nil or n >= c.last_order then
      c.last_call, c.last_order = item.id, n
    end
  end
  M.changed(c)
  return c
end

function M.observe(item, session)
  local a = item.arguments
  if type(a) ~= "table" or type(a.id) ~= "string" then return nil end
  session = session or M.session_id()
  if P.is_patch(a) then return patch(item, a, session), false, true end
  if type(a.blocks) ~= "table" then return nil end
  local key = session .. "|" .. a.id
  local c = M.canvases[key]
  if not c then
    c = blank(key, session, a.id)
    M.canvases[key] = c
  end
  local n = order(item)
  if c.call_id ~= item.id and (c.order == nil or n >= c.order) then
    c.call_id, c.order, c.last_call, c.last_order = item.id, n, item.id, n
    c.title, c.title_order = type(a.title) == "string" and a.title or a.id, n
    c.place = a.place or "chat"
    c.blocks, c.refresh, c.wait = a.blocks, a.refresh, a.wait == true
    for k, v in pairs(type(a.state) == "table" and a.state or {}) do c.state[k] = M.copy(v) end
    table.sort(c.ops, function(x, y) return x.order < y.order end)
    for _, o in ipairs(c.ops) do
      if o.order > n then
        P.apply(c.state, o.op)
        c.last_call, c.last_order = o.id, o.order
        if o.title then c.title, c.title_order = o.title, o.order end
      end
    end
    c.version = (c.version or 0) + 1
    c.submitted, c.checking = nil, nil
    M.restore(c)
  end
  if c.call_id == item.id then
    c.index, c.done, c.is_error = item.index, item.done, item.is_error
  end
  return c, c.call_id == item.id
end

function M.local_canvas(spec)
  local key = "local|" .. spec.id
  local c = M.canvases[key] or blank(key, "", spec.id)
  c.ephemeral = true
  c.title, c.place, c.blocks, c.refresh = spec.title or spec.id, spec.place or "popup", spec.blocks, spec.refresh
  for k, v in pairs(spec.state or {}) do c.state[k] = M.copy(v) end
  c.done = true
  M.canvases[key] = c
  return c
end

function M.waiting(c)
  return c.wait and not c.done and not c.submitted and not c.ephemeral
end

local CONTROLS = { button = true, input = true, toggle = true, choice = true, slider = true, tabs = true,
  number = true, date = true }

function M.interactive(blocks)
  local found = false
  local function walk(list)
    for _, b in ipairs(M.list(list)) do
      if type(b) == "table" then
        if CONTROLS[b.type] or (b.type == "table" and b.select) then found = true end
        walk(b.blocks)
        for _, tab in ipairs(M.list(b.tabs)) do walk(type(tab) == "table" and tab.blocks) end
      end
    end
  end
  walk(blocks)
  return found
end

function M.on_change(fn)
  M.listeners[#M.listeners + 1] = fn
end

local syncing = {}

function M.sync(c)
  if c.ephemeral or not c.call_id or syncing[c.key] or not (bone.rpc and bone.rpc.call and bone.defer) then return end
  syncing[c.key] = true
  bone.defer(500, function()
    syncing[c.key] = nil
    local now = encode(c.state)
    if now == c.synced then return end
    c.synced = now
    bone.rpc.call("canvas.sync", { key = c.key, call = c.last_call or c.call_id, state = c.state }, function() end)
  end)
end

function M.changed(c)
  c.version = (c.version or 0) + 1
  M.sync(c)
  for _, fn in ipairs(M.listeners) do pcall(fn, c) end
end

function M.flash(c, text, tone)
  local token = {}
  c.flash = { text = text, tone = tone, at = bone.now(), token = token }
  bone.defer(2600, function()
    if c.flash and c.flash.token == token then
      c.flash = nil
      M.changed(c)
    end
  end)
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function os_name()
  local ok, info = pcall(bone.api_info)
  return ok and type(info) == "table" and info.os or "linux"
end

function M.open(c, target)
  target = tostring(target or "")
  if target == "" then return end
  if target:sub(1, 2) == "~/" then
    local home = (bone.util and type(bone.util.home_dir) == "function" and bone.util.home_dir()) or os.getenv("HOME") or "~"
    target = home .. target:sub(2)
  end
  local os_ = os_name()
  local cmd
  if os_ == "windows" then
    cmd = "Start-Process '" .. target:gsub("'", "''") .. "'"
  elseif os_ == "macos" then
    cmd = "open " .. shell_quote(target)
  else
    cmd = "command -v xdg-open >/dev/null && (setsid xdg-open " .. shell_quote(target) .. " >/dev/null 2>&1 &)"
  end
  local name = target:match("[^/\\]+/?$") or target
  bone.system(cmd, { timeout = 10000 }, function(res, err)
    if err or not res or (res.code and res.code ~= 0) then
      M.flash(c, "could not open " .. name, "ErrorMsg")
      M.changed(c)
    end
  end)
  M.flash(c, "✓ opened " .. name)
end

function M.copy_text(c, text)
  local ok = pcall(bone.clipboard.copy, text)
  M.flash(c, ok and "✓ copied" or "could not copy", ok and "Success" or "ErrorMsg")
end

local function send(c, action, label)
  local text = type(action.send) == "string" and M.text(action.send, c.state) or ('pressed "' .. label .. '"')
  if c.ephemeral then
    M.flash(c, "✓ " .. text)
    return
  end
  if M.waiting(c) then
    c.submitted = true
    bone.rpc.call("canvas.submit", { call_id = c.call_id, key = c.key, action = label, message = text, state = c.state },
      function(_, err)
        if err then
          c.submitted = nil
          bone.notify("canvas: could not submit (" .. tostring(err) .. ")", "error")
        end
        M.changed(c)
      end)
    return
  end
  local body = ("[canvas %s] %s"):format(c.id, text)
  if action.state ~= false and next(c.state) ~= nil then
    body = body .. "\nstate: " .. bone.json.encode(c.state)
  end
  M.flash(c, "✓ sent to bone")
  bone.request("queue/add", { session_id = c.session, text = body }, function(_, err)
    if err then
      c.flash = nil
      M.changed(c)
      bone.notify("canvas: could not send (" .. tostring(err) .. ")", "error")
    end
  end)
end

local function apply_state(state, action)
  for k, v in pairs(type(action.set) == "table" and action.set or {}) do M.set(state, k, M.copy(v)) end
  if type(action.toggle) == "string" then
    M.set(state, action.toggle, not M.truthy(M.get(state, action.toggle)))
  end
  for k, v in pairs(type(action.add) == "table" and action.add or {}) do
    M.set(state, k, (tonumber(M.get(state, k)) or 0) + (tonumber(v) or 0))
  end
end

local function blocked(c, action)
  local check_c = c
  if action and (type(action.set) == "table" or type(action.toggle) == "string" or type(action.add) == "table") then
    local preview = M.copy(c.state)
    apply_state(preview, action)
    check_c = { blocks = c.blocks, state = preview }
  end
  local found = problems(check_c)
  if #found == 0 then
    c.checking = nil
    return false
  end
  c.checking = true
  for _, step in ipairs(found[1].trail) do M.set(c.state, step.key, step.i) end
  M.flash(c, #found == 1 and "Fix the field marked in red" or ("Fix the " .. #found .. " fields marked in red"), "ErrorMsg")
  M.changed(c)
  return true
end

function M.press(c, action, label)
  label = label or ""
  if type(action) ~= "table" then action = { send = type(action) == "string" and action or true } end
  local sends = action.send ~= nil and action.send ~= false
  if sends and action.check ~= false and blocked(c, action) then return end
  apply_state(c.state, action)
  if type(action.open) == "string" then M.open(c, M.text(action.open, c.state)) end
  if type(action.copy) == "string" then M.copy_text(c, M.text(action.copy, c.state)) end
  if sends then send(c, action, label) end
  M.changed(c)
  if action.close and M.close then M.close(c) end
end

function M.stop_live(c)
  c.live = nil
end

function M.start_live(c, cwd)
  local r = c.refresh
  if type(r) ~= "table" or type(r.command) ~= "string" then return false end
  local every = M.clamp(r.every or 5, 1, 3600) * 1000
  local stop_at = bone.now() + M.clamp(r["for"] or 600, 5, 4 * 3600) * 1000
  local timeout = M.clamp(r.timeout or 15000, 500, 120000)
  local token = {}
  c.live, c.live_error = token, nil
  local function tick()
    if c.live ~= token then return end
    if bone.now() > stop_at then
      c.live = nil
      M.changed(c)
      return
    end
    bone.system(r.command, { cwd = cwd, timeout = timeout }, function(res, err)
      if c.live ~= token then return end
      if err or not res then
        c.live_error = tostring(err or "the command did not run")
      elseif res.timed_out then
        c.live_error = "the command timed out"
      elseif res.code ~= 0 then
        c.live_error = "exit " .. tostring(res.code) .. ": " .. tostring(res.stderr or ""):gsub("%s+$", ""):sub(1, 120)
      elseif #(res.stdout or "") > 1024 * 1024 then
        c.live_error = "the command printed more than 1 MB"
      else
        local ok, data = pcall(bone.json.decode, res.stdout or "")
        local is_object = ok and type(data) == "table" and data[1] == nil
        if is_object then
          for k in pairs(data) do
            if type(k) ~= "string" then is_object = false break end
          end
        end
        if is_object then
          for k, v in pairs(data) do c.state[k] = v end
          c.live_error, c.updated = nil, bone.now()
        else
          c.live_error = "the command must print one JSON object"
        end
      end
      M.changed(c)
      bone.defer(every, tick)
    end)
  end
  tick()
  return true
end

function M.stop_all()
  for _, c in pairs(M.canvases) do c.live = nil end
end

return M
