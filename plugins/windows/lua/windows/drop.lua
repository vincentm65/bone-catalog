-- Shared drop geometry, in the frontend's units (cells or pixels).
local M = {}

local LABEL = { left = "Split left", right = "Split right", up = "Split above", down = "Split below" }

-- The center adds a tab; the nearest edge in the outer quarter splits, unless
-- either half would be smaller than min. The rect is the landing preview;
-- gap is the separator between panes side by side (default: none).
function M.zone(id, r, x, y, min, gap)
  gap = gap or 0
  if not r or r.width < 1 or r.height < 1 then return end
  local fx, fy = (x - r.x) / r.width, (y - r.y) / r.height
  if fx < 0 or fy < 0 or fx >= 1 or fy >= 1 then return end
  local side, dist
  for _, s in ipairs({ { "up", fy }, { "right", 1 - fx }, { "down", 1 - fy }, { "left", fx } }) do
    if s[2] <= 0.25 and (not dist or s[2] < dist) then side, dist = s[1], s[2] end
  end
  local along = (side == "left" or side == "right") and r.width - gap or r.height
  if math.floor(along / 2) < min then side = nil end
  local rect = { x = r.x, y = r.y, width = r.width, height = r.height }
  if side == "left" or side == "right" then
    rect.width = math.floor((r.width - gap) / 2)
    if side == "right" then rect.x = r.x + r.width - rect.width end
  elseif side then
    rect.height = math.floor(r.height / 2)
    if side == "down" then rect.y = r.y + r.height - rect.height end
  end
  return { id = id, side = side, rect = rect, label = LABEL[side] or "Add as a tab here" }
end

return M
