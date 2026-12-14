local model = require("canvas.model")
local bit = require("bit")

local L = {}
local B = {}

local floor, max, min = math.floor, math.max, math.min
local EIGHTHS = { "", "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local LEVELS = { " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local SPARK = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local SHADES = { [0] = "·", "░", "▒", "▓", "█" }
local DOT = { [0] = { [0] = 0x01, 0x02, 0x04, 0x40 }, [1] = { [0] = 0x08, 0x10, 0x20, 0x80 } }
local GAP = { heading = true, stats = true, table = true, chart = true, tabs = true, row = true, code = true,
  markdown = true, column = true, gauge = true, heatmap = true, timeline = true, kv = true, image = true, flow = true }
local INLINE = { button = true, toggle = true }
local WEEKDAYS = " Mo Tu We Th Fr Sa Su"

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

local function tail_fit(s, w)
  if w <= 0 then return "" end
  local cs = {}
  for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do cs[#cs + 1] = ch end
  local out, used = {}, 0
  for i = #cs, 1, -1 do
    local cw = W(cs[i])
    if used + cw > w then break end
    out[#out + 1] = cs[i]
    used = used + cw
  end
  local rev = {}
  for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
  return table.concat(rev)
end

local function center(s, w)
  s = tostring(s)
  if W(s) >= w then return pad(s, w) end
  local left = floor((w - W(s)) / 2)
  return string.rep(" ", left) .. s .. string.rep(" ", w - W(s) - left)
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

local function rgb(h)
  if type(h) ~= "string" then return nil end
  local r, g, b = h:match("^#(%x%x)(%x%x)(%x%x)$")
  if not r then return nil end
  return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
end

local function hex(c)
  return ("#%02x%02x%02x"):format(c[1], c[2], c[3])
end

local function mix(a, b, t)
  return hex({ floor(a[1] + (b[1] - a[1]) * t + 0.5), floor(a[2] + (b[2] - a[2]) * t + 0.5),
    floor(a[3] + (b[3] - a[3]) * t + 0.5) })
end

local function resolve(name, field)
  for _ = 1, 8 do
    local ok, g = pcall(bone.hl.get, name)
    if not ok or type(g) ~= "table" then return nil end
    if g[field] ~= nil then return g[field] end
    if not g.link or g.link == name then return nil end
    name = g.link
  end
end

local pills, pill_key = false, nil

local function styles()
  local nf, nb, ac = resolve("Normal", "fg"), resolve("Normal", "bg") or resolve("Panel", "bg"), resolve("Accent", "fg")
  local key = tostring(nf) .. "|" .. tostring(nb) .. "|" .. tostring(ac)
  if key == pill_key then return end
  pill_key = key
  local fg, bg, acc = rgb(nf), rgb(nb) or { 0, 0, 0 }, rgb(ac)
  if not fg then
    pills = false
    bone.hl.set("CanvasButton", { link = "Normal" })
    bone.hl.set("CanvasButtonPrimary", { link = "CanvasTitle" })
    bone.hl.set("CanvasButtonFocus", { link = "Selection" })
    bone.hl.set("CanvasFieldDim", { link = "Dim" })
    bone.hl.set("CanvasFieldEdit", { link = "Normal" })
    bone.hl.set("CanvasFieldError", { link = "ErrorMsg" })
    bone.hl.set("CanvasRowSelect", { link = "Selection" })
    bone.hl.set("CanvasTag", { link = "Dim" })
    bone.hl.set("CanvasHeat0", { link = "WinSeparator" })
    for i = 1, 4 do bone.hl.set("CanvasHeat" .. i, { link = "Accent" }) end
    for t, g in pairs(model.TONES) do
      bone.hl.set("CanvasButton_" .. t, { link = g })
      bone.hl.set("CanvasTag_" .. t, { link = g })
    end
    return
  end
  pills = true
  acc = acc or fg
  local light = bg[1] + bg[2] + bg[3] > 384
  local base = mix(bg, fg, light and 0.1 or 0.15)
  local lum = acc[1] * 0.299 + acc[2] * 0.587 + acc[3] * 0.114
  bone.hl.set("CanvasButton", { fg = hex(fg), bg = base })
  bone.hl.set("CanvasButtonPrimary", { fg = lum > 140 and "#111111" or "#ffffff", bg = hex(acc), bold = true })
  bone.hl.set("CanvasButtonFocus", { fg = hex(fg), bg = mix(bg, acc, 0.45), bold = true })
  bone.hl.set("CanvasFieldDim", { fg = mix(bg, fg, 0.5), bg = base })
  bone.hl.set("CanvasFieldEdit", { fg = hex(fg), bg = mix(bg, acc, 0.25) })
  local err = rgb(resolve("ErrorMsg", "fg")) or { 220, 80, 80 }
  bone.hl.set("CanvasFieldError", { fg = hex(fg), bg = mix(bg, err, 0.3) })
  bone.hl.set("CanvasRowSelect", { fg = hex(fg), bg = mix(bg, acc, 0.22), bold = true })
  bone.hl.set("CanvasTag", { fg = mix(bg, fg, 0.85), bg = base })
  bone.hl.set("CanvasHeat0", { fg = mix(bg, fg, 0.14) })
  for i = 1, 4 do bone.hl.set("CanvasHeat" .. i, { fg = mix(bg, acc, 0.2 + 0.2 * i) }) end
  for t, g in pairs(model.TONES) do
    local tc = resolve(g, "fg")
    bone.hl.set("CanvasButton_" .. t, { fg = tc or hex(fg), bg = base, bold = true })
    local tr = rgb(tc)
    bone.hl.set("CanvasTag_" .. t, { fg = tc or hex(fg), bg = tr and mix(bg, tr, 0.18) or base })
  end
end

local function pill(label)
  if pills then return " " .. label .. " " end
  return "[ " .. label .. " ]"
end

local function heat_char(level)
  if pills then return "■" end
  return SHADES[level] or "·"
end

local function problem(E, b, width)
  local p = model.problem_shown(E.c, b)
  if p then wrap(E, { { "! " .. p, "ErrorMsg" } }, width) end
  return p
end

local function grid(cw, h)
  local G = { cw = cw, h = h, X = cw * 2, Y = h * 4, bits = {}, color = {}, prio = {}, over = {} }
  for cy = 0, h - 1 do G.bits[cy], G.color[cy], G.prio[cy], G.over[cy] = {}, {}, {}, {} end
  function G.dot(px, py, group, prio)
    px, py = floor(px + 0.5), floor(py + 0.5)
    if px < 0 or px >= G.X or py < 0 or py >= G.Y then return end
    local cx, cy = floor(px / 2), floor(py / 4)
    G.bits[cy][cx] = bit.bor(G.bits[cy][cx] or 0, DOT[px % 2][py % 4])
    prio = prio or 1
    if (G.prio[cy][cx] or 0) <= prio then G.color[cy][cx], G.prio[cy][cx] = group, prio end
  end
  function G.line(x1, y1, x2, y2, group)
    local steps = max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
    for k = 0, steps do
      local t = k / steps
      G.dot(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, group)
    end
  end
  function G.mark(px, py, ch, group)
    local cx, cy = floor(px / 2 + 0.25), floor(py / 4)
    if cy >= 0 and cy < h and cx >= 0 and cx < cw then G.over[cy][cx] = { ch, group } end
  end
  function G.row(cy, spans)
    local run, run_group = {}, nil
    local function flush()
      if #run > 0 then spans[#spans + 1] = { table.concat(run), run_group } end
      run = {}
    end
    for cx = 0, cw - 1 do
      local o = G.over[cy][cx]
      local ch, g
      if o then
        ch, g = o[1], o[2]
      else
        local bits = G.bits[cy][cx] or 0
        ch, g = braille(bits), bits > 0 and G.color[cy][cx] or "Normal"
      end
      if g ~= run_group then flush() run_group = g end
      run[#run + 1] = ch
    end
    flush()
    return spans
  end
  return G
end

local function xlabels(names, centers, total)
  local n, any = #names, false
  for i = 1, n do any = any or names[i] ~= "" end
  if not any or total < 1 then return nil end
  for step = 1, n do
    local parts, cursor, ok = {}, 0, true
    for i = 1, n, step do
      local s = names[i]
      local w = W(s)
      if w > 0 then
        if w > total then
          s = bone.text.truncate(s, total)
          w = W(s)
        end
        local start = model.clamp(centers[i] - floor((w - 1) / 2), 0, max(0, total - w))
        if start < cursor then
          ok = false
          break
        end
        parts[#parts + 1] = string.rep(" ", start - cursor) .. s
        cursor = start + w + 1
      end
    end
    if ok then return table.concat(parts) end
  end
  return nil
end

local function axis_rows(ticks, a, z, unit, row_of)
  local rows, aw = {}, 0
  for _, t in ipairs(ticks) do
    local r = row_of((t - a) / (z - a))
    if rows[r] == nil then
      rows[r] = model.num(t, unit)
      aw = max(aw, W(rows[r]))
    end
  end
  return rows, aw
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

local function cell(v0, v1, c0, c1)
  local a, z = max(v0, c0), min(v1, c1)
  if z <= a then return " ", 0 end
  local f = (z - a) / (c1 - c0)
  if f >= 0.94 then return "█", f end
  if a <= c0 + 1e-9 or z < c1 - 1e-9 then
    return LEVELS[model.clamp(floor(f * 8 + 0.5), 0, 8) + 1], f
  end
  if f > 0.7 then return "█", f end
  if f > 0.3 then return "▀", f end
  if f > 0.06 then return "▔", f end
  return " ", f
end

local function pick(E, b, index)
  local v = model.view(E.c, b)
  if v.point == index then v.point = nil else v.point = index end
  model.changed(E.c)
end

local function point_keys(E, b, count, first)
  local c = E.c
  return function(k)
    local v = model.view(c, b)
    if k == "left" or k == "h" then
      v.point = max(first, (v.point or (count + 1)) - 1)
    elseif k == "right" or k == "l" then
      v.point = min(count, (v.point or (first - 1)) + 1)
    else
      return false
    end
    model.changed(c)
    return true
  end
end

local function readout(E, b, labels, series, width, point)
  if not point then return end
  local head, parts = model.point_text(labels, series, point, b.unit)
  local spans = { { "▸ ", "Accent" }, { head, "CanvasStrong" } }
  for i, s in ipairs(series) do
    if parts[i] then
      spans[#spans + 1] = { "  ", "Normal" }
      spans[#spans + 1] = { "■ ", s.group }
      spans[#spans + 1] = { parts[i], "Normal" }
    end
  end
  wrap(E, spans, width)
end

local function label_row(E, b, width, prefix, text, count, first)
  local cur = next_is_cursor(E)
  local line = push(E, bone.text.clip({ { prefix, "Dim" }, { text, cur and "CanvasButtonFocus" or "Dim" } }, width))
  target(E, line, W(prefix) + 1, W(prefix) + max(W(text), 1), {
    key = point_keys(E, b, count, first),
    press = function(col)
      if col == nil then
        local v = model.view(E.c, b)
        if v.point then v.point = nil else v.point = first end
        model.changed(E.c)
      end
    end,
  })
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
  local label, right, frac = model.progress(b, E.state)
  local run = E.run or {}
  local lw, rw = max(run.lw or 0, W(label)), max(run.rw or 0, W(right))
  local bw = width - (lw > 0 and lw + 1 or 0) - rw - 1
  local spans = {}
  if bw < 6 then
    if label ~= "" then wrap(E, { { label, "Dim" } }, width) end
    bw = width - rw - 1
  elseif lw > 0 then
    spans[1] = { pad(label, lw) .. " ", "Dim" }
  end
  bw = model.clamp(bw, 4, 48)
  local bar = hbar(frac, bw)
  spans[#spans + 1] = { bar, model.tone(b.tone, "Accent") }
  spans[#spans + 1] = { string.rep("░", max(0, bw - W(bar))), "WinSeparator" }
  spans[#spans + 1] = { " " .. pad(right, rw, true), "Dim" }
  push(E, bone.text.clip(spans, width))
end

local function spark(values, w)
  local vals = {}
  for i = max(1, #values - w + 1), #values do vals[#vals + 1] = values[i] end
  if #vals == 0 then return "" end
  local lo, hi = model.range({ { values = vals } }, { chart = "spark" })
  local out = {}
  for i, v in ipairs(vals) do out[i] = SPARK[model.clamp(floor((v - lo) / (hi - lo) * 7 + 0.5), 0, 7) + 1] end
  return table.concat(out)
end

function B.stats(E, b, width)
  local tiles, any_delta, any_trend, natural = {}, false, false, 10
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local t = {
        label = model.text(it.label, E.state),
        value = model.value(it, E.state),
        group = it.tone and model.tone(it.tone) or "CanvasValue",
        bar = model.tone(it.tone, "Accent"),
        trend = model.numbers(it.trend, E.state),
      }
      t.delta, t.dgroup = model.delta(it.delta, it.good or b.good)
      any_delta = any_delta or t.delta ~= nil
      any_trend = any_trend or #t.trend > 1
      natural = max(natural, W(t.label), W(t.value), W(t.delta or ""))
      tiles[#tiles + 1] = t
    end
  end
  if #tiles == 0 then return end
  local tw = min(natural + 3, width)
  local per = max(1, min(#tiles, floor((width + 2) / (tw + 2))))
  per = math.ceil(#tiles / math.ceil(#tiles / per))
  tw = min(max(tw, floor((width - 2 * (per - 1)) / per)), 28, width)
  for start = 1, #tiles, per do
    local rows = { {}, {}, {}, {} }
    for i = start, min(#tiles, start + per - 1) do
      local t = tiles[i]
      local gap = i > start and { { "  ", "Normal" } } or {}
      local cells = {
        fit({ { "▎", t.bar }, { t.label, "Dim" } }, tw),
        fit({ { "▎", t.bar }, { t.value, t.group } }, tw),
        fit({ { "▎", t.bar }, { t.delta or "", t.dgroup or "Dim" } }, tw),
        fit({ { "▎", t.bar }, { #t.trend > 1 and spark(t.trend, tw - 1) or "", t.bar } }, tw),
      }
      for r = 1, 4 do
        for _, s in ipairs(gap) do rows[r][#rows[r] + 1] = s end
        for _, s in ipairs(cells[r]) do rows[r][#rows[r] + 1] = s end
      end
    end
    if start > 1 then push(E, {}) end
    push(E, rows[1])
    push(E, rows[2])
    if any_delta then push(E, rows[3]) end
    if any_trend then push(E, rows[4]) end
  end
end

function B.table(E, b, width)
  local c = E.c
  local view = model.view(c, b)
  local t = model.table(b, E.state, view)
  local n = #t.cols
  if n == 0 then return end
  local numeric, w = t.numeric, {}
  local heads = {}
  for j = 1, n do
    heads[j] = t.cols[j] .. (t.sort == j and (t.desc and " ▼" or " ▲") or "")
    w[j] = t.head and W(heads[j]) or 1
  end
  for _, r in ipairs(t.rows) do
    for j = 1, n do w[j] = max(w[j], W(r[j].text)) end
  end
  local lead = t.selectable and 2 or 0
  local function total()
    local s = 2 * (n - 1) + lead
    for j = 1, n do s = s + w[j] end
    return s
  end
  while total() > width do
    local big = 1
    for j = 2, n do if w[j] > w[big] then big = j end end
    if w[big] <= 3 then break end
    w[big] = w[big] - 1
  end
  local starts = {}
  local function row(values, group, tones, mark)
    local spans = {}
    if lead > 0 then spans[1] = { mark or "  ", group == "CanvasHeader" and "Normal" or group } end
    local col = lead
    for j = 1, n do
      if j > 1 then
        spans[#spans + 1] = { "  ", group == "CanvasRowSelect" and group or "Normal" }
        col = col + 2
      end
      starts[j] = col + 1
      local tone = tones and tones[j]
      spans[#spans + 1] = { pad(values[j], w[j], numeric[j]), (group ~= "Normal" and group ~= "CanvasHeader" and group) or (tone and model.tone(tone)) or group }
      col = col + w[j]
    end
    return push(E, bone.text.clip(spans, width))
  end
  if t.head then
    local base = #E.targets
    local focus = E.focused and E.ui.cursor
    local line = row(heads, "CanvasHeader")
    if t.sortable then
      local spans = E.out[line]
      for j = 1, n do
        if focus == base + j then
          local idx = (lead > 0 and 1 or 0) + 2 * j - 1
          if spans[idx] then spans[idx] = { spans[idx][1], "CanvasButtonFocus" } end
        end
        target(E, line, starts[j], starts[j] + w[j] - 1, { press = function() model.sort_by(c, b, j) end })
      end
    end
    local rule = {}
    for j = 1, n do rule[j] = string.rep("─", w[j]) end
    row(rule, "WinSeparator", nil, lead > 0 and "  " or nil)
  end
  for _, r in ipairs(t.rows) do
    local values, tones = {}, {}
    for j = 1, n do values[j], tones[j] = r[j].text, r[j].tone end
    if t.selectable then
      local cur = next_is_cursor(E)
      local group = cur and "CanvasButtonFocus" or (r.selected and "CanvasRowSelect" or "Normal")
      local line = row(values, group, tones, r.selected and "▸ " or "  ")
      target(E, line, 1, min(width, total()), { press = function() model.select_row(c, b, t, r) end })
    else
      row(values, "Normal", tones)
    end
  end
  if t.pages > 1 then
    local prev, nxt = pill("‹ prev"), pill("next ›")
    local info = ("  page %d of %d · %d rows  "):format(t.page, t.pages, t.total)
    if W(prev) + W(info) + W(nxt) > width then
      info = (" %d/%d "):format(t.page, t.pages)
    end
    local cp = next_is_cursor(E)
    local spans = { { prev, cp and "CanvasButtonFocus" or (t.page > 1 and "CanvasButton" or "CanvasFieldDim") } }
    spans[2] = { info, "Dim" }
    local line = push(E, spans)
    target(E, line, 1, min(width, W(prev)), { press = function() if t.page > 1 then model.turn_page(c, b, t.page - 1) end end })
    local cn = next_is_cursor(E)
    spans[3] = { nxt, cn and "CanvasButtonFocus" or (t.page < t.pages and "CanvasButton" or "CanvasFieldDim") }
    local from = W(prev) + W(info) + 1
    target(E, line, from, min(width, from + W(nxt) - 1), { press = function() if t.page < t.pages then model.turn_page(c, b, t.page + 1) end end })
    E.out[line] = bone.text.clip(spans, width)
  end
  if t.more > 0 then push(E, { { ("… %d more rows not shown"):format(t.more), "Dim" } }) end
end

local charts = {}

local function bar_cells(room, segs)
  local cells = {}
  for _, sg in ipairs(segs) do
    local x0, x1 = sg[1], sg[2]
    for k = max(0, floor(x0)), min(room - 1, math.ceil(x1) - 1) do
      local a, z = max(x0, k), min(x1, k + 1)
      local cov = z - a
      if cov > 0 then
        local ch
        if cov >= 0.94 then
          ch = "█"
        elseif a <= k + 1e-9 then
          local e = floor(cov * 8 + 0.5)
          ch = e >= 8 and "█" or (e > 0 and EIGHTHS[e + 1] or nil)
        else
          ch = cov > 0.3 and "▐" or nil
        end
        local prev = cells[k]
        if ch and (not prev or cov >= prev[3]) then cells[k] = { ch, sg[3], cov } end
      end
    end
  end
  local spans, run, group = {}, {}, nil
  local function flush()
    if #run > 0 then spans[#spans + 1] = { table.concat(run), group } end
    run = {}
  end
  local last = -1
  for k in pairs(cells) do last = max(last, k) end
  for k = 0, last do
    local cl = cells[k]
    local ch, g = cl and cl[1] or " ", cl and cl[2] or "Normal"
    if g ~= group then flush() group = g end
    run[#run + 1] = ch
  end
  flush()
  return spans, last + 1
end

function charts.bar(E, b, width, labels, series)
  local lo, hi = model.range(series, b)
  local stacked = model.stacked(b, series)
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  local lw = 0
  for i = 1, count do lw = max(lw, W(labels[i] or "")) end
  lw = min(lw, floor(width * 0.35))
  local function total(i)
    local t = 0
    for _, s in ipairs(series) do t = t + (s.values[i] or 0) end
    return t
  end
  local vw = 0
  for i = 1, count do
    if stacked then
      vw = max(vw, W(model.num(total(i), b.unit)))
    else
      for _, s in ipairs(series) do vw = max(vw, W(model.num(s.values[i] or 0, b.unit))) end
    end
  end
  local room = max(4, width - lw - vw - 2 - (lw > 0 and 1 or 0))
  local function x(v) return (model.clamp(v, lo, hi) - lo) / (hi - lo) * room end
  local spans_ = model.spans(b, series)
  legend(E, series, width)
  local function line(label, segs, value)
    local cells, used = bar_cells(room, segs)
    local spans = {}
    if lw > 0 then spans[1] = { pad(label, lw) .. " ", "Dim" } end
    for _, s in ipairs(cells) do spans[#spans + 1] = s end
    spans[#spans + 1] = { string.rep(" ", max(0, room - used)) .. " " .. model.num(value, b.unit), "Dim" }
    push(E, bone.text.clip(spans, width))
  end
  for i = 1, count do
    if stacked then
      local segs = {}
      for si, s in ipairs(series) do segs[si] = { x(spans_[si].lo[i] or 0), x(spans_[si].hi[i] or 0), s.group } end
      line(labels[i] or "", segs, total(i))
    else
      for si, s in ipairs(series) do
        local v = s.values[i] or 0
        line(si == 1 and (labels[i] or "") or "", { { x(min(0, v)), x(max(0, v)), s.group } }, v)
      end
    end
  end
end

local function plot_rows(E, b, h, lo, hi, marks, aw, cols, pick_col)
  local u = (hi - lo) / h
  for r = h, 1, -1 do
    local c0, c1 = lo + (r - 1) * u, lo + r * u
    local label = marks[r]
    local spans = { { pad(label or "", aw, true) .. (label and "┤" or "│"), "Dim" } }
    local used = 0
    for _, col in ipairs(cols) do
      if col.gap then
        spans[#spans + 1] = { string.rep(" ", col.gap), "Normal" }
        used = used + col.gap
      else
        local a, z, best, bestcov = 0, 0, nil, 0
        for _, sp in ipairs(col.spans) do
          local x0, x1 = model.clamp(sp[1], lo, hi), model.clamp(sp[2], lo, hi)
          a, z = min(a, x0), max(z, x1)
          local cov = max(0, min(x1, c1) - max(x0, c0))
          if cov > 0 and cov >= bestcov then best, bestcov = sp[3], cov end
        end
        if col.union == false then
          local sp = col.spans[1]
          a, z = model.clamp(sp[1], lo, hi), model.clamp(sp[2], lo, hi)
        end
        local ch = cell(a, z, c0, c1)
        spans[#spans + 1] = { string.rep(ch, col.w), col.fade and "WinSeparator" or (best or "Normal") }
        used = used + col.w
      end
    end
    local line = push(E, spans)
    target(E, line, aw + 2, aw + 1 + used, { mouse = true, press = function(k) if k then pick_col(k) end end })
  end
end

function charts.column(E, b, width, labels, series)
  local h = floor(model.clamp(b.height or 8, 3, 30))
  local count = #labels
  for _, s in ipairs(series) do count = max(count, #s.values) end
  if count == 0 then return end
  local lo, hi, ticks = model.axis(series, b, h >= 8 and 4 or 2)
  local marks, aw = axis_rows(ticks, lo, hi, b.unit, function(f)
    return model.clamp(math.ceil(f * h - 1e-9), 1, h)
  end)
  local stacked = model.stacked(b, series)
  local avail = width - aw - 1
  local ns = stacked and 1 or max(#series, 1)
  local bw = floor((avail - (count - 1)) / (count * ns))
  local first = 1
  if bw < 1 then
    bw = 1
    first = count - max(1, floor((avail + 1) / (ns + 1))) + 1
  end
  bw = min(bw, 6)
  local view = model.view(E.c, b)
  local point = view.point and view.point >= first and view.point <= count and view.point or nil
  local spans_ = model.spans(b, series)
  legend(E, series, width)
  local cols = {}
  for g = first, count do
    if g > first then cols[#cols + 1] = { gap = 1 } end
    local fade = point ~= nil and g ~= point
    if stacked then
      local sp = {}
      for si, s in ipairs(series) do sp[si] = { spans_[si].lo[g] or 0, spans_[si].hi[g] or 0, s.group } end
      cols[#cols + 1] = { w = bw, spans = sp, fade = fade }
    else
      for si, s in ipairs(series) do
        cols[#cols + 1] = { w = bw, spans = { { spans_[si].lo[g] or 0, spans_[si].hi[g] or 0, s.group } }, fade = fade, union = false }
      end
    end
  end
  local gw = bw * ns
  plot_rows(E, b, h, lo, hi, marks, aw, cols, function(k)
    pick(E, b, model.clamp(first + floor((k - 1) / (gw + 1)), first, count))
  end)
  local centers, names = {}, {}
  for g = first, count do
    centers[#centers + 1] = (g - first) * (gw + 1) + floor((gw - 1) / 2)
    names[#names + 1] = labels[g] or ""
  end
  local text = xlabels(names, centers, (count - first + 1) * (gw + 1) - 1)
  if text then label_row(E, b, width, string.rep(" ", aw + 1), text, count, first) end
  readout(E, b, labels, series, width, point)
end

function charts.area(E, b, width, labels, series)
  local h = floor(model.clamp(b.height or 8, 3, 30))
  local n = 0
  for _, s in ipairs(series) do n = max(n, #s.values) end
  if n == 0 then return end
  local lo, hi, ticks = model.axis(series, b, h >= 8 and 4 or 2)
  local marks, aw = axis_rows(ticks, lo, hi, b.unit, function(f)
    return model.clamp(math.ceil(f * h - 1e-9), 1, h)
  end)
  local cw = max(4, width - aw - 1)
  local view = model.view(E.c, b)
  local point = view.point and view.point <= n and view.point or nil
  local spans_ = model.spans(b, series)
  local function at(list, t)
    local i = floor(t) + 1
    local f = t - floor(t)
    local a, z = list[i] or 0, list[i + 1] or list[i] or 0
    return a + (z - a) * f
  end
  local px = point and (n > 1 and floor((point - 1) / (n - 1) * (cw - 1) + 0.5) or floor(cw / 2)) or nil
  legend(E, series, width)
  local cols = {}
  for x = 0, cw - 1 do
    local t = n > 1 and x / (cw - 1) * (n - 1) or 0
    local sp = {}
    for si, s in ipairs(series) do sp[si] = { at(spans_[si].lo, t), at(spans_[si].hi, t), s.group } end
    cols[#cols + 1] = { w = 1, spans = sp, fade = px ~= nil and x ~= px }
  end
  plot_rows(E, b, h, lo, hi, marks, aw, cols, function(k)
    pick(E, b, n > 1 and floor((k - 1) / max(cw - 1, 1) * (n - 1) + 0.5) + 1 or 1)
  end)
  if #labels > 0 then
    local centers, names = {}, {}
    for i = 1, n do
      centers[i] = n > 1 and floor((i - 1) / (n - 1) * (cw - 1) + 0.5) or floor(cw / 2)
      names[i] = labels[i] or ""
    end
    local text = xlabels(names, centers, cw)
    if text then label_row(E, b, width, string.rep(" ", aw) .. "└", text, n, 1) end
  end
  readout(E, b, labels, series, width, point)
end

function charts.line(E, b, width, labels, series)
  local h = floor(model.clamp(b.height or 8, 2, 30))
  local lo, hi, ticks = model.axis(series, b, h >= 8 and 4 or 2)
  local marks, aw = axis_rows(ticks, lo, hi, b.unit, function(f)
    return floor((1 - f) * (h * 4 - 1) / 4)
  end)
  local cw = max(4, width - aw - 1)
  local G = grid(cw, h)
  local X, Y = G.X, G.Y
  local n = 0
  for _, s in ipairs(series) do n = max(n, #s.values) end
  local view = model.view(E.c, b)
  local point = view.point and view.point <= n and view.point or nil
  for _, s in ipairs(series) do
    local m = #s.values
    local function pt(i)
      local x = m > 1 and (i - 1) / (m - 1) * (X - 1) or (X - 1) / 2
      local y = (model.clamp(s.values[i], lo, hi) - lo) / (hi - lo) * (Y - 1)
      return x, (Y - 1) - y
    end
    if m == 1 then
      local x, y = pt(1)
      G.dot(x, y, s.group)
    end
    for i = 1, m - 1 do
      local x1, y1 = pt(i)
      local x2, y2 = pt(i + 1)
      G.line(x1, y1, x2, y2, s.group)
    end
    if point and s.values[point] then
      local x, y = pt(point)
      G.mark(x, y, "●", s.group)
    end
  end
  legend(E, series, width)
  for cy = 0, h - 1 do
    local label = marks[cy]
    local line = push(E, G.row(cy, { { pad(label or "", aw, true) .. (label and "┤" or "│"), "Dim" } }))
    target(E, line, aw + 2, aw + 1 + cw, { mouse = true, press = function(k)
      if k and n > 0 then pick(E, b, n > 1 and floor((k - 1) / max(cw - 1, 1) * (n - 1) + 0.5) + 1 or 1) end
    end })
  end
  if #labels > 0 and n > 0 then
    local centers, names = {}, {}
    for i = 1, n do
      centers[i] = n > 1 and floor((i - 1) / (n - 1) * (X - 1) / 2) or floor(cw / 2)
      names[i] = labels[i] or ""
    end
    local text = xlabels(names, centers, cw)
    if text then label_row(E, b, width, string.rep(" ", aw) .. "└", text, n, 1) end
  end
  readout(E, b, labels, series, width, point)
end

function charts.spark(E, b, width, _, series)
  local nw = 0
  for _, s in ipairs(series) do nw = max(nw, W(s.name or "")) end
  nw = min(nw, floor(width / 3))
  for _, s in ipairs(series) do
    local last = model.num(s.values[#s.values], b.unit)
    local room = max(1, width - (nw > 0 and nw + 1 or 0) - W(last) - 1)
    local spans = {}
    if nw > 0 then spans[1] = { pad(s.name or "", nw) .. " ", "Dim" } end
    spans[#spans + 1] = { spark(s.values, room), s.group }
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
  if b.title then wrap(E, { { model.text(b.title, E.state), "CanvasHeading" } }, width) end
  local draw = charts[b.chart or "bar"] or charts.bar
  draw(E, b, width, labels, series)
end

function B.gauge(E, b, width)
  local v = tonumber(model.data(b, "value", E.state)) or 0
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  if hi <= lo then hi = lo + 1 end
  local frac = model.clamp((v - lo) / (hi - lo), 0, 1)
  local gw = model.clamp(width, 12, 24)
  gw = gw - gw % 2
  local R = gw - 1
  local rows = math.ceil((R + 1) / 4)
  local G = grid(gw, rows)
  local cx, cy = gw - 0.5, rows * 4 - 1
  local thick = max(3, floor(R / 4))
  local fill = model.tone(b.tone, "Accent")
  for py = 0, G.Y - 1 do
    for px = 0, G.X - 1 do
      local dx, dy = px - cx, cy - py
      local d = math.sqrt(dx * dx + dy * dy)
      if dy >= 0 and d <= R + 0.5 and d >= R - thick then
        local pos = 1 - math.atan2(dy, dx) / math.pi
        if pos <= frac + 1e-9 and frac > 0 then G.dot(px, py, fill, 2) else G.dot(px, py, "WinSeparator", 1) end
      end
    end
  end
  local value = (b.prefix and model.text(b.prefix, E.state) or "") .. model.num(v) .. (b.unit and model.text(b.unit, E.state) or "")
  for i = 0, gw - 1 do G.over[rows - 1][i] = nil end
  local start = floor((gw - W(value)) / 2)
  local k = 0
  for ch in value:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if start + k >= thick / 2 and start + k < gw then G.over[rows - 1][start + k] = { ch, "CanvasValue" } end
    k = k + 1
  end
  for y = 0, rows - 1 do push(E, G.row(y, {})) end
  local label = model.text(b.label, E.state)
  local ends = { model.num(lo), model.num(hi) }
  local mid = max(0, gw - W(ends[1]) - W(ends[2]))
  push(E, bone.text.clip({ { ends[1], "Dim" }, { center(label, mid), "Dim" }, { ends[2], "Dim" } }, width))
end

function B.kv(E, b, width)
  local items = {}
  local lw = 0
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local label = model.text(it.label or it.key, E.state)
      items[#items + 1] = { label = label, value = model.value(it, E.state), tone = it.tone }
      lw = max(lw, W(label))
    end
  end
  lw = min(lw, max(6, floor(width * 0.4)))
  for _, it in ipairs(items) do
    wrap(E, { { it.value, model.tone(it.tone) } }, width, {
      first = { { pad(it.label, lw) .. "  ", "Dim" } },
      rest = { { string.rep(" ", lw + 2), "Normal" } },
    })
  end
end

function B.tags(E, b, width)
  local items = {}
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    local text, tone = it, nil
    if type(it) == "table" then text, tone = it.text or it.label, it.tone end
    local group = model.TONES[tone] and ("CanvasTag_" .. tone) or "CanvasTag"
    items[#items + 1] = { { { pill(model.text(text, E.state)), group } } }
  end
  local line, col = nil, 0
  for _, it in ipairs(items) do
    local w = swidth(it[1])
    if not line or col + w + (col > 0 and 1 or 0) > width then line, col = push(E, {}), 0 end
    local l = E.out[line]
    if col > 0 then
      l[#l + 1] = { " ", "Normal" }
      col = col + 1
    end
    for _, s in ipairs(it[1]) do l[#l + 1] = s end
    col = col + w
    if col > width then E.out[line] = bone.text.clip(l, width) end
  end
end

function B.timeline(E, b, width)
  local items = {}
  local tw = 0
  for _, it in ipairs(model.list(model.data(b, "items", E.state))) do
    if type(it) == "table" then
      local t = { time = model.text(it.time or "", E.state), title = model.text(it.title or it.label or "", E.state),
        text = model.text(it.text or "", E.state), tone = it.tone }
      tw = max(tw, W(t.time))
      items[#items + 1] = t
    end
  end
  tw = min(tw, floor(width / 3))
  local lead = tw > 0 and tw + 1 or 0
  for i, it in ipairs(items) do
    local last = i == #items
    local dot = { "● ", model.tone(it.tone, "Accent") }
    local head = {}
    if lead > 0 then head[1] = { pad(it.time, tw) .. " ", "Dim" } end
    head[#head + 1] = dot
    head[#head + 1] = { it.title, it.tone and model.tone(it.tone) or "CanvasStrong" }
    local first = {}
    for k = 1, #head - 1 do first[k] = head[k] end
    wrap(E, { head[#head] }, width, { first = first,
      rest = { { string.rep(" ", lead) .. (last and "  " or "│ "), "WinSeparator" } } })
    if it.text ~= "" then
      local bar = { { string.rep(" ", lead) .. (last and "  " or "│ "), "WinSeparator" } }
      wrap(E, { { it.text, "Dim" } }, width, { first = bar, rest = bar })
    end
  end
end

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

function B.heatmap(E, b, width)
  local c = E.c
  local h = model.heat(b, E.state)
  local view = model.view(c, b)
  if h.kind == "matrix" then
    local rlw = 0
    for _, r in ipairs(h.rows) do rlw = max(rlw, W(r)) end
    rlw = min(rlw, floor(width / 3))
    local ncol = 0
    for _, row in ipairs(h.cells) do ncol = max(ncol, #row) end
    local clw = 2
    for _, cl in ipairs(h.cols) do clw = max(clw, min(W(cl), 4)) end
    local fitn = max(1, floor((width - (rlw > 0 and rlw + 1 or 0) + 1) / (clw + 1)))
    ncol = min(ncol, fitn)
    local lead = rlw > 0 and rlw + 1 or 0
    if #h.cols > 0 then
      local parts = {}
      for j = 1, ncol do parts[j] = pad(h.cols[j] or "", clw) end
      push(E, bone.text.clip({ { string.rep(" ", lead) .. table.concat(parts, " "), "Dim" } }, width))
    end
    for i, row in ipairs(h.cells) do
      local spans = {}
      if lead > 0 then spans[1] = { pad(h.rows[i] or "", rlw) .. " ", "Dim" } end
      for j = 1, ncol do
        if j > 1 then spans[#spans + 1] = { " ", "Normal" } end
        local lvl = model.level(row[j], h.max)
        local on = view.cell and view.cell[1] == i and view.cell[2] == j
        spans[#spans + 1] = { string.rep(pills and "█" or heat_char(lvl), clw), on and "CanvasButtonFocus" or ("CanvasHeat" .. lvl) }
      end
      local line = push(E, spans)
      target(E, line, lead + 1, lead + ncol * (clw + 1) - 1, { mouse = true, press = function(k)
        if not k then return end
        local j = floor((k - 1) / (clw + 1)) + 1
        if row[j] == nil then return end
        if view.cell and view.cell[1] == i and view.cell[2] == j then
          view.cell = nil
        else
          view.cell = { i, j, ((h.rows[i] or ("row " .. i)) .. " · " .. (h.cols[j] or ("col " .. j))), row[j] }
        end
        model.changed(c)
      end })
    end
  else
    local weeks = h.weeks
    local nw = min(#weeks, max(1, floor((width - 4) / 2)))
    local first = #weeks - nw + 1
    local months = {}
    local cursor = 0
    for w = first, #weeks do
      local col = weeks[w]
      for r = 1, 7 do
        local d = col[r]
        if d and d.day:sub(9, 10) == "01" then
          local at = 4 + (w - first) * 2
          local name = MONTHS[tonumber(d.day:sub(6, 7))]
          if at >= cursor and at + 3 <= 4 + nw * 2 then
            months[#months + 1] = string.rep(" ", at - cursor) .. name
            cursor = at + 3
          end
        end
      end
    end
    if #months > 0 then push(E, bone.text.clip({ { table.concat(months), "Dim" } }, width)) end
    local names = { "Mo", "", "We", "", "Fr", "", "" }
    for r = 1, 7 do
      local spans = { { pad(names[r], 3) .. " ", "Dim" } }
      for w = first, #weeks do
        local d = weeks[w][r]
        if d then
          local lvl = model.level(d.value, h.max)
          local on = view.cell and view.cell[1] == d.day
          spans[#spans + 1] = { heat_char(lvl), on and "CanvasButtonFocus" or ("CanvasHeat" .. lvl) }
          spans[#spans + 1] = { " ", "Normal" }
        else
          spans[#spans + 1] = { "  ", "Normal" }
        end
      end
      local line = push(E, bone.text.clip(spans, width))
      target(E, line, 5, min(width, 4 + nw * 2), { mouse = true, press = function(k)
        if not k then return end
        local d = weeks[first + floor((k - 1) / 2)]
        d = d and d[r]
        if not d then return end
        if view.cell and view.cell[1] == d.day then
          view.cell = nil
        else
          view.cell = { d.day, nil, model.date_label(d.day, true), d.value }
        end
        model.changed(c)
      end })
    end
    local key = { { "    less ", "Dim" } }
    for lvl = 0, 4 do key[#key + 1] = { heat_char(lvl) .. (lvl < 4 and " " or ""), "CanvasHeat" .. lvl } end
    key[#key + 1] = { " more", "Dim" }
    push(E, bone.text.clip(key, width))
  end
  if view.cell then
    push(E, bone.text.clip({ { "▸ ", "Accent" }, { view.cell[3], "CanvasStrong" }, { "  " .. model.num(view.cell[4], b.unit), "Normal" } }, width))
  end
end

local WIRE = { [0] = " ", "╵", "╷", "│", "╴", "╯", "╮", "┤", "╶", "╰", "╭", "├", "─", "┴", "┬", "┼" }
local LIGHT = { "╭", "─", "╮", "│", "╰", "╯" }
local HEAVY = { "┏", "━", "┓", "┃", "┗", "┛" }

function B.flow(E, b, width)
  local c = E.c
  local F = model.flow(b, E.state, W)
  if #F.boxes == 0 then
    push(E, { { "(no nodes)", "Dim" } })
    return
  end
  local cols = F.w
  for _, wire in ipairs(F.wires) do
    if wire.label then cols = max(cols, wire.label.x + W(wire.label.text) + 1) end
  end
  local ch, hl, mask = {}, {}, {}
  for y = 0, F.h - 1 do
    ch[y], hl[y], mask[y] = {}, {}, {}
    for x = 0, cols - 1 do ch[y][x], hl[y][x], mask[y][x] = " ", "Normal", 0 end
  end
  local function put(x, y, s, group)
    if ch[y] and x >= 0 and x < cols then ch[y][x], hl[y][x] = s, group end
  end
  local function text(x, y, s, group)
    for cp in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
      put(x, y, cp, group)
      if W(cp) == 2 then put(x + 1, y, "", group) end
      x = x + max(W(cp), 1)
    end
  end
  local function link(x, y, bits, group)
    if not mask[y] or x < 0 or x >= cols then return end
    mask[y][x] = bit.bor(mask[y][x], bits)
    hl[y][x] = group
  end
  local wires = {}
  for _, wire in ipairs(F.wires) do
    if not wire.tone then wires[#wires + 1] = wire end
  end
  for _, wire in ipairs(F.wires) do
    if wire.tone then wires[#wires + 1] = wire end
    wire.group = wire.tone and model.tone(wire.tone) or "Dim"
  end
  for _, wire in ipairs(wires) do
    local p, g = wire.points, wire.group
    link(p[1][1], p[1][2], wire.side == "right" and 4 or wire.side == "left" and 8 or 1, g)
    link(p[#p][1], p[#p][2], 2, g)
    for i = 2, #p do
      local x1, y1, x2, y2 = p[i - 1][1], p[i - 1][2], p[i][1], p[i][2]
      if y1 == y2 then
        local a, z = min(x1, x2), max(x1, x2)
        for x = a, z do link(x, y1, (x > a and 4 or 0) + (x < z and 8 or 0), g) end
      else
        local a, z = min(y1, y2), max(y1, y2)
        for y = a, z do link(x1, y, (y > a and 1 or 0) + (y < z and 2 or 0), g) end
      end
    end
  end
  for y = 0, F.h - 1 do
    for x = 0, cols - 1 do
      if mask[y][x] > 0 then ch[y][x] = WIRE[mask[y][x]] end
    end
  end
  for _, wire in ipairs(wires) do
    local p = wire.up and wire.points[1] or wire.points[#wire.points]
    local head = not wire.up and "▼" or wire.side == "right" and "◀" or wire.side == "left" and "▶" or "▲"
    put(p[1], p[2], head, wire.group)
  end
  local clickable = {}
  for _, box in ipairs(F.boxes) do
    if box.action and box.x < width then
      clickable[#clickable + 1] = box
      box.target = #E.targets + 3 * #clickable - 1
    end
  end
  for _, box in ipairs(F.boxes) do
    local set = box.current and HEAVY or LIGHT
    local g = box.tone and model.tone(box.tone) or "Dim"
    local lg = box.tone and model.tone(box.tone) or "Normal"
    if box.target and E.focused and E.ui.cursor == box.target then lg = "CanvasButtonFocus" end
    local x, y, w = box.x, box.y, box.w
    put(x, y, set[1], g)
    put(x + w - 1, y, set[3], g)
    put(x, y + 1, set[4], g)
    put(x + w - 1, y + 1, set[4], g)
    put(x, y + 2, set[5], g)
    put(x + w - 1, y + 2, set[6], g)
    for i = 1, w - 2 do
      put(x + i, y, set[2], g)
      put(x + i, y + 2, set[2], g)
      put(x + i, y + 1, " ", lg)
    end
    local label = box.current and ("▶ " .. box.label) or box.label
    text(x + 1 + floor((w - 2 - W(label)) / 2), y + 1, label, lg)
  end
  for _, wire in ipairs(wires) do
    local x, y = wire.tail[1], wire.tail[2]
    if ch[y] and ch[y][x] ~= "━" and ch[y][x] ~= "┃" then
      put(x, y, wire.up and "┴" or wire.side == "right" and "├" or wire.side == "left" and "┤" or "┬", wire.group)
    end
  end
  for _, wire in ipairs(wires) do
    local l = wire.label
    if l then text(l.x - 1, l.y, " " .. l.text .. " ", wire.group) end
  end
  local first = #E.out + 1
  for y = 0, F.h - 1 do
    local spans, cur, buf = {}, nil, {}
    for x = 0, cols - 1 do
      if hl[y][x] ~= cur then
        if cur then spans[#spans + 1] = { table.concat(buf), cur } end
        cur, buf = hl[y][x], {}
      end
      buf[#buf + 1] = ch[y][x]
    end
    if cur then spans[#spans + 1] = { table.concat(buf), cur } end
    push(E, swidth(spans) > width and bone.text.clip(spans, width) or spans)
  end
  for _, box in ipairs(clickable) do
    local press = function() model.press(c, box.action, box.label) end
    for dy = 0, 2 do
      target(E, first + box.y + dy, box.x + 1, min(width, box.x + box.w), { mouse = dy ~= 1, press = press })
    end
  end
end

function B.image(E, b, width)
  local c = E.c
  local path = model.text(b.path, E.state)
  local alt = model.text(b.alt or "", E.state)
  local name = path:match("[^/\\]+$") or path
  local cur = next_is_cursor(E)
  local open = pill("open")
  local spans = { { "▣ ", "Accent" }, { alt ~= "" and alt or name, "Normal" } }
  if alt ~= "" then spans[#spans + 1] = { "  " .. name, "Dim" } end
  local room = width - W(open) - 2
  spans = fit(spans, max(room, 4))
  local from = swidth(spans) + 2
  spans[#spans + 1] = { "  ", "Normal" }
  spans[#spans + 1] = { open, cur and "CanvasButtonFocus" or "CanvasButton" }
  local line = push(E, bone.text.clip(spans, width))
  target(E, line, from + 1, from + W(open), { press = function() model.open(c, path) end })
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
  local group = on and "CanvasButtonFocus" or (b.primary and "CanvasButtonPrimary")
    or (model.TONES[b.tone] and b.tone ~= "normal" and ("CanvasButton_" .. b.tone)) or "CanvasButton"
  local c = E.c
  return { { pill(label), group } }, { press = function() model.press(c, b.action, label) end }
end

function inline.toggle(E, b)
  local on = model.truthy(model.get(E.state, b.key))
  local cur = next_is_cursor(E)
  local bad = model.problem_shown(E.c, b)
  local label = model.text(b.label or b.key, E.state)
  local c = E.c
  return {
    { on and "[x] " or "[ ] ", cur and "CanvasButtonFocus" or (bad and "ErrorMsg" or (on and "Accent" or "Dim")) },
    { label, cur and "CanvasButtonFocus" or (bad and "ErrorMsg" or "Normal") },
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
    if col + w > width then E.out[line] = bone.text.clip(l, width) end
    if t then target(E, line, col + 1, min(width, col + w), t) end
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
  problem(E, b, width)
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
    for _, k in ipairs(kids) do
      if k.type == "toggle" then problem(E, k, width) end
    end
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
  if b.required and label ~= "" then label = label .. " *" end
  local cur = next_is_cursor(E)
  local bad = model.problem_shown(c, b)
  local lw = label ~= "" and W(label) + 1 or 0
  local fw = model.clamp(width - lw - 2, 6, 48)
  if lw + fw + 2 > width then
    if label ~= "" then wrap(E, { { label, bad and "ErrorMsg" or "Dim" } }, width) end
    lw = 0
    fw = model.clamp(width - 2, 6, 48)
  end
  local shown, group = value, "Normal"
  if editing then
    shown = value .. "▏"
    if W(shown) > fw then shown = "…" .. tail_fit(shown, fw - 1) end
  elseif value == "" then
    shown, group = model.text(b.placeholder or "", E.state), "Dim"
  end
  local spans = {}
  if lw > 0 then spans[1] = { label .. " ", bad and "ErrorMsg" or "Dim" } end
  if pills then
    local g = editing and "CanvasFieldEdit" or (cur and "CanvasButtonFocus" or (bad and "CanvasFieldError")
      or (group == "Dim" and "CanvasFieldDim" or "CanvasButton"))
    spans[#spans + 1] = { " " .. pad(shown, fw) .. " ", g }
  else
    local edge = (editing or cur) and "Accent" or (bad and "ErrorMsg" or "WinSeparator")
    spans[#spans + 1] = { "[", edge }
    spans[#spans + 1] = { pad(shown, fw), cur and not editing and "Selection" or group }
    spans[#spans + 1] = { "]", edge }
  end
  local line = push(E, bone.text.clip(spans, width))
  local open = E.open
  target(E, line, lw + 1, min(width, lw + fw + 2), {
    input = true,
    input_key = b.key,
    press = function()
      if E.container == "chat" then
        if open then open(c, b.key, b.action, label) end
        return
      end
      ui.editing, ui.edit_action, ui.edit_label = b.key, b.action, label
      model.changed(c)
    end,
  })
  if bad then wrap(E, { { "! " .. bad, "ErrorMsg" } }, width, { first = string.rep(" ", lw) }) end
end

function B.choice(E, b, width)
  local c = E.c
  local bad = model.problem_shown(c, b)
  if b.label then wrap(E, { { model.text(b.label, E.state) .. (b.required and " *" or ""), bad and "ErrorMsg" or "Dim" } }, width) end
  local items = {}
  for _, o in ipairs(model.options(b, E.state)) do
    local on = model.chosen(b, E.state, o.value)
    local cur = next_is_cursor(E)
    local mark = b.multiple and (on and "[x] " or "[ ] ") or (on and "(•) " or "( ) ")
    local t = { press = function() model.choose(c, b, o.value) end }
    E.targets[#E.targets + 1] = t
    items[#items + 1] = { {
      { mark, cur and "CanvasButtonFocus" or (on and "Accent" or "Dim") },
      { o.label, cur and "CanvasButtonFocus" or (on and "CanvasStrong" or "Normal") },
    }, t }
  end
  for _, it in ipairs(items) do
    for n = #E.targets, 1, -1 do
      if E.targets[n] == it[2] then table.remove(E.targets, n) break end
    end
  end
  flow(E, items, width)
  if bad then wrap(E, { { "! " .. bad, "ErrorMsg" } }, width) end
end

function B.slider(E, b, width)
  local c = E.c
  local label, vt, v, lo, hi = model.slider(b, E.state)
  local run = E.run or {}
  local cur = next_is_cursor(E)
  local bad = model.problem_shown(c, b)
  local lw, rw = max(run.lw or 0, W(label)), max(run.rw or 0, W(vt))
  local off = lw > 0 and lw + 1 or 0
  local tw = width - off - rw - 1
  if tw < 8 then
    wrap(E, { { label, bad and "ErrorMsg" or "Dim" } }, width)
    off, tw = 0, width - rw - 1
  end
  tw = model.clamp(tw, 8, 48)
  local pos = floor((v - lo) / (hi - lo) * (tw - 1) + 0.5)
  local spans = {}
  if off > 0 then spans[1] = { pad(label, lw) .. " ", bad and "ErrorMsg" or (cur and "CanvasStrong" or "Dim") } end
  spans[#spans + 1] = { string.rep("━", pos), "Accent" }
  spans[#spans + 1] = { cur and "◉" or "●", cur and "CanvasButtonFocus" or "Accent" }
  spans[#spans + 1] = { string.rep("─", tw - pos - 1), "WinSeparator" }
  spans[#spans + 1] = { " " .. pad(vt, rw, true), "CanvasValue" }
  local line = push(E, bone.text.clip(spans, width))
  local step = tonumber(b.step) or ((hi - lo) / 20)
  target(E, line, off + 1, min(width, off + tw), {
    press = function(col)
      if col then model.slide(c, b, lo + (col - 1) / max(tw - 1, 1) * (hi - lo)) end
    end,
    key = function(k)
      if k == "left" or k == "h" then model.slide(c, b, v - step) return true end
      if k == "right" or k == "l" then model.slide(c, b, v + step) return true end
      return false
    end,
  })
  if bad then wrap(E, { { "! " .. bad, "ErrorMsg" } }, width, { first = string.rep(" ", off) }) end
end

function B.number(E, b, width)
  local c = E.c
  local label, vt, v, lo, hi = model.number(b, E.state)
  local run = E.run or {}
  local cur = next_is_cursor(E)
  local bad = model.problem_shown(c, b)
  local lw, rw = max(run.lw or 0, W(label)), max(run.rw or 0, W(vt), 3)
  local off = lw > 0 and lw + 1 or 0
  if off + rw + 12 > width then
    wrap(E, { { label, bad and "ErrorMsg" or "Dim" } }, width)
    off = 0
  end
  local minus, plus = pill("−"), pill("+")
  local base = cur and "CanvasButtonFocus" or "CanvasButton"
  local spans = {}
  if off > 0 then spans[1] = { pad(label, lw) .. " ", bad and "ErrorMsg" or (cur and "CanvasStrong" or "Dim") } end
  spans[#spans + 1] = { minus, v > lo and base or "CanvasFieldDim" }
  spans[#spans + 1] = { " " .. pad(vt, rw, true) .. " ", bad and "ErrorMsg" or "CanvasValue" }
  spans[#spans + 1] = { plus, v < hi and base or "CanvasFieldDim" }
  local line = push(E, bone.text.clip(spans, width))
  local mw, vw = W(minus), rw + 2
  target(E, line, off + 1, off + mw + vw + W(plus), {
    press = function(col)
      if not col then return end
      if col <= mw then model.step(c, b, -1) elseif col > mw + vw then model.step(c, b, 1) end
    end,
    key = function(k)
      if k == "left" or k == "h" or k == "-" then model.step(c, b, -1) return true end
      if k == "right" or k == "l" or k == "+" then model.step(c, b, 1) return true end
      return false
    end,
  })
  if bad then wrap(E, { { "! " .. bad, "ErrorMsg" } }, width, { first = string.rep(" ", off) }) end
end

function B.date(E, b, width)
  local c = E.c
  local view = model.view(c, b)
  local v = model.date_value(b, E.state)
  local label = model.text(b.label or b.key, E.state) .. (b.required and " *" or "")
  local cur = next_is_cursor(E)
  local bad = model.problem_shown(c, b)
  local shown = v and model.date_label(v) or model.text(b.placeholder or "pick a date", E.state)
  local field = " " .. shown .. (view.open and " ▴ " or " ▾ ")
  local field_str = pills and field or ("[" .. field .. "]")
  local lw = W(label) + 1
  local spans = { { label .. " ", bad and "ErrorMsg" or "Dim" } }
  if lw + W(field_str) > width then
    wrap(E, { { label, bad and "ErrorMsg" or "Dim" } }, width)
    spans, lw = {}, 0
  end
  local g = cur and "CanvasButtonFocus" or (bad and "CanvasFieldError") or (v and "CanvasButton" or "CanvasFieldDim")
  spans[#spans + 1] = { field_str, g }
  local line = push(E, bone.text.clip(spans, width))
  target(E, line, lw + 1, min(width, lw + W(field_str)), {
    press = function()
      view.open = not view.open
      view.month = v or view.month
      model.changed(c)
    end,
    key = function(k)
      local d = (k == "left" or k == "h") and -1 or ((k == "right" or k == "l") and 1) or nil
      if not d then return false end
      model.set_date(c, b, model.date_add(v or model.today(), v and d or 0))
      return true
    end,
  })
  if bad then wrap(E, { { "! " .. bad, "ErrorMsg" } }, width, { first = string.rep(" ", lw) }) end
  if not view.open then return end
  local weeks, title = model.month(view.month or v)
  local cw = 20
  local indent = lw + cw <= width and lw or 0
  local prev, nxt = pill("‹"), pill("›")
  local mid = max(1, cw - W(prev) - W(nxt))
  local cm = next_is_cursor(E)
  local head_spans = indent > 0 and { { string.rep(" ", indent), "Normal" } } or {}
  head_spans[#head_spans + 1] = { prev, "CanvasButton" }
  head_spans[#head_spans + 1] = { center(title, mid), cm and "CanvasButtonFocus" or "CanvasStrong" }
  head_spans[#head_spans + 1] = { nxt, "CanvasButton" }
  local head = push(E, bone.text.clip(head_spans, width))
  local function shift(dm)
    view.month = model.date_add(view.month or v or model.today(), 0, dm)
    model.changed(c)
  end
  target(E, head, indent + 1, min(width, indent + cw), {
    press = function(col)
      if col and col <= W(prev) then shift(-1) elseif col and col > W(prev) + mid then shift(1) end
    end,
    key = function(k)
      if k == "left" or k == "h" then shift(-1) return true end
      if k == "right" or k == "l" then shift(1) return true end
      return false
    end,
  })
  local wd_spans = indent > 0 and { { string.rep(" ", indent), "Normal" }, { WEEKDAYS:sub(2), "Dim" } }
    or { { WEEKDAYS:sub(2), "Dim" } }
  push(E, bone.text.clip(wd_spans, width))
  local today = model.today()
  for _, week in ipairs(weeks) do
    local spans_ = indent > 0 and { { string.rep(" ", indent), "Normal" } } or {}
    for k, day in ipairs(week) do
      if k > 1 then spans_[#spans_ + 1] = { " ", "Normal" } end
      if day then
        local ok = model.date_ok(b, day)
        local g2 = day == v and "CanvasButtonPrimary" or (not ok and "WinSeparator") or (day == today and "Accent") or "Normal"
        spans_[#spans_ + 1] = { ("%2d"):format(tonumber(day:sub(9, 10))), g2 }
      else
        spans_[#spans_ + 1] = { "  ", "Normal" }
      end
    end
    local wl = push(E, bone.text.clip(spans_, width))
    target(E, wl, indent + 1, min(width, indent + 20), { mouse = true, press = function(col)
      if not col then return end
      local day = week[model.clamp(floor((col - 1) / 3) + 1, 1, 7)]
      if day and model.date_ok(b, day) then
        view.open = false
        model.set_date(c, b, day)
      end
    end })
  end
end

function B.tabs(E, b, width)
  local c = E.c
  local tabs = model.list(b.tabs)
  if #tabs == 0 then return end
  local key = b.key or "tab"
  local cur = model.clamp(tonumber(model.get(E.state, key)) or 1, 1, #tabs)
  local base = #E.targets
  local items, spans, rule, col = {}, {}, {}, 0
  for i, tab in ipairs(tabs) do
    local on = i == cur
    local at = E.focused and E.ui.cursor == base + i
    local t = {
      press = function()
        model.set(c.state, key, i)
        model.changed(c)
      end,
      key = function(k)
        local to = ((k == "left" or k == "h") and i - 1) or ((k == "right" or k == "l") and i + 1) or nil
        if not to or to < 1 or to > #tabs then return false end
        model.set(c.state, key, to)
        E.ui.cursor = (E.ui.cursor or 1) + (to - i)
        model.changed(c)
        return true
      end,
    }
    local label = " " .. model.text(type(tab) == "table" and tab.label or ("Tab " .. i), E.state) .. " "
    local w = W(label)
    local span = { label, at and "CanvasButtonFocus" or (on and "CanvasTitle" or "Dim") }
    items[i] = { { span }, t, col + (i > 1 and 2 or 1) }
    if i > 1 then
      spans[#spans + 1] = { " ", "Normal" }
      rule[#rule + 1] = { "─", "WinSeparator" }
      col = col + 1
    end
    spans[#spans + 1] = span
    rule[#rule + 1] = { string.rep(on and "━" or "─", w), on and "Accent" or "WinSeparator" }
    items[i][3] = col + 1
    col = col + w
  end
  if col <= width then
    local line = push(E, spans)
    rule[#rule + 1] = { string.rep("─", width - col), "WinSeparator" }
    push(E, rule)
    for _, it in ipairs(items) do
      target(E, line, it[3], it[3] + swidth(it[1]) - 1, it[2])
    end
  else
    flow(E, items, width)
    push(E, { { string.rep("─", max(width, 1)), "WinSeparator" } })
  end
  local tab = tabs[cur]
  if type(tab) == "table" then L.blocks(E, model.list(tab.blocks), width) end
end

function L.blocks(E, list, width)
  local first, prev_gap = true, false
  local saved = E.run
  E.run = nil
  list = model.list(list)
  for i, b in ipairs(list) do
    if type(b) == "table" and model.visible(b, E.state) then
      if model.runs(b.type) then
        if not E.run or E.run.type ~= b.type then E.run = model.run(list, i, E.state, W) end
      else
        E.run = nil
      end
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
  E.run = saved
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
  if E.container ~= "chat" then
    local flash, tone = model.flashing(c)
    if flash then
      push(E, {})
      wrap(E, { { flash, tone } }, width)
    end
  end
  local live
  if type(c.refresh) == "table" and c.refresh.command then
    local spans, label
    if c.live then
      local every = model.clamp(c.refresh.every or 5, 1, 3600)
      spans = { { "● live", "Success" }, { " · every " .. every .. "s" .. (c.updated and (" · " .. ago(bone.now() - c.updated)) or ""), "Dim" } }
      label = pill("■ stop")
    else
      spans = { { "○ paused", "Dim" } }
      label = pill("▶ live")
    end
    local cur = next_is_cursor(E)
    local btn = { label, cur and "CanvasButtonFocus" or "CanvasButton" }
    local toggle = E.toggle_live
    push(E, {})
    if swidth(spans) + 2 + W(label) > width then
      if c.live and W("● live") + 2 + W(label) <= width then
        spans = { { "● live", "Success" }, { "  ", "Normal" } }
        local from = swidth(spans) + 1
        spans[#spans + 1] = btn
        live = push(E, bone.text.clip(spans, width))
        target(E, live, from, min(width, from + W(label) - 1), { press = function() if toggle then toggle(c) end end })
      else
        push(E, bone.text.clip(spans, width))
        live = push(E, bone.text.clip({ btn }, width))
        target(E, live, 1, min(width, W(label)), { press = function() if toggle then toggle(c) end end })
      end
    else
      spans[#spans + 1] = { "  ", "Normal" }
      local from = swidth(spans) + 1
      spans[#spans + 1] = btn
      live = push(E, spans)
      target(E, live, from, from + W(label) - 1, { press = function() if toggle then toggle(c) end end })
    end
    if c.live_error then wrap(E, { { "! " .. c.live_error, "ErrorMsg" } }, width) end
  end
  L.controls(E, width, live)
end

function L.controls(E, width, line)
  local items = {}
  for i, p in ipairs(E.places or {}) do
    items[#items + 1] = { label = pill(p.label), press = p.press, lead = i == 1 and "show " or "" }
  end
  if E.close then items[#items + 1] = { label = pill("✕ close"), press = E.close, lead = "" } end
  if #items == 0 then return end
  local spans = line and E.out[line]
  if not spans then push(E, {}) end
  for _, it in ipairs(items) do
    local gap = spans and #spans > 0 and "  " or ""
    if not spans or swidth(spans) + W(gap .. it.lead .. it.label) > width then
      spans, gap = {}, ""
      line = push(E, spans)
    end
    local lead = W(gap .. it.lead .. it.label) + swidth(spans) <= width and it.lead or ""
    if gap ~= "" then spans[#spans + 1] = { gap, "Normal" } end
    if lead ~= "" then spans[#spans + 1] = { lead, "Dim" } end
    local from = swidth(spans) + 1
    spans[#spans + 1] = { it.label, next_is_cursor(E) and "CanvasButtonFocus" or "CanvasButton" }
    local press = it.press
    target(E, line, from, min(width, from + W(it.label) - 1), { press = function() press() end })
  end
end

local function nav(T, from, dir)
  local k = from + dir
  while T[k] and T[k].mouse do k = k + dir end
  return T[k] and k or nil
end

function L.render(c, width, opts)
  opts = opts or {}
  local container = opts.container or "chat"
  c.ui[container] = c.ui[container] or {}
  styles()
  local function pass()
    local E = {
      c = c, state = c.state, out = {}, targets = {}, ui = c.ui[container], container = container,
      focused = opts.focused, open = opts.open, toggle_live = opts.toggle_live, close = opts.close,
      places = opts.places,
    }
    L.blocks(E, c.blocks, width)
    L.status(E, width)
    return E
  end
  local ui = c.ui[container]
  local before = ui.cursor
  local E = pass()
  local T = E.targets
  local cur = ui.cursor and model.clamp(ui.cursor, 1, math.max(#T, 1)) or 1
  if T[cur] and T[cur].mouse then cur = nav(T, cur, 1) or nav(T, cur, -1) end
  ui.cursor = (#T > 0 and cur) or nil
  if opts.focused and ui.cursor ~= before and ui.cursor ~= nil then
    E = pass()
    T = E.targets
  end
  ui.targets = T
  return E.out, T
end

function L.key(c, container, k)
  local ui = c.ui[container]
  if not ui then return false end
  if ui.editing then
    if k == "enter" or k == "esc" or k == "tab" then
      local action, label = ui.edit_action, ui.edit_label
      ui.editing, ui.edit_action, ui.edit_label = nil, nil, nil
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
  if #T == 0 or not ui.cursor then return false end
  local n = ui.cursor
  if k == "down" or k == "tab" or k == "j" then
    local to = nav(T, n, 1)
    if not to then return false end
    ui.cursor, ui.moved = to, true
    return true
  end
  if k == "up" or k == "shift+tab" or k == "k" then
    local to = nav(T, n, -1)
    if not to then return false end
    ui.cursor, ui.moved = to, true
    return true
  end
  if k == "home" or k == "end" then
    local to = k == "home" and nav(T, 0, 1) or nav(T, #T + 1, -1)
    if not to then return false end
    ui.cursor, ui.moved = to, true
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
      if not t.mouse then ui.cursor = n end
      if t.press then t.press(col - t.from + 1) end
      return true
    end
  end
  return false
end

return L
