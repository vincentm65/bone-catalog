local paint = require("git_diff_paint")

local M = {}

local HINTS = { "n/p change", "[/] file", "v reviewed", "a ask", "enter fold", "f files", "s scope", "w wide", "q close" }
local STATUS = { new = "new", deleted = "deleted", renamed = "moved", conflict = "conflict" }

local width_of = bone.text.width

local function spread(left, right, width, group)
  local used = 0
  for _, side in ipairs({ left, right }) do
    for _, span in ipairs(side) do used = used + width_of(span[1]) end
  end
  local out = {}
  for _, span in ipairs(left) do out[#out + 1] = span end
  out[#out + 1] = { string.rep(" ", math.max(0, width - used)), group }
  for _, span in ipairs(right) do out[#out + 1] = span end
  return bone.text.clip(out, width)
end

local function shorten(path, room)
  local over = width_of(path) - room
  if over <= 0 then return path end
  while path ~= "" and width_of(path) > room - 1 do
    path = path:gsub("^[%z\1-\127\194-\244][\128-\191]*", "", 1)
  end
  return "…" .. path
end

local function file_line(s, file, folded, width)
  local right = {}
  if STATUS[file.status] then right[#right + 1] = { STATUS[file.status] .. "  ", "GitDiffBarDim" } end
  if file.added > 0 then right[#right + 1] = { "+" .. file.added .. " ", "GitDiffBarAdd" } end
  if file.deleted > 0 then right[#right + 1] = { "−" .. file.deleted .. " ", "GitDiffBarDelete" } end
  if s.reviewed(file) then right[#right + 1] = { "✓ ", "GitDiffBarAdd" } end
  local used = 4
  for _, span in ipairs(right) do used = used + width_of(span[1]) end
  local path = shorten(file.path:gsub("%c", " "), math.max(6, width - used))
  local dir, name = path:match("^(.*/)([^/]*)$")
  return spread({ { " ", "GitDiffBar" }, { folded and "▸ " or "▾ ", "GitDiffBarDim" },
    { dir or "", "GitDiffBarDim" }, { name or path, "GitDiffBar" } }, right, width, "GitDiffBar")
end

local function code_lines(row, width)
  local digits, sign = row.file.digits, row.sign
  local quiet, band = paint.group("Dim", sign), paint.bands[sign]
  local gutter = digits + 4
  local spans = {}
  for _, span in ipairs(paint.spans(row)) do
    spans[#spans + 1] = { span[1], paint.group(span[2], sign, span[3]) }
  end
  if row.bare_end then spans[#spans + 1] = { "  no newline at end", quiet } end
  local wrapped = bone.text.wrap(spans, math.max(8, width - gutter), { pad = band and paint.group("Normal", sign) })
  if #wrapped == 0 then wrapped[1] = { { string.rep(" ", math.max(0, width - gutter)), paint.group("Normal", sign) } } end
  local out = {}
  for i, part in ipairs(wrapped) do
    local number = i == 1 and tostring(row.new or row.old or "") or ""
    local line = { { " ", quiet }, { string.rep(" ", digits - #number) .. number .. " ", quiet },
      { (i == 1 and sign or " ") .. " ", band and paint.group(band, sign) or quiet },
      copy = { skip = gutter, lead = "", join = i > 1 and (part.copy and part.copy.join or "") or nil } }
    for _, span in ipairs(part) do line[#line + 1] = span end
    out[i] = line
  end
  return out
end

local function lines_of(s, i, width)
  local key = width .. ":" .. paint.version
  if not s.lines or s.lines.key ~= key then s.lines = { key = key } end
  if s.lines[i] then return s.lines[i] end
  local row, out = s.rows[i], nil
  if row.kind == "file" then
    out = { file_line(s, row.file, row.folded, width) }
  elseif row.kind == "line" then
    out = code_lines(row, width)
  elseif row.kind == "gap" then
    out = { bone.text.clip({ { " ", "Dim" }, { string.rep(" ", row.file.digits + 1) .. "⋯ " .. row.count
      .. (row.count == 1 and " line" or " lines") .. (row.context ~= "" and "  " .. row.context or ""), "Dim" } }, width) }
  elseif row.kind == "note" then
    out = { { { " ", "Dim" }, { "  " .. row.text, "Dim" } } }
  else
    out = { { { " ", "Normal" } } }
  end
  s.lines[i] = out
  return out
end

local function marked(line, on, row)
  if not on then return line end
  local out = { copy = line.copy }
  for i, span in ipairs(line) do out[i] = span end
  out[1] = { "▌", row.kind == "file" and "GitDiffBar" or paint.group("Accent", row.sign) }
  return out
end

local function head(s, width)
  local left, at = {}, 1
  s.tabs = {}
  for i, name in ipairs(s.scopes) do
    local label = " " .. name .. " "
    left[#left + 1] = { label, i == s.scope and "GitDiffBar" or "Dim" }
    s.tabs[i] = { at, at + width_of(label) - 1 }
    at = at + width_of(label)
  end
  local done = 0
  for _, file in ipairs(s.files) do if s.reviewed(file) then done = done + 1 end end
  local right = {}
  if #s.files > 0 then
    local count = done > 0 and (done .. "/" .. #s.files .. " reviewed ") or (#s.files .. (#s.files == 1 and " file " or " files "))
    if width >= at + width_of(count) + 14 then right[1] = { count, "Dim" } end
    right[#right + 1] = { "+" .. s.added .. " ", "Success" }
    right[#right + 1] = { "−" .. s.deleted .. " ", "ErrorMsg" }
  end
  local room = width - at - 2
  for _, span in ipairs(right) do room = room - width_of(span[1]) end
  s.where_below = s.where and width_of(s.where) > room
  if s.where and not s.where_below then table.insert(right, 1, { s.where .. "  ", "Normal" }) end
  return spread(left, right, width, "Normal")
end

local function foot(s, width)
  local text = #s.stops > 0 and (" " .. s.at .. " of " .. #s.stops) or " "
  if s.where_below and not s.notice then
    text = text .. (text ~= " " and " · " or "") .. shorten(s.where, math.max(8, math.floor(width / 2)))
  end
  local out = { { text, "Normal" } }
  local used = width_of(text)
  local hints = s.notice and { s.notice } or #s.stops > 0 and HINTS or { "r refresh", "s scope", "q close" }
  for _, hint in ipairs(hints) do
    local part = (used > 1 and " · " or "") .. hint
    if used + width_of(part) > width and not s.notice then break end
    out[#out + 1] = { part, s.notice and "WarningMsg" or "Dim" }
    used = used + width_of(part)
  end
  return bone.text.clip(out, width)
end

local function place(s, width, room)
  local rows = s.rows
  local function height(i) return #lines_of(s, i, width) end
  local function back(from, limit, stay)
    local top, used = from, 0
    while top > 1 and not (stay and rows[top].kind == "file") do
      used = used + height(top - 1)
      if used > limit then break end
      top = top - 1
    end
    return top
  end
  local stop = s.stops[s.at]
  if s.want and stop then
    local seen = s.shown
    if not seen or seen.width ~= width or seen.top ~= s.top or stop.first < seen.from or stop.last > seen.to then
      s.top = back(stop.first, math.floor(room / 4), true)
    end
  end
  local last = back(#rows, room - 1 - height(#rows))
  s.top = math.max(1, math.min(s.top, last))
  local sticky = rows[s.top].kind ~= "file"
  local used, to = sticky and 1 or 0, s.top - 1
  while rows[to + 1] and used + height(to + 1) <= room do
    to = to + 1
    used = used + height(to)
  end
  s.shown = { from = s.top, to = to, top = s.top, width = width }
  if not s.want and s.scrolled and stop and (stop.last < s.top or stop.first > to) then
    for i, other in ipairs(s.stops) do
      s.at = i
      if other.last >= s.top then break end
    end
  end
  s.want, s.scrolled = nil, nil
  return sticky
end

function M.render(s, ctx)
  paint.sync()
  local width, height = math.max(12, ctx.width), math.max(3, ctx.height)
  local out = { head(s, width) }
  s.map, s.page = { { tabs = true } }, math.max(1, height - 4)
  if #s.rows == 0 then
    out[2] = ""
    for _, line in ipairs(bone.text.wrap({ { s.message or "", s.failed and "ErrorMsg" or "Dim" } }, width - 2, { first = " " })) do
      if #out < height - 1 then out[#out + 1] = line end
    end
  else
    local sticky = place(s, width, height - 2)
    local stop = s.stops[s.at]
    if sticky then
      local file = s.rows[s.top].file
      out[2], s.map[2] = file_line(s, file, false, width), { row = file.row }
    end
    for i = s.top, #s.rows do
      for _, line in ipairs(lines_of(s, i, width)) do
        if #out >= height - 1 then break end
        out[#out + 1] = marked(line, stop and i >= stop.first and i <= stop.last, s.rows[i])
        s.map[#out] = { row = i }
      end
      if #out >= height - 1 then break end
    end
  end
  while #out < height - 1 do out[#out + 1] = "" end
  out[height] = foot(s, width)
  return out
end

function M.scroll(s, how, by)
  if how == "top" then s.top = 1
  elseif how == "end" then s.top = #s.rows
  else s.top = math.max(1, s.top + by * (how == "page" and s.page or 1)) end
  s.scrolled, s.want = true, nil
end

function M.top(s) return s.top end

function M.keep(s, top) s.top = top end

function M.redraw() bone.ui.refresh_in(0) end

function M.press(s, ev, info)
  local spot = s.map and s.map[tonumber(ev.panel_line) or 0]
  if not spot then return nil end
  if spot.tabs then
    local col = ev.x and info.col and ev.x - info.col + 1 or ev.col or 0
    for i, tab in ipairs(s.tabs) do
      if col >= tab[1] and col <= tab[2] then return "scope", i end
    end
    return nil
  end
  return "row", spot.row
end

return M
