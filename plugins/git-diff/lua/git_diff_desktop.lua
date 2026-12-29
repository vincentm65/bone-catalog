local paint = require("git_diff_paint")

local M = {}

local LIST = "git-diff:list"
local LINE, HEAD, GAP, BLANK = 20, 34, 26, 14
local STATUS = { new = "new", deleted = "deleted", renamed = "moved", conflict = "conflict" }

local function height_of(row)
  return row.kind == "file" and HEAD or row.kind == "gap" and GAP or row.kind == "blank" and BLANK or LINE
end

local function visible(s)
  local info = bone.gui.scroll_info(LIST)
  if not info or #s.rows == 0 then return 1, #s.rows end
  local total = 0
  for _, row in ipairs(s.rows) do total = total + height_of(row) end
  local scale = math.max(1, (info.max + info.viewport) / total)
  local at, from = 0, nil
  for i, row in ipairs(s.rows) do
    at = at + height_of(row) * scale
    if not from and at > info.offset then from = i end
    if at >= info.offset + info.viewport then return from, i end
  end
  return from or #s.rows, #s.rows
end

function M.follow(s)
  local stop = s.stops[s.at]
  if not stop or s.want then return end
  local from, to = visible(s)
  if stop.last >= from and stop.first <= to then return end
  for i, other in ipairs(s.stops) do
    s.at = i
    if other.last >= from then break end
  end
end

local function follow_soon(s)
  if s.following then return end
  s.following = true
  bone.defer(60, function()
    s.following = nil
    local before = s.at
    M.follow(s)
    if s.at ~= before then M.redraw() end
  end)
end

local function button(label, tip, click, on)
  return { text = label, size = 12, hl = on and "Success" or "Normal", wrap = false, shrink = 0, padding = { 4, 9 }, radius = 6,
    bg = "Selection", tooltip = tip, role = "button", focusable = false, cursor = "pointer", hover = { opacity = 0.8 },
    on_click = function()
      click()
      return true
    end }
end

local function path_node(path, size)
  local dir, name = path:match("^(.*/)([^/]*)$")
  return { spans = { { text = dir or "", hl = "Dim" }, { text = name or path, hl = "Normal", bold = true } }, size = size,
    wrap = false, text_overflow = "ellipsis", grow = 1, width = 0, tooltip = path }
end

local function counts(added, deleted)
  return { direction = "row", gap = 6, shrink = 0,
    added > 0 and { text = "+" .. added, size = 12, hl = "Success", wrap = false } or nil,
    deleted > 0 and { text = "−" .. deleted, size = 12, hl = "ErrorMsg", wrap = false } or nil }
end

local function mark()
  return { position = "absolute", left = 0, top = 0, bottom = 0, width = 3, bg = paint.accent() }
end

local function file_node(s, row, current)
  local file, seen = row.file, s.reviewed(row.file)
  return { direction = "row", align = "center", gap = 8, height = HEAD, padding = { 0, 12 }, bg = "InputBackground",
    cursor = "pointer", focusable = false, on_click = function() s.act.fold(file) end,
    { text = row.folded and "▸" or "▾", size = 11, hl = "Dim", width = 12, shrink = 0 },
    path_node(file.path, 13),
    STATUS[file.status] and { text = STATUS[file.status], size = 11, hl = "Dim", wrap = false, shrink = 0 } or nil,
    counts(file.added, file.deleted),
    button(seen and "✓ Reviewed" or "Mark reviewed", "Fold this file and go to the next (v)",
      function() s.act.review(file) end, seen),
    current and mark() or nil }
end

local function code_node(s, row, current)
  local sign = row.sign
  local band = paint.bands[sign]
  local spans = {}
  for _, span in ipairs(paint.spans(row)) do
    local bg, last = span[3] and paint.word_color(sign) or nil, spans[#spans]
    if bg and last and last.bg then
      last.text, last.hl = last.text .. span[1], "Normal"
    else
      spans[#spans + 1] = { text = span[1], hl = span[2], bg = bg }
    end
  end
  if row.bare_end then spans[#spans + 1] = { text = "  no newline at end", hl = "Dim" } end
  if #spans == 0 then spans[1] = { text = " " } end
  return { direction = "row", align = "start", min_height = LINE, bg = paint.band_color(sign), padding = { 0, 12, 0, 8 }, gap = 8,
    focusable = false, on_click = row.stop and function() s.act.pick(row.stop) end or nil,
    { text = tostring(row.new or row.old or ""), font = "mono", size = 11, line_height = LINE, hl = "Dim",
      width = 8 * math.max(3, row.file.digits) + 6, text_align = "right", shrink = 0 },
    { text = sign, font = "mono", size = 12.5, line_height = LINE, hl = band or "Dim", width = 9, shrink = 0 },
    { spans = spans, font = "mono", size = 12.5, line_height = LINE, hl = "Normal", grow = 1, width = 0 },
    current and mark() or nil }
end

local function item(s, i)
  local row, stop = s.rows[i], s.stops[s.at]
  local current = stop and i >= stop.first and i <= stop.last
  follow_soon(s)
  if row.kind == "file" then return file_node(s, row, current) end
  if row.kind == "line" then return code_node(s, row, current) end
  if row.kind == "blank" then return { height = BLANK } end
  local text = row.text
  if row.kind == "gap" then
    text = "⋯  " .. row.count .. (row.count == 1 and " line" or " lines") .. (row.context ~= "" and "   " .. row.context or "")
  end
  return { direction = "row", align = "center", height = height_of(row), padding = { 0, 16 },
    { text = text, size = 11, hl = "Dim", wrap = false, text_overflow = "ellipsis", grow = 1, width = 0 } }
end

function M.node(s)
  paint.sync()
  local widgets = require("bone.nodes.widgets")
  local done = 0
  for _, file in ipairs(s.files) do if s.reviewed(file) then done = done + 1 end end
  local summary = #s.files .. (#s.files == 1 and " file" or " files") .. (done > 0 and " · " .. done .. " reviewed" or "")
  local top = { direction = "row", align = "center", gap = 10, height = 44, padding = { 0, 12 }, shrink = 0,
    widgets.segmented(s.scopes, s.scope, s.act.scope, { align_self = "center", shrink = 0 }),
    { text = s.where or "", size = 12, hl = "Normal", wrap = false, text_overflow = "ellipsis", text_align = "right",
      grow = 1, width = 0, tooltip = s.where },
    #s.files > 0 and { text = summary, size = 12, hl = "Dim", wrap = false, text_overflow = "ellipsis" } or nil,
    counts(s.added, s.deleted),
    widgets.icon_button("close", "Close (q)", s.act.close) }
  local root = { direction = "column", grow = 1, bg = "Normal", top }
  local stop = s.stops[s.at]
  if not stop then
    root[#root + 1] = { text = s.message or "", size = 13, hl = s.failed and "ErrorMsg" or "Dim", padding = { 16, 16 } }
    return root
  end
  root[#root + 1] = { direction = "row", align = "center", gap = 6, height = 36, padding = { 0, 12 }, shrink = 0,
    button("↑", "The change before (p)", function() s.act.step(-1) end),
    button("↓", "The next change (n)", function() s.act.step(1) end),
    { text = s.at .. " of " .. #s.stops, size = 12, hl = "Dim", wrap = false, shrink = 0, padding = { 0, 6 } },
    path_node(stop.file.path, 12),
    button("Files", "Go to a file (f)", s.act.files),
    button("Ask", "Put this change in the prompt (a)", s.act.ask) }
  if s.notice then root[#root + 1] = { text = s.notice, size = 12, hl = "WarningMsg", padding = { 6, 16 }, shrink = 0 } end
  if s.want then
    if bone.gui.scroll_item(LIST, stop.first, "center") then s.want = nil else bone.gui.invalidate(30) end
  elseif s.keep_at then
    if bone.gui.scroll_item(LIST, s.keep_at, "top") then s.keep_at = nil end
  end
  root[#root + 1] = { id = LIST, grow = 1,
    list = { count = #s.rows, estimate = LINE, key = LIST .. s.scope .. tostring(s.cwd), item = function(i) return item(s, i) end } }
  return root
end

function M.scroll(s, how, by)
  s.want = nil
  if how == "top" or how == "end" then return bone.gui.scroll(LIST, how) end
  local info = bone.gui.scroll_info(LIST)
  if info then
    local step = how == "page" and math.max(LINE, info.viewport - 3 * LINE) or LINE * 2
    bone.gui.scroll(LIST, math.max(0, math.min(info.max, info.offset + by * step)))
  end
end

function M.top(s) return (visible(s)) end

function M.keep(s, top, before)
  if top ~= before then s.keep_at = top end
end

function M.redraw() bone.gui.invalidate() end

return M
