local M = {}

local style = require("bone.nodes.style")
local widgets = require("bone.nodes.widgets")

M.chrome = {
  bg = "Panel",
  border = 1,
  border_color = "PromptBorder",
  radius = 10,
  pad = 8,
  z = 20,
}

for _, name in ipairs({ "title", "note", "entry", "button", "field", "hints", "list" }) do
  M[name] = widgets[name]
end

local function card(p, extra)
  local c = M.chrome
  local node = {
    position = "absolute", left = p.x, top = p.y, width = p.w, height = p.h, z = c.z + p.z,
    bg = c.bg, border = c.border, border_color = c.border_color, radius = c.radius,
    shadow = c.shadow or style.shadow.card, overflow = "hidden", block_input = true,
  }
  if style.plain then
    node.radius = 0
    node.shadow = nil
    node.border = 0
  end
  for k, v in pairs(extra) do node[k] = v end
  return node
end

local function lines_window(p, cell)
  local size = bone.o.font_size or 14
  local node = card(p, { direction = "column" })
  for _, spans in ipairs(p.lines) do
    local row = {}
    for i, s in ipairs(spans) do
      row[i] = { text = s.text, hl = s.hl, bg = s.hl ~= "Normal" and s.hl or nil }
    end
    node[#node + 1] = {
      height = cell.h, line_height = cell.h, font = "mono", size = size, wrap = false,
      spans = #row > 0 and row or { " " },
    }
  end
  return node
end

local CONTENT_W, CONTENT_H = 680, 540

local function node_window(p)
  local c = M.chrome
  local inner_w, inner_h
  if p.bounds then
    inner_w = math.max(0, math.min(p.w - 2 * c.pad, math.max(CONTENT_W, p.want_w or 0)))
    inner_h = math.max(0, math.min(p.h - 2 * c.pad, math.max(CONTENT_H, p.want_h or 0)))
  else
    inner_w = p.w - 2 * c.pad
    inner_h = p.h - 2 * c.pad
  end
  style.dialog.inner, style.dialog.close = inner_w, nil
  local ok, content = pcall(p.node, { width = inner_w, height = inner_h })
  style.dialog.inner, style.dialog.close = nil, nil
  if not ok then
    content = { text = tostring(content), hl = "ErrorMsg", selectable = true }
  end
  local place = content and content.place
  if place then
    content.place = nil
    local page = {
      position = "absolute", left = p.x, top = p.y, width = p.w, height = p.h, z = c.z + p.z,
      direction = "column", block_input = true, on_click = place.close, on_secondary = place.close,
    }
    if place.full then
      page.bg = not place.clear and "Normal" or nil
      page[1] = content
      return page, true, true
    end
    local anchor = place.above and bone.gui.rect(place.above)
    if anchor then
      place.left, place.top = anchor.x - p.x + (place.shift or 0), nil
      place.bottom = p.y + p.h - anchor.y + 6
    end
    local wide = math.min(place.width, p.w - 16)
    local left = place.left and math.max(8, math.min(place.left, p.w - wide - 8)) or math.floor((p.w - wide) / 2)
    local box = card({ x = left, w = wide, z = 0 }, { direction = "column", padding = place.pad or 6, content })
    box.z, box.top, box.bottom = nil, place.top, place.bottom
    box.radius = not style.plain and 10 or 0
    box.max_height = math.min(place.height or p.h, math.max(120, p.h - (place.top or place.bottom or 0) - 16))
    if place.rows then
      local fixed = place.rows.fixed + 2 * (place.pad or 6) + 2 * c.border
      local rows = math.floor((box.max_height - fixed) / place.rows.height)
      if rows >= 1 then box.max_height = fixed + rows * place.rows.height end
    end
    box.on_click = function() end
    page[1] = box
    return page, not place.dim
  end
  local inner = content and { grow = 1, direction = "column", content } or nil
  local screen = bone.gui.window_info()
  local full = p.x == 0 and p.y == 0 and screen and p.w >= screen.width - 1 and p.h >= screen.height - 1
  if p.bounds or full then
    if full then
      inner_w = math.min(inner_w, math.max(320, p.w - 64), 980)
      inner_h = math.min(inner_h, math.max(240, p.h - 80), 720)
    end
    local want_w = content and tonumber(content.max_width) or inner_w
    local want_h = content and tonumber(content.max_height) or inner_h
    local card_w = math.min(p.w, math.min(inner_w, want_w) + 2 * c.pad)
    local card_h = math.min(p.h, math.min(inner_h, want_h) + 2 * c.pad)
    local box = card({ x = 0, y = 0, w = card_w, h = card_h, z = 0 },
      { direction = "column", padding = c.pad, inner })
    box.position, box.left, box.top, box.z = nil, nil, nil, nil
    if content and content.fit then
      box.height = nil
      box.width = card_w
      box.max_width = card_w
      box.max_height = card_h
    end
    return {
      position = "absolute", left = p.x, top = p.y, width = p.w, height = p.h, z = c.z + p.z,
      direction = "column", justify = "center", align = "center", box,
    }
  end
  local box = card(p, { direction = "column", padding = c.pad, inner })
  if not (content and content.fit) then return box end
  box.position, box.left, box.top, box.width, box.height, box.z = nil, nil, nil, nil, nil, nil
  box.max_height = p.h
  return {
    position = "absolute", left = p.x, top = p.y, width = p.w, height = p.h, z = c.z + p.z,
    direction = "column", justify = "center", box,
  }
end

function M.menu(spec)
  local selected = spec.selected or 1
  local id, armed
  local function items()
    return type(spec.items) == "function" and spec.items() or spec.items
  end
  local function draw()
    local list = items()
    local rows = { widgets.dialog_head(spec.title, { close = function() bone.ui.close(id) end }) }
    if spec.note then rows[#rows + 1] = M.note(spec.note, { 0, 6 }) end
    local at
    for i, it in ipairs(list) do
      local heading = {
        direction = "row", justify = "between", align = "center",
        { text = it.label, size = style.size.body, bold = i == selected, hl = "Normal" },
        it.badge and widgets.pill(it.badge) or nil,
        spec.delete and armed == i and widgets.delete_button(spec.hints, function()
          armed = nil
          spec.delete(i)
          selected = math.max(1, math.min(selected, #items()))
          bone.ui.update(id, {})
        end) or nil,
      }
      local row = M.entry(i == selected, {
        heading,
        it.detail and { text = it.detail, size = style.size.small, hl = "Dim", margin = { 2, 0, 0, 0 } } or nil,
      }, function() spec.choose(i) end)
      row.on_secondary = spec.delete and function() armed = i bone.ui.update(id, {}) end or nil
      rows[#rows + 1] = row
      if i == selected then at = #rows end
    end
    if #list == 0 then rows[#rows + 1] = M.note(spec.empty or "Nothing here.", { 4, 0 }) end
    local view = M.list("menu:" .. id, rows, at,
      { fit = true, estimate = 44, footer = spec.hints and M.hints(spec.hints) or nil })
    view.max_width = 640
    return view
  end
  id = bone.ui.popup({
    node = draw,
    on_key = function(k)
      local n = #items()
      if k == "esc" or k == "q" then bone.ui.close(id)
      elseif n == 0 then return false
      elseif k == "up" or k == "k" then selected = (selected - 2) % n + 1 bone.ui.update(id, {})
      elseif k == "down" or k == "j" then selected = selected % n + 1 bone.ui.update(id, {})
      elseif k == "enter" then spec.choose(selected)
      elseif k == "delete" and spec.delete then
        spec.delete(selected)
        selected = math.max(1, math.min(selected, #items()))
        bone.ui.update(id, {})
      else return false end
      return true
    end,
  })
  return id
end

function M.nodes()
  local out = {}
  local placed = bone.gui.popups()
  local dimmed = false
  local function add(node, id, still)
    node.id, node.transition = "win:" .. id, not (still or style.plain) and style.appear(8) or nil
    out[#out + 1] = node
  end
  for _, p in ipairs(placed) do
    local node, clear, still
    if p.node then node, clear, still = node_window(p)
    elseif #p.lines > 0 then node = lines_window(p, placed.cell) end
    if node then
      if not clear and not dimmed and not style.plain then
        dimmed = true
        add({ position = "absolute", left = 0, top = 0, right = 0, bottom = 0,
          z = M.chrome.z + p.z - 1, bg = style.scrim.dialog }, "scrim")
      end
      add(node, p.id, still)
    end
  end
  return out
end

return M
