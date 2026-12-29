local model = require("git_diff")

local M = { version = 0 }

local CHUNK = 300
local BANDS = { ["+"] = "DiffAdd", ["-"] = "DiffDelete" }
local known, made, bands = nil, {}, {}

M.bands = BANDS

local function look(name)
  local out, seen = {}, 0
  while name and seen < 8 do
    local group = bone.hl.get(name) or {}
    for _, key in ipairs({ "fg", "bg", "bold", "italic" }) do
      if out[key] == nil then out[key] = group[key] end
    end
    name, seen = group.link, seen + 1
  end
  return out
end

local function rgb(color)
  local r, g, b = tostring(color or ""):match("^#(%x%x)(%x%x)(%x%x)")
  if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end
end

local function mix(under, over, share)
  local a, b = rgb(under), rgb(over)
  if not a or not b then return nil end
  local out = {}
  for i = 1, 3 do out[i] = math.floor(a[i] + (b[i] - a[i]) * share + 0.5) end
  return string.format("#%02x%02x%02x", out[1], out[2], out[3])
end

function M.sync()
  local add, del = look("DiffAdd"), look("DiffDelete")
  local normal, dim, bar, tab = look("Normal").fg, look("Dim").fg, look("InputBackground").bg, look("Selection").bg
  local now = table.concat({ tostring(add.fg), tostring(add.bg), tostring(del.fg), tostring(del.bg),
    tostring(normal), tostring(dim), tostring(bar), tostring(tab), tostring(M.accent()), tostring(look("MdCodeKeyword").fg) }, " ")
  if now == known then return end
  known, made, M.version = now, {}, M.version + 1
  bands = {
    ["+"] = { bg = mix(add.bg, add.fg, 0.12) or add.bg, word = mix(add.bg, add.fg, 0.36) },
    ["-"] = { bg = mix(del.bg, del.fg, 0.12) or del.bg, word = mix(del.bg, del.fg, 0.36) },
  }
  bone.hl.set("GitDiffBar", { fg = normal, bg = bar, bold = true })
  bone.hl.set("GitDiffButton", { fg = normal, bg = bar })
  bone.hl.set("GitDiffTab", { fg = normal, bg = tab, bold = true })
  bone.hl.set("GitDiffTabDim", { fg = dim, bg = tab })
  bone.hl.set("GitDiffBarAccent", { fg = M.accent(), bg = bar, bold = true })
  bone.hl.set("GitDiffTitle", { fg = normal, bold = true })
  bone.hl.set("GitDiffFolder", { fg = M.accent() })
  bone.hl.set("GitDiffRule", { fg = mix(bar, dim, 0.45) or dim })
  bone.hl.set("GitDiffBarRule", { fg = mix(bar, dim, 0.45) or dim, bg = bar })
  bone.hl.set("GitDiffBarDim", { fg = dim, bg = bar })
  bone.hl.set("GitDiffBarAdd", { fg = add.fg, bg = bar })
  bone.hl.set("GitDiffBarDelete", { fg = del.fg, bg = bar })
end

function M.accent()
  return look("Accent").fg or look("Normal").fg
end

function M.band_color(sign)
  return (bands[sign] or {}).bg
end

function M.word_color(sign)
  return (bands[sign] or {}).word
end

function M.group(base, sign, changed)
  local band = bands[sign]
  if not band then return base end
  local name = "GitDiff" .. (sign == "+" and "Add" or "Delete") .. (changed and "Word" or "") .. base:gsub("%W", "")
  if not made[name] then
    local from = look(base)
    bone.hl.set(name, { fg = from.fg, bg = changed and band.word or band.bg, bold = from.bold, italic = from.italic,
      underline = changed and not band.word or nil })
    made[name] = true
  end
  return name
end

local function highlight(lines, language)
  local fence = "```"
  for _, line in ipairs(lines) do
    if line:find("^%s*```") then fence = "~~~" end
  end
  local source = fence .. language .. "\n" .. table.concat(lines, "\n") .. "\n" .. fence
  local ok, out = pcall(bone.ui.markdown, source, 100000, "")
  return ok and #out == #lines and out or nil
end

local function spans_of(drawn, text)
  local out, joined, lead = {}, {}, true
  for _, span in ipairs(drawn or {}) do
    local part, group = span[1] or "", span[2] or "Normal"
    if lead and (part == "" or group == "ToolGutter") then
      lead = group ~= "ToolGutter"
    elseif part ~= "" then
      out[#out + 1] = { part, group == "MdCodeBlock" and "Normal" or group }
      joined[#joined + 1] = part
    end
  end
  return table.concat(joined) == text and out or { { text, "Normal" } }
end

local function color(hunk, at, language)
  local chunk = math.floor((at - 1) / CHUNK)
  hunk.colored = hunk.colored or {}
  if hunk.colored[chunk] then return end
  hunk.colored[chunk] = true
  for _, skip in ipairs({ "+", "-" }) do
    local rows, lines = {}, {}
    for i = chunk * CHUNK + 1, math.min(#hunk.lines, (chunk + 1) * CHUNK) do
      local row = hunk.lines[i]
      if row.sign ~= skip then rows[#rows + 1], lines[#lines + 1] = row, row.text end
    end
    local drawn = #lines > 0 and highlight(lines, language)
    for i, row in ipairs(rows) do row.spans = spans_of(drawn and drawn[i], row.text) end
  end
end

function M.spans(row)
  local name = row.file.path:match("[^/]+$") or row.file.path
  color(row.hunk, row.at, (name:match("%.(%w+)$") or name:match("^%w+$") or "text"):lower())
  local range = row.pair and model.changed(row.text, row.pair.text)
  local out, at = {}, 1
  local function push(text, group, changed)
    if text ~= "" then out[#out + 1] = { text, group, changed } end
  end
  for _, span in ipairs(row.spans or { { row.text, "Normal" } }) do
    local text, group = span[1], span[2]
    if range and range[2] >= range[1] then
      local from = math.max(0, math.min(#text, range[1] - at))
      local to = math.max(from, math.min(#text, range[2] - at + 1))
      push(text:sub(1, from), group, false)
      push(text:sub(from + 1, to), group == "MdCodeComment" and "Normal" or group, true)
      push(text:sub(to + 1), group, false)
    else
      push(text, group, false)
    end
    at = at + #text
  end
  return out
end

return M
