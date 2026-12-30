local M = {}

M.size = {
  micro = 11,
  small = 12,
  caption = 13,
  body = 13,
  text = 15,
  lead = 15,
  title = 20,
  display = 26,
}

M.radius = {
  sm = 6,
  md = 8,
  lg = 8,
  xl = 14,
  round = 20,
}

M.space = { xs = 2, sm = 4, md = 8, lg = 12, xl = 16 }

M.inset = 10

local shadows = {}
M.shadow = setmetatable({}, { __index = function()
  local dark = M.dark()
  local s = shadows[dark]
  if not s then
    s = { blur = 48, dy = 18, color = dark and "#000000b3" or "#00000024" }
    shadows[dark] = s
  end
  return s
end })

M.dialog = { width = 680, height = 540 }

function M.as_dialog(node)
  node.max_width, node.max_height = M.dialog.width, M.dialog.height
  return node
end

M.scrim = { dialog = "#0000009e", image = "#000000d8" }

M.motion = { fast = 50, base = 70, slow = 100 }

function M.appear(dy, dx)
  local from = (dy or dx) and { dx = dx or 0, dy = dy or 0 } or true
  return { duration = M.motion.slow, easing = "ease-out", enter = from }
end

local function rgb(color)
  local r, g, b = tostring(color or ""):match("^#(%x%x)(%x%x)(%x%x)$")
  if not r then return nil end
  return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

function M.dark()
  local r, g, b = rgb((bone.hl.get("Normal") or {}).bg)
  if not r then return true end
  return (0.299 * r + 0.587 * g + 0.114 * b) < 128
end

function M.hover()
  return M.dark() and "#ffffff0a" or "#0000000a"
end

function M.alpha(name, aa, field, fallback)
  local g = bone.hl.get(name) or {}
  local c = g[field or "fg"]
  if rgb(c) then return c .. aa end
  return fallback
end

bone.hl.set("Primary", { link = "Accent", default = true })
bone.hl.set("PanelSelected", { link = "Selection", default = true })

function M.primary(aa)
  return M.alpha("Primary", aa or "ff", "fg", "#4c8dff" .. (aa or "ff"))
end

function M.on_primary()
  local r, g, b = rgb((bone.hl.get("Primary") or {}).fg)
  return r and (0.299 * r + 0.587 * g + 0.114 * b) > 186 and "#000000" or "#ffffff"
end

function M.solid()
  local r, g, b = rgb((bone.hl.get("Primary") or {}).fg)
  if not r or M.on_primary() == "#000000" then return M.primary() end
  local function linear(c)
    c = c / 255
    return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
  end
  while 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) > 0.18 do
    r, g, b = r * 0.97, g * 0.97, b * 0.97
  end
  return ("#%02x%02x%02x"):format(math.floor(r), math.floor(g), math.floor(b))
end

function M.solid_hover()
  local r, g, b = rgb(M.solid():sub(1, 7))
  return ("#%02x%02x%02x"):format(math.floor(r * 0.86), math.floor(g * 0.86), math.floor(b * 0.86))
end

function M.pad(vertical, horizontal)
  return { vertical, horizontal, vertical, horizontal }
end

function M.margin(above, below)
  return { above or 0, 0, below or 0, 0 }
end

M.plain = false

local keep_bg = { Normal = true, Selection = true, TextSelection = true }

function M.finish(node)
  if type(node) ~= "table" or not M.plain then return node end
  node.radius, node.shadow, node.text_shadow, node.transition, node.margin = nil, nil, nil, nil, nil
  if node.id ~= "prompt" and not (node.id or ""):match("^prompt:") then
    node.border, node.border_color = nil, nil
  end
  local floating = node.position == "absolute" and (node.z or 0) > 0
  if not floating and not keep_bg[node.bg] then node.bg = nil end
  return node
end

return M
