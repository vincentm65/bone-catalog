local model = require("canvas.model")
local bit = require("bit")

local L = {}
local B = {}

local floor, max, min = math.floor, math.max, math.min
local EIGHTHS = { "", "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local LEVELS = { " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local SPARK = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local DOT = { [0] = { [0] = 0x01, 0x02, 0x04, 0x40 }, [1] = { [0] = 0x08, 0x10, 0x20, 0x80 } }
local GAP = { heading = true, stats = true, table = true, chart = true, tabs = true, row = true, code = true,
  markdown = true, column = true }
local INLINE = { button = true, toggle = true }

local function W(s) return bone.text.width(s or "") end

local function swidth(spans)
  local w = 0
  for _, s in ipairs(spans) do w = w + W(s[1]) end
  return w
end

local function fit(spans, w)
  if swidth(spans) > w then spans = bone.text.clip(spans, max(w, 0)) end
  local out = {}
  for i, s in ipairs(spans) do out[i] = s end
  local u = swidth(out)
  if u < w then out[#out + 1] = { string.rep(" ", w - u), "Normal" } end
  return out
end

local function pad(s, w, right)
  s = tostring(s)
  if W(s) > w then s = bone.text.truncate(s, w) end
  local fill = string.rep(" ", max(0, w - W(s)))
  return right and (fill .. s) or (s .. fill)
end

local function push(E, spans)
  E.out[#E.out + 1] = spans
  return #E.out
end

local function wrap(E, spans, width, opts)
  for _, l in ipairs(bone.text.wrap(spans, max(width, 1), opts)) do push(E, l) end
end

local function target(E, line, from, to, t)
  t.line, t.from, t.to = line, from, to
  E.targets[#E.targets + 1] = t
  return #E.targets
end

local function next_is_cursor(E)
  return E.focused and E.ui.cursor == #E.targets + 1
end

local function braille(bits)
  if bits == 0 then return " " end
  return string.char(0xE2, 0xA0 + floor(bits / 64), 0x80 + bits % 64)
end

local function hbar(frac, w)
  local units = floor(model.clamp(frac, 0, 1) * w * 8 + 0.5)
  return string.rep("█", floor(units / 8)) .. EIGHTHS[units % 8 + 1]
end

local function legend(E, series, width)
  if #series < 2 and not (series[1] and series[1].name) then return end
  local spans = {}
  for i, s in ipairs(series) do
    if i > 1 then spans[#spans + 1] = { "   ", "Normal" } end
    spans[#spans + 1] = { "■ ", s.group }
    spans[#spans + 1] = { s.name or ("series " .. i), "Dim" }
  end
  wrap(E, spans, width)
end

function B.text(E, b, width)
  wrap(E, { { model.text(b.text, E.state), b.strong and "CanvasStrong" or model.tone(b.tone) } }, width)
end

function B.heading(E, b, width)
  wrap(E, { { model.text(b.text, E.state), "CanvasHeading" } }, width)
end

function B.markdown(E, b, width)
  for _, l in ipairs(bone.ui.markdown(model.text(b.text, E.state), max(width, 1), "")) do push(E, l) end
end

function B.code(E, b, width)
  local text = model.text(b.text, E.state)
  for line in (text .. "\n"):gmatch("(.-)\n") do
    push(E, fit({ { line:gsub("\t", "    "), "MdCodeBlock" } }, width))
  end
end

function B.list(E, b, width)
  for i, it in ipairs(model.list(model.data(b, "items", E.state))) do
    local text, tone = it, nil
    if type(it) == "table" then text, tone = it.text or it.label, it.tone end
    local mark = b.ordered and (i .. ". ") or "• "
    wrap(E, { { model.text(text, E.state), model.tone(tone) } }, width, { first = { { mark, "Dim" } } })
  end
end

function B.divider(E, _, width)
  push(E, { { string.rep("─", max(width, 1)), "WinSeparator" } })
end

function B.progress(E, b, width)
  local v = tonumber(model.data(b, "value", E.state)) or 0
  local top = tonumber(b.max) or (v > 1 and 100 or 1)
  local frac = model.clamp(v / (top ~= 0 and top or 1), 0, 1)
  local label = model.text(b.label, E.state)
  local right = b.text and model.text(b.text, E.state) or (("%d%%"):format(floor(frac * 100 + 0.5)))
  local bw = model.clamp(width - W(label) - W(right) - 2, 4, 40)
  local spans = {}
  if label ~= "" then
    if W(label) + bw + W(right) + 2 > width then
      push(E, { { label, "Dim" } })
      bw = model.clamp(width - W(right) - 1, 4, 40)
    else
      spans[#spans + 1] = { label .. " ", "Dim" }
    end
  end
  local bar = hbar(frac, bw)
  spans[#spans + 1] = { bar, model.tone(b.tone, "Accent") }
  spans[#spans + 1] = { string.rep("░", max(0, bw - W(bar))), "WinSeparator" }
  spans[#spans + 1] = { " " .. right, "Dim" }
  push(E, spans)
end

local function delta(d, good)
  if d == nil or d == "" or d == bone.json.null then return nil end
  local n = tonumber(d) or tonumber(tostring(d):match("^[%+%-]?[%d%.]+"))
  local s = type(d) == "number" and ((d > 0 and "+" or "") .. model.num(d)) or tostring(d)
  if not n or n == 0 then return "• " .. s, "Dim" end
  local up = n > 0
  local fine = (good == "down") ~= up
  return (up and "▲ " or "▼ ") .. s:gsub("^[%+%-]", ""), fine and "Success" or "ErrorMsg"
end

function B.stats(E, b, width)
  local tiles, any_delta, natural = {}, false, 10
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local value = it.bind and model.get(E.state, it.bind) or it.value
      local t = {
        label = model.text(it.label, E.state),
        value = type(value) == "number" and model.num(value, it.unit) or (model.text(value, E.state) .. (it.unit or "")),
        group = it.tone and model.tone(it.tone) or "CanvasValue",
        bar = model.tone(it.tone, "Accent"),
      }
      t.delta, t.dgroup = delta(it.delta, it.good or b.good)
      any_delta = any_delta or t.delta ~= nil
      natural = max(natural, W(t.label), W(t.value), W(t.delta or ""))
      tiles[#tiles + 1] = t
    end
  end
  if #tiles == 0 then return end
  local tw = min(natural + 3, width)
  local per = max(1, min(#tiles, floor((width + 2) / (tw + 2))))
  tw = min(max(tw, floor((width - 2 * (per - 1)) / per)), 28, width)
  for start = 1, #tiles, per do
    local rows = { {}, {}, {} }
    for i = start, min(#tiles, start + per - 1) do
      local t = tiles[i]
      local gap = i > start and { { "  ", "Normal" } } or {}
      local cells = {
        fit({ { "▎", t.bar }, { t.label, "Dim" } }, tw),
        fit({ { "▎", t.bar }, { t.value, t.group } }, tw),
        fit({ { "▎", t.bar }, { t.delta or "", t.dgroup or "Dim" } }, tw),
      }
      for r = 1, 3 do
        for _, s in ipairs(gap) do rows[r][#rows[r] + 1] = s end
        for _, s in ipairs(cells[r]) do rows[r][#rows[r] + 1] = s end
      end
    end
    if start > 1 then push(E, {}) end
    push(E, rows[1])
    push(E, rows[2])
    if any_delta then push(E, rows[3]) end
  end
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

function B.table(E, b, width)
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
  if n == 0 then return end
  local grid, numeric, w = {}, {}, {}
  for j = 1, n do numeric[j], w[j] = true, W(cell(cols[j])) end
  local limit = model.clamp(b.max or 40, 1, 500)
  for i, r in ipairs(rows) do
    if i > limit then break end
    local line = {}
    for j = 1, n do
      local v = type(r) == "table" and (r[j] ~= nil and r[j] or r[cols[j]]) or (j == 1 and r or nil)
      line[j] = cell(v)
      if line[j] ~= "" and type(v) ~= "number" and not tonumber(line[j]) then numeric[j] = false end
      w[j] = max(w[j], W(line[j]))
    end
    grid[#grid + 1] = line
  end
  local function total()
    local t = 2 * (n - 1)
    for j = 1, n do t = t + w[j] end
    return t
  end
  while total() > width do
    local big = 1
    for j = 2, n do if w[j] > w[big] then big = j end end
    if w[big] <= 3 then break end
    w[big] = w[big] - 1
  end
  local function row(values, group)
    local spans = {}
    for j = 1, n do
      if j > 1 then spans[#spans + 1] = { "  ", "Normal" } end
      spans[#spans + 1] = { pad(values[j], w[j], numeric[j]), group }
    end
    push(E, bone.text.clip(spans, width))
  end
  local has_head = false
  for j = 1, n do has_head = has_head or cell(cols[j]) ~= "" end
  if has_head then
    local head = {}
    for j = 1, n do head[j] = cell(cols[j]) end
    row(head, "CanvasHeader")
    local rule = {}
    for j = 1, n do rule[j] = string.rep("─", w[j]) end
    row(rule, "WinSeparator")
  end
  for _, line in ipairs(grid) do row(line, "Normal") end
  if #rows > limit then push(E, { { ("… %d more rows"):format(#rows - limit), "Dim" } }) end
end

local charts = {}

function charts.bar(E, b, width, labels, series)
  local _, hi = model.range(series, b)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local lw = 0
  for i = 1, count do lw = max(lw, W(labels[i] or "")) end
  lw = min(lw, floor(width * 0.35))
  local vw = 0
  for _, s in ipairs(series) do
    for _, v in ipairs(s.values) do vw = max(vw, W(model.num(v, b.unit))) end
  end
  local room = max(4, width - lw - vw - 2 - (lw > 0 and 1 or 0))
  legend(E, series, width)
  for i = 1, count do
    for si, s in ipairs(series) do
      local v = s.values[i] or 0
      local bar = hbar(v / hi, room)
      local spans = {}
      if lw > 0 then spans[1] = { pad(si == 1 and (labels[i] or "") or "", lw) .. " ", "Dim" } end
      spans[#spans + 1] = { bar, s.group }
      spans[#spans + 1] = { " " .. model.num(v, b.unit), "Dim" }
      push(E, spans)
    end
  end
end

function charts.column(E, b, width, labels, series)
  local lo, hi = model.range(series, b)
  local h = model.clamp(b.height or 8, 3, 30)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  if count == 0 then return end
  local top, bottom = model.num(hi, b.unit), model.num(lo, b.unit)
  local aw = max(W(top), W(bottom))
  local avail = width - aw - 1
  local ns = max(#series, 1)
  local bw = floor((avail - (count - 1)) / (count * ns))
  local first = 1
  if bw < 1 then
    bw = 1
    first = count - max(1, floor((avail + 1) / (ns + 1))) + 1
  end
  bw = min(bw, 6)
  legend(E, series, width)
  for r = h, 1, -1 do
    local label = r == h and top or (r == 1 and bottom or "")
    local spans = { { pad(label, aw, true) .. (label ~= "" and "┤" or "│"), "Dim" } }
    for g = first, count do
      if g > first then spans[#spans + 1] = { " ", "Normal" } end
      for _, s in ipairs(series) do
        local v = s.values[g] or lo
        local level = (v - lo) / (hi - lo) * h * 8
        local k = model.clamp(floor(level - (r - 1) * 8 + 0.5), 0, 8)
        spans[#spans + 1] = { string.rep(LEVELS[k + 1], bw), s.group }
      end
    end
    push(E, spans)
  end
  local gw = bw * ns
  local spans = { { string.rep(" ", aw + 1), "Normal" } }
  if gw >= 2 then
    for g = first, count do
      if g > first then spans[#spans + 1] = { " ", "Normal" } end
      spans[#spans + 1] = { pad(labels[g] or "", gw), "Dim" }
    end
  else
    local span_w = (count - first + 1) * (gw + 1) - 1
    local a, z = labels[first] or "", labels[count] or ""
    spans[#spans + 1] = { a .. string.rep(" ", max(1, span_w - W(a) - W(z))) .. z, "Dim" }
  end
  push(E, bone.text.clip(spans, width))
end

function charts.line(E, b, width, labels, series)
  local lo, hi = model.range(series, b)
  local h = model.clamp(b.height or 8, 2, 30)
  local top, bottom = model.num(hi, b.unit), model.num(lo, b.unit)
  local aw = max(W(top), W(bottom))
  local cw = max(4, width - aw - 1)
  local X, Y = cw * 2, h * 4
  local grid, color = {}, {}
  for cy = 0, h - 1 do grid[cy], color[cy] = {}, {} end
  local function dot(px, py, si)
    if px < 0 or px >= X or py < 0 or py >= Y then return end
    local cx, cy = floor(px / 2), floor(py / 4)
    grid[cy][cx] = bit.bor(grid[cy][cx] or 0, DOT[px % 2][py % 4])
    color[cy][cx] = si
  end
  for si, s in ipairs(series) do
    local n = #s.values
    local function pt(i)
      local x = n > 1 and (i - 1) / (n - 1) * (X - 1) or (X - 1) / 2
      local y = (model.clamp(s.values[i], lo, hi) - lo) / (hi - lo) * (Y - 1)
      return x, (Y - 1) - y
    end
    if n == 1 then
      local x, y = pt(1)
      dot(floor(x + 0.5), floor(y + 0.5), si)
    end
    for i = 1, n - 1 do
      local x1, y1 = pt(i)
      local x2, y2 = pt(i + 1)
      local steps = max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
      for k = 0, steps do
        local t = k / steps
        dot(floor(x1 + (x2 - x1) * t + 0.5), floor(y1 + (y2 - y1) * t + 0.5), si)
      end
    end
  end
  legend(E, series, width)
  local mid = model.num((hi + lo) / 2, b.unit)
  for cy = 0, h - 1 do
    local label = cy == 0 and top or (cy == h - 1 and bottom or (h >= 5 and cy == floor((h - 1) / 2) and mid or ""))
    local spans = { { pad(label, aw, true) .. (label ~= "" and "┤" or "│"), "Dim" } }
    local run, run_group = {}, nil
    local function flush()
      if #run > 0 then spans[#spans + 1] = { table.concat(run), run_group } end
      run = {}
    end
    for cx = 0, cw - 1 do
      local bits = grid[cy][cx] or 0
      local g = bits > 0 and series[color[cy][cx]].group or "Normal"
      if g ~= run_group then flush() run_group = g end
      run[#run + 1] = braille(bits)
    end
    flush()
    push(E, spans)
  end
  if #labels > 0 then
    local a, z = labels[1] or "", labels[#labels] or ""
    local gap = cw - W(a) - W(z)
    local text = gap >= 1 and (a .. string.rep(" ", gap) .. z) or a
    push(E, bone.text.clip({ { string.rep(" ", aw) .. "└", "Dim" }, { text, "Dim" } }, width))
  end
end

function charts.spark(E, b, width, _, series)
  local nw = 0
  for _, s in ipairs(series) do nw = max(nw, W(s.name or "")) end
  nw = min(nw, floor(width / 3))
  for _, s in ipairs(series) do
    local last = model.num(s.values[#s.values], b.unit)
    local room = max(1, width - (nw > 0 and nw + 1 or 0) - W(last) - 1)
    local vals = {}
    for i = max(1, #s.values - room + 1), #s.values do vals[#vals + 1] = s.values[i] end
    local lo, hi = model.range({ { values = vals } }, { chart = "spark", min = b.min, max = b.max })
    local chars = {}
    for i, v in ipairs(vals) do
      chars[i] = SPARK[model.clamp(floor((v - lo) / (hi - lo) * 7 + 0.5), 0, 7) + 1]
    end
    local spans = {}
    if nw > 0 then spans[1] = { pad(s.name or "", nw) .. " ", "Dim" } end
    spans[#spans + 1] = { table.concat(chars), s.group }
    spans[#spans + 1] = { " " .. last, "CanvasValue" }
    push(E, spans)
  end
end

function charts.pie(E, b, width, labels, series)
  local values = series[1] and series[1].values or {}
  local total = 0
  for _, v in ipairs(values) do total = total + max(v, 0) end
  if total <= 0 then return end
  local spans, used, acc = {}, 0, 0
  for i, v in ipairs(values) do
    acc = acc + max(v, 0)
    local upto = floor(acc / total * width + 0.5)
    if upto > used then
      spans[#spans + 1] = { string.rep("█", upto - used), model.series_group(i) }
      used = upto
    end
  end
  push(E, spans)
  local lw = 0
  for i = 1, #values do lw = max(lw, W(labels[i] or "")) end
  lw = min(lw, floor(width / 2))
  for i, v in ipairs(values) do
    push(E, bone.text.clip({
      { "■ ", model.series_group(i) },
      { pad(labels[i] or ("#" .. i), lw), "Normal" },
      { "  " .. pad(model.num(v, b.unit), 8, true), "Dim" },
      { ("  %4.1f%%"):format(max(v, 0) / total * 100), "Dim" },
    }, width))
  end
end

function B.chart(E, b, width)
  local labels, series = model.chart(b, E.state)
  if #series == 0 then
    push(E, { { "(no data)", "Dim" } })
    return
  end
  if b.title then push(E, { { model.text(b.title, E.state), "CanvasHeading" } }) end
  local draw = charts[b.chart or "bar"] or charts.bar
  draw(E, b, width, labels, series)
end

local function sub(E, list, width)
  local saved, first = E.out, #E.targets + 1
  E.out = {}
  L.blocks(E, list, width)
  local out = E.out
  E.out = saved
  return out, first, #E.targets
end

local inline = {}

function inline.button(E, b)
  local label = model.text(b.label or "OK", E.state)
  local on = next_is_cursor(E)
  local group = on and "Selection" or (b.primary and "CanvasTitle" or model.tone(b.tone, "Normal"))
  local text = "[ " .. label .. " ]"
  local c = E.c
  return { { text, group } }, { press = function() model.press(c, b.action, label) end }
end

function inline.toggle(E, b)
  local on = model.truthy(model.get(E.state, b.key))
  local cur = next_is_cursor(E)
  local label = model.text(b.label or b.key, E.state)
  local c = E.c
  return {
    { on and "[x] " or "[ ] ", cur and "Selection" or (on and "Accent" or "Dim") },
    { label, cur and "Selection" or "Normal" },
  }, { press = function()
    model.set(c.state, b.key, not on)
    if b.action then model.press(c, b.action, label) else model.changed(c) end
  end }
end

local function flow(E, items, width)
  local line, col = nil, 0
  for _, it in ipairs(items) do
    local spans, t = it[1], it[2]
    local w = swidth(spans)
    if not line or col + w + (col > 0 and 2 or 0) > width then
      line, col = push(E, {}), 0
    end
    local l = E.out[line]
    if col > 0 then
      l[#l + 1] = { "  ", "Normal" }
      col = col + 2
    end
    for _, s in ipairs(spans) do l[#l + 1] = s end
    if t then target(E, line, col + 1, col + w, t) end
    col = col + w
  end
end

function B.button(E, b, width)
  local spans, t = inline.button(E, b)
  flow(E, { { spans, t } }, width)
end

function B.toggle(E, b, width)
  local spans, t = inline.toggle(E, b)
  flow(E, { { spans, t } }, width)
end

function B.row(E, b, width)
  local kids = {}
  for _, k in ipairs(model.list(b.blocks)) do
    if type(k) == "table" and model.visible(k, E.state) then kids[#kids + 1] = k end
  end
  if #kids == 0 then return end
  local all_inline = true
  for _, k in ipairs(kids) do all_inline = all_inline and INLINE[k.type] == true end
  if all_inline then
    local items = {}
    for _, k in ipairs(kids) do
      local spans, t = inline[k.type](E, k)
      items[#items + 1] = { spans, t }
      if t then E.targets[#E.targets + 1] = t end
    end
    for _, it in ipairs(items) do
      if it[2] then
        for n = #E.targets, 1, -1 do
          if E.targets[n] == it[2] then table.remove(E.targets, n) break end
        end
      end
    end
    flow(E, items, width)
    return
  end
  local n, gap = #kids, 2
  local cw = floor((width - gap * (n - 1)) / n)
  if cw < 14 then
    L.blocks(E, kids, width)
    return
  end
  local cols, height = {}, 0
  for i, k in ipairs(kids) do
    local out, first, last = sub(E, { k }, cw)
    cols[i] = { out = out, first = first, last = last }
    height = max(height, #out)
  end
  local base = #E.out
  for r = 1, height do
    local spans = {}
    for i, col in ipairs(cols) do
      if i > 1 then spans[#spans + 1] = { string.rep(" ", gap), "Normal" } end
      for _, s in ipairs(fit(col.out[r] or {}, cw)) do spans[#spans + 1] = s end
    end
    push(E, spans)
  end
  for i, col in ipairs(cols) do
    local offset = (i - 1) * (cw + gap)
    for t = col.first, col.last do
      local tg = E.targets[t]
      tg.line, tg.from, tg.to = tg.line + base, tg.from + offset, tg.to + offset
    end
  end
end

function B.column(E, b, width)
  L.blocks(E, model.list(b.blocks), width)
end

function B.input(E, b, width)
  local c, ui = E.c, E.ui
  local value = model.get(E.state, b.key)
  value = value == nil and "" or tostring(value)
  local editing = ui.editing == b.key
  local label = model.text(b.label or "", E.state)
  local cur = next_is_cursor(E)
  local lw = label ~= "" and W(label) + 1 or 0
  local fw = model.clamp(width - lw - 2, 6, 48)
  if lw + fw + 2 > width then
    if label ~= "" then push(E, { { label, "Dim" } }) end
    lw = 0
  end
  local shown, group = value, "Normal"
  if editing then
    shown = value .. "▏"
    if W(shown) > fw then shown = "…" .. shown:sub(-(fw - 1)) end
  elseif value == "" then
    shown, group = model.text(b.placeholder or "", E.state), "Dim"
  end
  local edge = (editing or cur) and "Accent" or "WinSeparator"
  local spans = {}
  if lw > 0 then spans[1] = { label .. " ", "Dim" } end
  spans[#spans + 1] = { "[", edge }
  spans[#spans + 1] = { pad(shown, fw), cur and not editing and "Selection" or group }
  spans[#spans + 1] = { "]", edge }
  local line = push(E, spans)
  local open = E.open
  target(E, line, lw + 1, lw + fw + 2, {
    input = true,
    press = function()
      if E.container == "chat" then
        if open then open(c, b.key) end
        return
      end
      ui.editing, ui.edit_action, ui.edit_label = b.key, b.action, label
      model.changed(c)
    end,
  })
end

function B.choice(E, b, width)
  local c = E.c
  if b.label then push(E, { { model.text(b.label, E.state), "Dim" } }) end
  local items = {}
  for _, o in ipairs(model.options(b, E.state)) do
    local on = model.chosen(b, E.state, o.value)
    local cur = next_is_cursor(E)
    local mark = b.multiple and (on and "[x] " or "[ ] ") or (on and "(•) " or "( ) ")
    local t = { press = function() model.choose(c, b, o.value) end }
    E.targets[#E.targets + 1] = t
    items[#items + 1] = { {
      { mark, cur and "Selection" or (on and "Accent" or "Dim") },
      { o.label, cur and "Selection" or (on and "CanvasStrong" or "Normal") },
    }, t }
  end
  for _, it in ipairs(items) do
    for n = #E.targets, 1, -1 do
      if E.targets[n] == it[2] then table.remove(E.targets, n) break end
    end
  end
  flow(E, items, width)
end

function B.slider(E, b, width)
  local c = E.c
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local v = model.clamp(tonumber(model.get(E.state, b.key)) or lo, lo, hi)
  local label = model.text(b.label or b.key, E.state)
  local vt = model.num(v, b.unit)
  local cur = next_is_cursor(E)
  local lw = W(label) + 1
  local tw = model.clamp(width - lw - W(vt) - 1, 8, 40)
  if lw + tw + W(vt) + 1 > width then
    push(E, { { label, "Dim" } })
    lw = 0
  end
  local pos = floor((v - lo) / (hi - lo) * (tw - 1) + 0.5)
  local spans = {}
  if lw > 0 then spans[1] = { label .. " ", "Dim" } end
  spans[#spans + 1] = { string.rep("━", pos), "Accent" }
  spans[#spans + 1] = { "●", cur and "Selection" or "Accent" }
  spans[#spans + 1] = { string.rep("─", tw - pos - 1), "WinSeparator" }
  spans[#spans + 1] = { " " .. vt, "CanvasValue" }
  local line = push(E, spans)
  local step = tonumber(b.step) or ((hi - lo) / 20)
  target(E, line, lw + 1, lw + tw, {
    press = function(col)
      if col then model.slide(c, b, lo + (col - 1) / max(tw - 1, 1) * (hi - lo)) end
    end,
    key = function(k)
      if k == "left" or k == "h" then model.slide(c, b, v - step) return true end
      if k == "right" or k == "l" then model.slide(c, b, v + step) return true end
      return false
    end,
  })
end

function B.tabs(E, b, width)
  local c = E.c
  local tabs = model.list(b.tabs)
  if #tabs == 0 then return end
  local key = b.key or "tab"
  local cur = model.clamp(tonumber(model.get(E.state, key)) or 1, 1, #tabs)
  local items = {}
  for i, tab in ipairs(tabs) do
    local on = i == cur
    local at = next_is_cursor(E)
    local t = {
      press = function()
        model.set(c.state, key, i)
        model.changed(c)
      end,
      key = function(k)
        local to = (k == "left" and i - 1) or (k == "right" and i + 1) or nil
        if not to or to < 1 or to > #tabs then return false end
        model.set(c.state, key, to)
        E.ui.cursor = (E.ui.cursor or 1) + (to - i)
        model.changed(c)
        return true
      end,
    }
    E.targets[#E.targets + 1] = t
    local label = model.text(type(tab) == "table" and tab.label or ("Tab " .. i), E.state)
    items[i] = { { { (on and "● " or "○ ") .. label, at and "Selection" or (on and "CanvasTitle" or "Dim") } }, t }
  end
  for _, it in ipairs(items) do
    for n = #E.targets, 1, -1 do
      if E.targets[n] == it[2] then table.remove(E.targets, n) break end
    end
  end
  flow(E, items, width)
  push(E, { { string.rep("─", max(width, 1)), "WinSeparator" } })
  local tab = tabs[cur]
  if type(tab) == "table" then L.blocks(E, model.list(tab.blocks), width) end
end

function L.blocks(E, list, width)
  local first, prev_gap = true, false
  for _, b in ipairs(model.list(list)) do
    if type(b) == "table" and model.visible(b, E.state) then
      local gap = GAP[b.type] == true
      if not first and (gap or prev_gap) then push(E, {}) end
      local fn = B[b.type]
      if fn then
        local ok, err = pcall(fn, E, b, max(width, 1))
        if not ok then push(E, { { "canvas: " .. tostring(err), "ErrorMsg" } }) end
      else
        push(E, { { "canvas: unknown block " .. tostring(b.type), "ErrorMsg" } })
      end
      first, prev_gap = false, gap
    end
  end
end

local function ago(ms)
  local s = floor(ms / 1000)
  if s < 60 then return s .. "s ago" end
  return floor(s / 60) .. "m ago"
end

function L.status(E, width)
  local c = E.c
  if model.waiting(c) then
    push(E, {})
    wrap(E, { { "◆ waiting for you: a button sends your answer", "Accent" } }, width)
  elseif c.submitted then
    push(E, {})
    push(E, { { "✓ sent", "Success" } })
  end
  if type(c.refresh) == "table" and c.refresh.command then
    local spans, label
    if c.live then
      local every = model.clamp(c.refresh.every or 5, 1, 3600)
      spans = { { "● live", "Success" }, { " · every " .. every .. "s" .. (c.updated and (" · " .. ago(bone.now() - c.updated)) or ""), "Dim" } }
      label = "[ stop ]"
    else
      spans = { { "○ paused", "Dim" } }
      label = "[ ▶ live ]"
    end
    local cur = next_is_cursor(E)
    spans[#spans + 1] = { "  ", "Normal" }
    local from = swidth(spans) + 1
    spans[#spans + 1] = { label, cur and "Selection" or "Normal" }
    push(E, {})
    local line = push(E, spans)
    local toggle = E.toggle_live
    target(E, line, from, from + W(label) - 1, { press = function() if toggle then toggle(c) end end })
    if c.live_error then wrap(E, { { "! " .. c.live_error, "ErrorMsg" } }, width) end
  end
end

function L.render(c, width, opts)
  opts = opts or {}
  local container = opts.container or "chat"
  c.ui[container] = c.ui[container] or {}
  local E = {
    c = c, state = c.state, out = {}, targets = {}, ui = c.ui[container], container = container,
    focused = opts.focused, open = opts.open, toggle_live = opts.toggle_live,
  }
  L.blocks(E, c.blocks, width)
  L.status(E, width)
  E.ui.targets = E.targets
  if #E.targets == 0 then
    E.ui.cursor = nil
  else
    E.ui.cursor = model.clamp(E.ui.cursor or 1, 1, #E.targets)
  end
  return E.out, E.targets
end

function L.key(c, container, k)
  local ui = c.ui[container]
  if not ui then return false end
  if ui.editing then
    if k == "enter" or k == "esc" or k == "tab" then
      local action, label = ui.edit_action, ui.edit_label
      ui.editing = nil
      if k == "enter" and action then model.press(c, action, label) else model.changed(c) end
      return true
    end
    local v = model.get(c.state, ui.editing)
    local nv = bone.text.edit(v == nil and "" or tostring(v), k)
    if nv then
      model.set(c.state, ui.editing, nv)
      model.changed(c)
    end
    return true
  end
  local T = ui.targets or {}
  if #T == 0 then return false end
  local n = ui.cursor or 1
  if k == "down" or k == "tab" or k == "j" then
    if n >= #T then return false end
    ui.cursor, ui.moved = n + 1, true
    return true
  end
  if k == "up" or k == "shift+tab" or k == "k" then
    if n <= 1 then return false end
    ui.cursor, ui.moved = n - 1, true
    return true
  end
  local t = T[n]
  if t and t.key and t.key(k) then return true end
  if t and (k == "enter" or k == "space") and t.press then
    t.press()
    return true
  end
  return false
end

function L.hit(c, container, line, col)
  local ui = c.ui[container]
  for n, t in ipairs(ui and ui.targets or {}) do
    if t.line == line and col >= t.from and col <= t.to then
      ui.cursor = n
      if t.press then t.press(col - t.from + 1) end
      return true
    end
  end
  return false
end

return L
