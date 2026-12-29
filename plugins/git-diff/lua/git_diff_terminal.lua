local model = require("git_diff")
local paint = require("git_diff_paint")

local M = {}

local HEAD, NARROW = 4, 80
local STATUS = { new = { "new", "GitDiffBarAdd" }, deleted = { "deleted", "GitDiffBarDelete" }, renamed = { "moved", "GitDiffBarDim" },
  conflict = { "conflict", "GitDiffBarDelete" } }
local ON = { Normal = "GitDiffBar", Dim = "GitDiffBarDim", Accent = "GitDiffBarAccent", Success = "GitDiffBarAdd",
  ErrorMsg = "GitDiffBarDelete", GitDiffTitle = "GitDiffBar", GitDiffFolder = "GitDiffBarAccent", GitDiffRule = "GitDiffBarRule" }
local MARKS = { new = { "+", "Success" }, deleted = { "−", "ErrorMsg" }, renamed = { "→", "Accent" }, conflict = { "!", "ErrorMsg" },
  changed = { "•", "Dim" } }

local width_of = bone.text.width

local function spot(s, line, from, to, run, text)
  s.spots[line] = s.spots[line] or {}
  table.insert(s.spots[line], { from = from, to = to, run = run, text = text })
end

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
  if folded and file.large and not s.reviewed(file) then right[1] = { "large, enter to open  ", "GitDiffBarDim" } end
  if STATUS[file.status] then right[#right + 1] = { STATUS[file.status][1] .. "  ", STATUS[file.status][2] } end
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

local function lines_of(s, v, i, width)
  local key = width .. ":" .. paint.version
  if not v.lines or v.lines.key ~= key then v.lines = { key = key } end
  if v.lines[i] then return v.lines[i] end
  local row, out = v.rows[i], nil
  if row.kind == "file" then
    out = { file_line(s, row.file, row.folded, width) }
  elseif row.kind == "line" then
    out = code_lines(row, width)
  elseif row.kind == "gap" then
    local text = " " .. row.count .. (row.count == 1 and " unchanged line " or " unchanged lines ") .. (row.context ~= "" and " " .. row.context .. " " or "")
    local lead = row.file.digits + 1
    out = { bone.text.clip({ { " ", "Dim" }, { string.rep("─", lead), "GitDiffRule" }, { text, "Dim" },
      { string.rep("─", math.max(0, width - lead - 2 - width_of(text))), "GitDiffRule" } }, width) }
  elseif row.kind == "note" then
    out = { { { " ", "Dim" }, { "  " .. row.text, "Dim" } } }
  else
    out = { { { " ", "Normal" } } }
  end
  v.lines[i] = out
  return out
end

local function marked(line, on, row)
  if not on then return line end
  local out = { copy = line.copy }
  for i, span in ipairs(line) do out[i] = span end
  out[1] = { "▌", row.kind == "file" and "GitDiffBar" or paint.group("Accent", row.sign) }
  return out
end

local function wide(items)
  local n = 0
  for _, item in ipairs(items) do for _, span in ipairs(item) do n = n + width_of(span[1]) end end
  return n
end

local function bar(s, line, left, right, width, keep_left)
  while wide(left) + wide(right) > width do
    if #right > 0 and (keep_left or #left < 2) then table.remove(right, 1)
    elseif #left > 1 then table.remove(left)
    else break end
  end
  local out, at = {}, 1
  local function put(items)
    for _, item in ipairs(items) do
      local from = at
      for _, span in ipairs(item) do out[#out + 1], at = span, at + width_of(span[1]) end
      if item.run then spot(s, line, from, at - 1, item.run) end
    end
  end
  local gap = math.max(0, width - wide(left) - wide(right))
  put(left)
  out[#out + 1], at = { string.rep(" ", gap), "Normal" }, at + gap
  put(right)
  return bone.text.clip(out, width)
end

local function button(key, label, run)
  return { run = run, { " ", "Normal" }, { " " .. key, "GitDiffBarAccent" }, { " " .. label .. " ", "GitDiffButton" } }
end

local function tabs(s, width)
  local left = {}
  for i, name in ipairs(s.tabs) do
    local on = i == s.view.tab
    left[i] = { run = function() s.act.tab(i) end, { " ", "Normal" }, { " " .. i .. " ", on and "GitDiffTabDim" or "Dim" },
      { name .. " ", on and "GitDiffTab" or "Dim" } }
  end
  return bar(s, 1, left, { { { s.branch and "on " .. shorten(s.branch, 30) .. " " or "", "Dim" } },
    button("?", "Help", s.act.help), { run = s.act.close, { " ", "Normal" }, { " ✕ ", "GitDiffButton" }, { " ", "Normal" } } }, width, true)
end

local function context(s, v, width)
  local left, right = {}, {}
  if #v.files > 0 then
    local done = 0
    for _, file in ipairs(v.files) do if s.reviewed(file) then done = done + 1 end end
    right[1] = { { done > 0 and (done .. "/" .. #v.files .. " reviewed ") or #v.files .. (#v.files == 1 and " file " or " files "), "Dim" } }
    right[2] = { { "+" .. v.added .. " ", "Success" }, { "−" .. v.deleted .. " ", "ErrorMsg" } }
    if done > 0 then
      local filled = math.max(1, math.floor(10 * done / #v.files + 0.5))
      table.insert(right, 1, { { string.rep("━", filled), "Success" }, { string.rep("━", 10 - filled) .. " ", "GitDiffRule" } })
    end
  end
  if v.tab == 1 then
    left[1] = { { "  s", "Accent" } }
    for i in ipairs(s.scopes) do
      local on = i == s.scope
      left[i + 1] = { run = function() s.act.scope(i) end, { on and "  ● " or "  ○ ", on and "Accent" or "Dim" }, { s.scope_label(i), on and "Normal" or "Dim" } }
    end
    return bar(s, 2, left, right, width, true)
  end
  if v.parent then left[1] = { run = s.act.back, { " ", "Normal" }, { " ‹", "GitDiffBarAccent" }, { " Back ", "GitDiffButton" } } end
  local title = bone.text.clip({ { " " .. s.title(v), "GitDiffTitle" } }, math.max(8, width - wide(left) - wide(right) - 1))
  left[#left + 1] = title
  return bar(s, 2, left, right, width, true)
end

local function tools(s, v, width)
  local act, left, right = s.act, {}, {}
  if v.listed and #v.items > 0 then
    left = { button("enter", "Open", act.enter), button("/", "Find", act.find), button("a", "Ask", act.ask), button("w", s.wide and "Narrow" or "Wide", act.wide) }
    right = { { { s.counter(v) .. " ", "Dim" } } }
  elseif #v.stops > 0 then
    local file = v.stops[v.at].file
    left = { button("c", s.any_open() and "Collapse all" or "Expand all", act.fold_all),
      button("f", s.tree_width > 0 and "Hide files" or "Show files", act.tree),
      button("v", s.reviewed(file) and "Unmark reviewed" or "Mark reviewed", function() act.review(file) end),
      button("a", "Ask", act.ask), button("/", "Find file", act.find), button("w", s.wide and "Narrow" or "Wide", act.wide) }
    local seen = v.shown
    local place = not seen and "" or seen.from == 1 and seen.to == #v.rows and "" or seen.to == #v.rows and " · 100%"
      or " · " .. math.floor((seen.from - 1) * 100 / #v.rows) .. "%"
    right = { { { s.counter(v) .. place .. " ", "Dim" } } }
  else
    left = { button("r", "Read again", act.refresh) }
  end
  return bar(s, 3, left, right, width)
end

local function rule(s, width)
  local at = s.tree_width
  if at == 0 or at >= width then return { { string.rep("─", width), "GitDiffRule" } } end
  return { { string.rep("─", at) .. "┬" .. string.rep("─", width - at - 1), "GitDiffRule" } }
end

local function foot(s, v, width, focused)
  if not focused then return bone.text.clip({ { " Typing goes to the prompt · ctrl+d to come back", "Accent" } }, width) end
  if v.notice then return bone.text.clip({ { " " .. v.notice, "WarningMsg" } }, width) end
  local back = v.parent and "esc back" or "esc to the prompt"
  local hints = s.help and { "esc close help" }
    or v.listed and { "↑↓ move", "enter open", back, "q close" }
    or #v.stops == 0 and { "1/2/3 switch page", back, "q close" }
    or v.side == "tree" and { "↑↓ pick a file", "enter open", "←→ close/open folder", "esc to the diff" }
    or { "↑↓ scroll", "n/p change", back, "]/[ file", "tab to the files", "enter collapse", "q close" }
  local text = ""
  for i, hint in ipairs(hints) do
    local more = (i > 1 and " · " or " ") .. hint
    if width_of(text .. more) > width then break end
    text = text .. more
  end
  return { { text, "Dim" } }
end

local function entry(left, right, width, on, strong)
  local used = 1
  for _, span in ipairs(right) do used = used + width_of(span[1]) end
  local first, last = { { on and strong and "▌" or " ", on and "GitDiffBarAccent" or "Normal" } }, {}
  for _, span in ipairs(bone.text.clip(left, math.max(4, width - used))) do
    first[#first + 1] = { span[1], on and ON[span[2]] or span[2] }
  end
  for _, span in ipairs(right) do last[#last + 1] = { span[1], on and ON[span[2]] or span[2] } end
  return spread(first, last, width, on and "GitDiffBar" or "Normal")
end

local function window(top, count, room, at)
  if at then top = math.max(at - room + 1, math.min(top, at == 2 and 1 or at)) end
  return math.max(1, math.min(top, count - room + 1))
end

local function fill(text, room, before)
  local gap = string.rep(" ", math.max(0, room - width_of(text)))
  return before and gap .. text or text .. gap
end

local function columns(v, width)
  local author, name, ahead, behind = 0, 0, 0, 0
  for _, item in ipairs(v.items) do
    author, name = math.max(author, width_of(item.author or "")), math.max(name, width_of(item.name or ""))
    if (item.ahead or 0) > 0 then ahead = math.max(ahead, #("  " .. item.ahead .. " ahead")) end
    if (item.behind or 0) > 0 then behind = math.max(behind, #("  " .. item.behind .. " behind")) end
  end
  return { author = math.min(author, 20), name = math.min(name, math.floor(width * 0.4)), ahead = ahead, behind = behind }
end

local function listing(s, v, width, room)
  local out, now, cols = {}, os.time(), columns(v, width)
  v.top = window(v.top, #v.items, room, v.want and v.at)
  v.want = nil
  for i = v.top, math.min(#v.items, v.top + room - 1) do
    local item, left, right = v.items[i], nil, {}
    if item.head then
      out[#out + 1] = bone.text.clip({ { " " .. item.head .. " ", "Dim" },
        { string.rep("─", math.max(0, width - width_of(item.head) - 3)), "GitDiffRule" } }, width)
    else
      if item.kind == "commit" then
        left = { item.own and { " ● ", "Success" } or { " ○ ", "Dim" }, { item.short .. "  ", "Dim" }, { item.subject, "Normal" } }
        if width >= 70 then right[1] = { "  " .. fill(shorten(item.author, cols.author), cols.author), "Dim" } end
      elseif item.kind == "since" then
        left = { { " ≡ ", "Accent" }, { (s.together(item):gsub("^≡ ", "")), "GitDiffTitle" } }
      else
        local name = shorten(item.name, cols.name)
        left = { item.current and { " ● ", "Success" } or { " ○ ", "Dim" }, { name, item.current and "GitDiffTitle" or "Normal" },
          { string.rep(" ", cols.name - width_of(name)), "Normal" }, { item.current and "  you are here" or "", "Success" },
          { width >= 90 and "  " .. item.subject or "", "Dim" } }
        if cols.ahead > 0 then right[1] = { fill((item.ahead or 0) > 0 and item.ahead .. " ahead" or "", cols.ahead, true), "Success" } end
        if cols.behind > 0 then right[#right + 1] = { fill((item.behind or 0) > 0 and item.behind .. " behind" or "", cols.behind, true), "Dim" } end
      end
      if item.at then right[#right + 1] = { "  " .. fill(model.age(item.at, now), 8, true) .. " ", "Dim" } end
      out[#out + 1] = entry(left, right, width, i == v.at, true)
      spot(s, HEAD + #out, 1, width, function()
        v.at = i
        s.act.open(item)
      end)
    end
  end
  return out
end

local function tree(s, v, width, room)
  local out, stop = {}, v.stops[v.at]
  local rows = model.tree(v.files, v.closed)
  local at = model.tree_at(rows, v.side == "tree" and v.pick or stop.file.path) or 1
  if v.tree_seen ~= at then v.tree_want, v.tree_seen = true, at end
  v.tree_top = window(v.tree_top, #rows, room, v.tree_want and at)
  v.tree_want = nil
  for i = v.tree_top, math.min(#rows, v.tree_top + room - 1) do
    local row, right = rows[i], {}
    local mark = row.dir and { row.closed and "▸" or "▾", "Dim" } or MARKS[row.file.status]
    local left = { { string.rep("│ ", row.depth), "GitDiffRule" }, { mark[1] .. " ", mark[2] },
      { row.name:gsub("%c", " ") .. (row.dir and "/" or ""), row.dir and "GitDiffFolder" or s.reviewed(row.file) and "Dim" or "Normal" } }
    if row.closed then
      right[1] = { " " .. row.count .. (row.count == 1 and " file " or " files "), "Dim" }
    elseif row.file then
      local file, counts = row.file, {}
      if width >= 60 and STATUS[file.status] then counts[1] = { "  " .. STATUS[file.status][1], "Dim" } end
      if file.added > 0 then counts[#counts + 1] = { " +" .. file.added, "Success" } end
      if file.deleted > 0 then counts[#counts + 1] = { " −" .. file.deleted, "ErrorMsg" } end
      if wide({ left, counts }) + 4 <= width then right = counts end
      right[#right + 1] = { s.reviewed(file) and " ✓ " or " ", "Success" }
    end
    out[#out + 1] = entry(left, right, width, i == at, v.side == "tree")
    spot(s, HEAD + #out, 1, width, function()
      if row.dir then s.act.dir(row.dir) else s.act.open_file(row.file) end
    end)
  end
  return out
end

local function place(s, v, width, room)
  local rows = v.rows
  local function height(i) return #lines_of(s, v, i, width) end
  local function back(from, limit, stay)
    local top, used = from, 0
    while top > 1 and not (stay and rows[top].kind == "file") do
      used = used + height(top - 1)
      if used > limit then break end
      top = top - 1
    end
    return top
  end
  local stop = v.stops[v.at]
  if v.want == "top" and stop then
    v.top = stop.file.row
  elseif v.want and stop then
    local seen = v.shown
    if not seen or seen.width ~= width or seen.top ~= v.top or stop.first < seen.from or stop.last > seen.to then
      v.top = back(stop.first, math.floor(room / 4), true)
    end
  end
  local last = back(#rows, room - 1 - height(#rows))
  v.top = math.max(1, math.min(v.top, last))
  local sticky = rows[v.top].kind ~= "file"
  local used, to = sticky and 1 or 0, v.top - 1
  while rows[to + 1] and used + height(to + 1) <= room do
    to = to + 1
    used = used + height(to)
  end
  v.shown = { from = v.top, to = to, top = v.top, width = width, room = room }
  if not v.want and v.scrolled == 1 and v.top > 1 and to == #rows then
    v.at = #v.stops
  elseif not v.want and v.scrolled and stop and (stop.last < v.top or stop.first > to) then
    for i, other in ipairs(v.stops) do
      v.at = i
      if other.last >= v.top then break end
    end
  end
  v.want, v.scrolled = nil, nil
  return sticky
end

local function diff(s, v, from, width, room)
  local out = {}
  local sticky = place(s, v, width, room)
  local stop = v.stops[v.at]
  if sticky then
    local file = v.rows[v.top].file
    out[1] = file_line(s, file, false, width)
    spot(s, HEAD + 1, from, from + width, function() s.act.fold(file) end)
  end
  for i = v.top, #v.rows do
    local row = v.rows[i]
    for _, line in ipairs(lines_of(s, v, i, width)) do
      if #out >= room then return out end
      out[#out + 1] = marked(line, stop and i >= stop.first and i <= stop.last, row)
      if row.kind == "file" then
        spot(s, HEAD + #out, from, from + width, function() s.act.fold(row.file) end)
      elseif row.stop then
        spot(s, HEAD + #out, from, from + width, function() s.act.pick(row.stop) end, true)
      end
    end
  end
  return out
end

local function help(s, width)
  local out = { "" }
  for _, key in ipairs(s.keys) do
    local name = " " .. key[1] .. string.rep(" ", 10 - width_of(key[1]))
    for i, line in ipairs(bone.text.wrap({ { key[2], "Normal" } }, math.max(10, width - 13))) do
      table.insert(line, 1, { i == 1 and name or string.rep(" ", 11), "Accent" })
      out[#out + 1] = line
    end
  end
  return out
end

local function beside(left, right, width, room)
  local out = {}
  for i = 1, room do
    local side, main = left[i] or { { string.rep(" ", width), "Normal" } }, right[i] or {}
    local copy = main.copy
    local line = { copy = { skip = width + 1 + (copy and copy.skip or 0), lead = copy and copy.lead or "", join = copy and copy.join } }
    for _, span in ipairs(side) do line[#line + 1] = span end
    line[#line + 1] = { "│", "GitDiffRule" }
    for _, span in ipairs(main) do line[#line + 1] = span end
    out[i] = line
  end
  return out
end

function M.render(s, ctx)
  paint.sync()
  local v, width, height = s.view, math.max(20, ctx.width), math.max(HEAD + 3, ctx.height)
  local room, body = height - HEAD - 1, nil
  s.spots, s.page, s.narrow, s.tree_width = {}, math.max(1, room - 2), width < NARROW, 0
  if s.help then
    body = help(s, width)
  elseif v.listed and #v.items > 0 then
    body = listing(s, v, width, room)
  elseif #v.rows == 0 then
    body = { "" }
    for _, line in ipairs(bone.text.wrap({ { v.message or "", v.failed and "ErrorMsg" or "Dim" } }, width - 2, { first = " " })) do
      body[#body + 1] = line
    end
  elseif s.narrow and v.side == "tree" then
    s.tree_width = width
    body = tree(s, v, width, room)
  elseif s.narrow or s.tree_hidden then
    body = diff(s, v, 1, width, room)
  else
    s.tree_width = math.max(24, math.min(38, math.floor(width * 0.3)))
    local main = diff(s, v, s.tree_width + 2, width - s.tree_width - 1, room)
    body = beside(tree(s, v, s.tree_width, room), main, s.tree_width, room)
  end
  local out = { tabs(s, width), context(s, v, width), tools(s, v, width), rule(s, width) }
  for i = 1, room do out[HEAD + i] = body[i] or "" end
  out[height] = foot(s, v, width, ctx.focused)
  return out
end

function M.scroll(s, how, by)
  local v = s.view
  if how == "top" then v.top = 1
  elseif how == "end" then v.top = math.max(1, #v.rows)
  else v.top = math.max(1, v.top + by * (how == "page" and s.page or 1)) end
  v.scrolled, v.want = by or how == "end" and 1 or -1, nil
  if v.scrolled > 0 then v.scrolled = 1 end
end

function M.follow(s)
  local v = s.view
  if v.scrolled and v.shown then place(s, v, v.shown.width, v.shown.room) end
end

function M.wheel(s, col, by)
  local v = s.view
  if s.help then return end
  if v.listed then
    v.top = v.top + by
  elseif col <= (s.tree_width or 0) then
    v.tree_top = v.tree_top + by
  else
    M.scroll(s, "line", by)
  end
end

function M.top(s) return s.view.top end

function M.keep(s, top) s.view.top = top end

function M.redraw() bone.ui.refresh_in(0) end

function M.spot(s, line, col)
  for _, spot in ipairs(s.spots and s.spots[line] or {}) do
    if col >= spot.from and col <= spot.to then return spot end
  end
end

return M
