local M = {}

local style = require("bone.nodes.style")
local widgets = require("bone.nodes.widgets")
local BODY, SMALL = style.size.body, style.size.small
local HEAT = { "40", "73", "b3", "ff" }
local CELL, STEP, SIDE = 11, 14, 40

function M.fill(color)
  return color:sub(1, 1) == "#" and color or style.alpha(color, "ff", "fg", style.primary())
end

function M.track()
  return style.alpha("Dim", "40", "fg", "Selection")
end

local function line(value, hl, size, height, extra)
  return { direction = "row", align = "center", height = height, shrink = 0,
    widgets.extend({ text = value, hl = hl, size = size, wrap = false, text_overflow = "ellipsis", shrink = 1 }, extra) }
end

local function cards(list, room)
  local per = room < 520 and 2 or #list
  local out = { direction = "column", gap = 12, padding = { 0, 10 }, margin = { 26, 0, 0, 0 } }
  for first = 1, #list, per do
    local row = { direction = "row", gap = 12 }
    for i = first, math.min(first + per - 1, #list) do
      local card = list[i]
      row[#row + 1] = style.finish({ grow = 1, width = 0, direction = "column", padding = { 12, 16 }, radius = 9, border = 1,
        border_color = widgets.row_line(), bg = "Sidebar",
        line(card.label, "Dim", SMALL, 20), line(card.value, "Normal", 20, 28, { bold = true }), line(card.note or "", "Dim", SMALL, 20) })
    end
    out[#out + 1] = row
  end
  return out
end

local function bars(list, room)
  local gap = #list <= 12 and 14 or #list <= 40 and 5 or 2
  local each = (room - 20 - gap * (#list - 1)) / math.max(1, #list)
  local every, max = math.max(1, math.ceil(38 / (each + gap))), 0
  for _, b in ipairs(list) do max = math.max(max, b.value) end
  local row = { direction = "row", gap = gap, height = 150, padding = { 0, 10 }, margin = { 4, 0, 0, 0 } }
  for i, b in ipairs(list) do
    local tall = b.value > 0 and math.max(3, math.floor(120 * b.value / max)) or 1
    row[i] = widgets.press({ grow = 1, width = 0, direction = "column", justify = "end", gap = 7, tooltip = b.tip,
      { height = tall, shrink = 0, radius = math.min(4, tall / 2), bg = b.value > 0 and style.primary(b.current and "ff" or "86") or M.track() },
      { height = 20, shrink = 0, direction = "row", justify = "center", align = "center",
        (i - 1) % every == 0 and { text = b.label, hl = "Dim", size = SMALL, wrap = false, shrink = 0 } or nil },
    }, b.press, nil, false)
  end
  return row
end

local function total(t, room)
  local button = t.button and widgets.quiet_button(t.button.label, t.button.press) or nil
  local under = button and room < 520
  return { direction = "column", gap = 10, padding = { 0, 10 }, margin = { 28, 0, 0, 0 },
    { direction = "row", align = "center", gap = 10,
      { text = t.value, hl = "Normal", bold = true, size = 26, wrap = false, shrink = 0 },
      { text = t.text, hl = t.bad and "WarningMsg" or "Dim", size = BODY + 1, grow = 1, width = 0, padding = { 7, 0, 0, 0 }, wrap = true },
      not under and button or nil },
    under and { direction = "row", button } or nil }
end

local function stack(parts, room)
  local bar = { direction = "row", gap = 2, height = 12, radius = 6, overflow = "hidden", bg = M.track(), margin = { 14, 10, 0, 10 } }
  for _, p in ipairs(parts) do
    if p.part > 0 then bar[#bar + 1] = { width = ("%.2f%%"):format(p.part * 100), height = 12, shrink = 1, bg = M.fill(p.color), tooltip = p.label } end
  end
  local whole = 0
  for _, p in ipairs(parts) do whole = whole + p.part end
  local right = whole > 0.995 and 6 or 0
  if bar[1] then
    local left = math.min(6, tonumber(bar[1].width:sub(1, -2)) / 100 * (room - 20) / 2)
    bar[#bar].radius = { 0, right, right, 0 }
    bar[1].radius = #bar == 1 and { left, right, right, left } or { left, 0, 0, left }
  end
  return bar
end

local function grid(g, room)
  local count = #g.rows[1].cells
  local shown = math.min(count, math.floor((room - 20 - SIDE) / STEP))
  local skip = count - shown
  local out = { direction = "column", gap = STEP - CELL, padding = { 0, 10 }, margin = { 4, 0, 0, 0 } }
  local axis = { direction = "row", gap = STEP - CELL, height = 18, { width = SIDE - 3, shrink = 0 } }
  for c = skip + 1, count do
    axis[#axis + 1] = { width = CELL, shrink = 0, direction = "row",
      g.axis[c] and { text = g.axis[c], hl = "Dim", size = style.size.micro, wrap = false, shrink = 0 } or nil }
  end
  out[1] = axis
  for r, row in ipairs(g.rows) do
    local cells = { direction = "row", gap = STEP - CELL, align = "center", height = CELL,
      { text = row.label, hl = "Dim", size = style.size.micro, width = SIDE - 3, shrink = 0, wrap = false } }
    for c = skip + 1, count do
      local level = row.cells[c]
      local cell = { width = CELL, height = CELL, radius = 2, shrink = 0,
        bg = level and (level > 0 and style.primary(HEAT[level]) or M.track()) or nil }
      if level and g.press then widgets.press(cell, function() g.press(r, c) end, nil, false) end
      cells[#cells + 1] = cell
    end
    out[#out + 1] = cells
  end
  return out
end

function M.node(chart, room)
  if chart.cards then return cards(chart.cards, room) end
  if chart.bars then return bars(chart.bars, room) end
  if chart.grid then return grid(chart.grid, room) end
  return { direction = "column", total(chart.total, room), stack(chart.stack, room) }
end

return M
