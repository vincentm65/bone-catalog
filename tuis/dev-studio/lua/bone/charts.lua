local M = {}

local width, truncate = bone.text.width, bone.text.truncate
local BLOCKS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local HEAT = { 0.3, 0.5, 0.75, 1 }

function M.hl(color)
  if color:sub(1, 1) ~= "#" then return color end
  local name = "ConfigColor" .. color:sub(2)
  if (bone.hl.get(name) or {}).fg ~= color then bone.hl.set(name, { fg = color }) end
  return name
end

local function rgb(color)
  local r, g, b = tostring(color or ""):match("^#(%x%x)(%x%x)(%x%x)$")
  if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end
end

local function tone(part)
  local to = rgb((bone.hl.get("Primary") or {}).fg)
  if part == 1 or not to then return part > 0.6 and "Primary" or "Dim" end
  local from = rgb((bone.hl.get("Normal") or {}).bg) or { 0, 0, 0 }
  local c = {}
  for i = 1, 3 do c[i] = math.floor(from[i] + (to[i] - from[i]) * part + 0.5) end
  return M.hl(("#%02x%02x%02x"):format(c[1], c[2], c[3]))
end

local function pad(text, w)
  text = width(text) > w and truncate(text, w) or text
  return text .. (" "):rep(w - width(text))
end

local function cards(list, w)
  local each = math.floor((w - 2) / #list)
  local lines = { {}, {}, {} }
  for i, line in ipairs(lines) do
    line[1] = { "  ", "Normal" }
    for _, card in ipairs(list) do
      line[#line + 1] = { pad(({ card.label, card.value, card.note or "" })[i], each), i == 2 and "MdBold" or "Dim" }
    end
  end
  return lines
end

local function bars(list, w)
  local tall, max = 6, 0
  local step = math.max(1, math.min(12, math.floor((w - 2) / math.max(1, #list))))
  local first = math.max(1, #list - math.floor((w - 2) / step) + 1)
  local fat = step > 2 and step - 1 or step
  for i = first, #list do max = math.max(max, list[i].value) end
  local out, muted = {}, tone(0.55)
  for row = tall, 1, -1 do
    local line = { { "  ", "Normal" } }
    for i = first, #list do
      local b = list[i]
      local units = b.value > 0 and math.max(1, math.floor(b.value / max * tall * 8 + 0.5)) or 0
      local fill = math.max(0, math.min(8, units - (row - 1) * 8))
      line[#line + 1] = { (fill > 0 and BLOCKS[fill] or " "):rep(fat) .. (" "):rep(step - fat), b.current and "Primary" or muted }
    end
    out[#out + 1] = line
  end
  local labels, used = "  ", 2
  for i = first, #list do
    local at = 2 + (i - first) * step
    if at >= used and at + width(list[i].label) <= w then
      labels = labels .. (" "):rep(at - width(labels)) .. list[i].label
      used = width(labels) + 1
    end
  end
  out[#out + 1] = { { labels, "Dim" } }
  return out
end

local function stack(parts, w)
  local line, used, sum = { { "  ", "Normal" } }, 0, 0
  for _, p in ipairs(parts) do
    sum = sum + p.part
    local to = math.min(w - 3, math.floor(sum * (w - 3) + 0.5))
    if to > used then line[#line + 1] = { ("█"):rep(to - used), M.hl(p.color) } end
    used = math.max(used, to)
  end
  line[#line + 1] = { ("░"):rep(w - 3 - used), "PopupBorder" }
  return line
end

local function grid(g, w)
  local count = #g.rows[1].cells
  local skip = count - math.min(count, math.floor((w - 6) / 2))
  local axis = "      "
  for c = skip + 1, count do
    local at = 6 + (c - skip - 1) * 2
    if g.axis[c] and at >= width(axis) then axis = axis .. (" "):rep(at - width(axis)) .. g.axis[c] end
  end
  local out = { { { truncate(axis, w), "Dim" } } }
  for _, row in ipairs(g.rows) do
    local line = { { "  " .. pad(row.label, 4), "Dim" } }
    for c = skip + 1, count do
      local level = row.cells[c]
      line[#line + 1] = level and { "■ ", level > 0 and tone(HEAT[level]) or "PopupBorder" } or { "  ", "Normal" }
    end
    out[#out + 1] = line
  end
  return out
end

function M.lines(chart, w)
  if chart.cards then return cards(chart.cards, w) end
  if chart.bars then return bars(chart.bars, w) end
  if chart.grid then return grid(chart.grid, w) end
  local t = chart.total
  return { { { "  " .. t.value, "MdBold" }, { " " .. t.text, t.bad and "WarningMsg" or "Dim" } }, stack(chart.stack, w) }
end

return M
