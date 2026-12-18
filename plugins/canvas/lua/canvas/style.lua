local M = {}

M.CELL_W = 8
M.CELL_H = 18

M.TONES = {
  normal = "Normal", dim = "Dim", accent = "Accent", success = "Success",
  warning = "WarningMsg", error = "ErrorMsg",
  series1 = "CanvasSeries1", series2 = "CanvasSeries2", series3 = "CanvasSeries3",
  series4 = "CanvasSeries4", series5 = "CanvasSeries5", series6 = "CanvasSeries6",
}

for i, link in ipairs({ "Accent", "Success", "WarningMsg", "ErrorMsg", "ToolPath", "MdLink" }) do
  bone.hl.set("CanvasSeries" .. i, { link = link, default = true })
end

function M.group(tone)
  if type(tone) ~= "string" or tone == "" then return nil end
  if tone:sub(1, 1) == "#" then return tone end
  return M.TONES[tone] or tone
end

function M.box(v)
  local function n(x)
    x = tonumber(x) or 0
    return x < 0 and 0 or x
  end
  if type(v) == "number" or type(v) == "string" then return { n(v), n(v), n(v), n(v) } end
  if type(v) ~= "table" then return { 0, 0, 0, 0 } end
  if v[2] == nil then return { n(v[1]), n(v[1]), n(v[1]), n(v[1]) } end
  if v[3] == nil then return { n(v[1]), n(v[2]), n(v[1]), n(v[2]) } end
  if v[4] == nil then return { n(v[1]), n(v[2]), n(v[3]), n(v[2]) } end
  return { n(v[1]), n(v[2]), n(v[3]), n(v[4]) }
end

function M.num(v, unit)
  if type(v) ~= "number" then return "" end
  local a = math.abs(v)
  local s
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

return M
