local M = bone.builtin("bone.nodes.widgets")
local style = require("bone.nodes.style")
local extend = M.extend

function M.button(label, click, primary, on, o)
  local fill = primary and style.primary() or "Selection"
  local ink = primary and style.on_primary() or nil
  return style.finish(M.press(extend({
    text = label, size = style.size.body, medium = true, hl = "Normal",
    color = ink, bg = fill, radius = style.radius.lg, padding = { 7, 14 },
    border = 1, border_color = on and (primary and "PromptBorder" or "Muted") or "transparent",
    transition = style.motion.slow, hover = { opacity = 0.85 },
  }, o), click, nil, false))
end

function M.switch(on, click)
  local fill = on and style.primary() or style.alpha("Dim", "60", "fg", "Selection")
  local knob = on and style.on_primary() or style.alpha("Normal", "b8", "fg", "Normal")
  local node = style.finish({
    width = 32, height = 18, radius = 9, padding = 2, shrink = 0, bg = fill,
    direction = "row", justify = on and "end" or "start", align = "center",
    transition = style.motion.slow,
    { width = 14, height = 14, radius = 7, bg = knob },
  })
  if click then M.press(node, click, nil, false) end
  return node
end

function M.stepper(value, down, up)
  local function key(glyph, click)
    local node = { width = 28, height = 28, direction = "row", justify = "center", align = "center",
      opacity = click and 1 or 0.3, { text = glyph, size = style.size.body, hl = "Dim" } }
    return M.press(node, click or function() end, nil, click and true or false)
  end
  return style.finish({
    direction = "row", align = "center", height = 30, shrink = 0, bg = "InputBackground",
    border = 1, border_color = "PromptBorder", radius = style.radius.sm, overflow = "hidden",
    key("−", down),
    { min_width = 54, height = 28, padding = { 0, 8 }, direction = "row", justify = "center", align = "center",
      border = { 0, 1, 0, 1 }, border_color = "PromptBorder",
      { text = value, size = style.size.body, hl = "Normal", wrap = false } },
    key("+", up),
  })
end

function M.slider(id, part, change, done)
  local width, knob = 150, 14
  part = math.max(0, math.min(1, part))
  local function at(x)
    change(math.max(0, math.min(1, (x - knob / 2) / (width - knob))))
  end
  local x = part * (width - knob)
  return {
    id = id, width = width, height = 18, shrink = 0, cursor = "pointer", on_click = function() end,
    on_press = function(pos) at(pos.x) end,
    on_drag = function(pos)
      local r = bone.gui.rect(id)
      if r then at(pos.x - r.x) end
    end,
    on_release = done,
    { position = "absolute", left = 0, top = 7, width = width, height = 4, radius = 2, bg = style.alpha("Dim", "60", "fg", "Selection") },
    { position = "absolute", left = 0, top = 7, width = x + knob / 2, height = 4, radius = 2, bg = style.primary() },
    { position = "absolute", left = x, top = 2, width = knob, height = knob, radius = knob / 2, bg = "#ffffff",
      border = 1, border_color = style.alpha("Normal", "40", "fg", "Normal") },
  }
end

function M.dropdown(text, click, o)
  return M.press(extend({
    direction = "row", align = "center", gap = 8, height = 30, padding = { 0, 8, 0, 11 }, shrink = 0,
    bg = "InputBackground", border = 1, border_color = "PromptBorder", radius = style.radius.sm,
    { text = text, size = style.size.body, hl = "Normal", wrap = false },
    require("bone.nodes.icons").node("chevron_down", { size = 13, hl = "Dim" }),
  }, o), click)
end

function M.row_line()
  return style.alpha("PromptBorder", "c0", "fg", "WinSeparator")
end

function M.setting(o)
  local node = {
    id = o.id, direction = "row", align = "center", gap = 14, min_height = o.desc and 55 or 46, padding = { 8, 10 },
    border = { 1, 0, o.last and 1 or 0, 0 }, border_color = M.row_line(), bg = o.on and style.hover() or nil,
    o.icon and require("bone.nodes.icons").node(o.icon, { size = 18, hl = "Dim" }) or o.mark or nil,
    {
      direction = "column", grow = 1, width = 0,
      { text = o.title, size = style.size.body + 1, medium = true, hl = o.danger and "ErrorMsg" or "Normal",
        wrap = false, text_overflow = "ellipsis" },
      o.desc and { text = o.desc, size = style.size.body, hl = o.desc_hl or "Dim", wrap = false, text_overflow = "ellipsis" } or nil,
    },
  }
  for _, c in ipairs(o.controls or {}) do node[#node + 1] = c end
  if o.go then node[#node + 1] = require("bone.nodes.icons").node("chevron_right", { size = 14, hl = "Dim" }) end
  return o.click and M.press(node, o.click) or style.finish(node)
end

function M.nav(o)
  local muted = (bone.hl.get("Muted") or {}).fg and "Muted" or "Dim"
  return M.press({
    id = o.id, direction = "row", align = "center", gap = 11, height = 32, shrink = 0, padding = { 0, 10 },
    radius = style.radius.sm, bg = o.on and "PanelSelected" or nil,
    require("bone.nodes.icons").node(o.icon, { size = 16, hl = o.on and "Primary" or "Dim" }),
    { text = o.label, size = style.size.body + 1, hl = o.on and "Normal" or muted, grow = 1, width = 0,
      wrap = false, text_overflow = "ellipsis" },
    o.right,
  }, o.click, nil, not o.on)
end

local list = M.list
function M.list(id, items, selected, opts)
  local node = list(id, items, selected, opts)
  local at = node
  while at and not at.list do at = at[1] end
  if at and opts then at.scrollbar = opts.scrollbar end
  return node
end

return M
