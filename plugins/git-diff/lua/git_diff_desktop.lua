local model = require("git_diff")
local paint = require("git_diff_paint")

local M = {}

local LINE, HEAD, GAP, BLANK, NARROW = 20, 34, 26, 14, 640
local STATUS = { new = "new", deleted = "deleted", renamed = "moved", conflict = "conflict" }

local function list_id(v) return "git-diff:list " .. v.id end

local function height_of(row)
  return row.kind == "file" and HEAD or row.kind == "gap" and GAP or row.kind == "blank" and BLANK or LINE
end

local function visible(v)
  local info = bone.gui.scroll_info(list_id(v))
  if not info or #v.rows == 0 then return 1, #v.rows end
  local total = 0
  for _, row in ipairs(v.rows) do total = total + height_of(row) end
  local scale = math.max(1, (info.max + info.viewport) / total)
  local at, from = 0, nil
  for i, row in ipairs(v.rows) do
    at = at + height_of(row) * scale
    if not from and at > info.offset then from = i end
    if at >= info.offset + info.viewport then return from, i end
  end
  return from or #v.rows, #v.rows
end

function M.follow(s)
  local v = s.view
  local stop = v.stops[v.at]
  if not stop or v.want then return end
  local from, to = visible(v)
  if stop.last >= from and stop.first <= to then return end
  if from > 1 and to == #v.rows then
    v.at = #v.stops
    return
  end
  for i, other in ipairs(v.stops) do
    v.at = i
    if other.last >= from then break end
  end
end

local function follow_soon(s, v)
  if s.following then return end
  s.following = true
  bone.defer(60, function()
    s.following = nil
    if s.view ~= v or v.keep_at then return end
    local before = v.at
    v.seen = visible(v)
    M.follow(s)
    if v.at ~= before then M.redraw() end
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

local function item(s, v, i)
  local row, stop = v.rows[i], v.stops[v.at]
  if not row then return { height = 0 } end
  local current = stop and i >= stop.first and i <= stop.last
  follow_soon(s, v)
  if row.kind == "file" then return file_node(s, row, current) end
  if row.kind == "line" then return code_node(s, row, current) end
  if row.kind == "blank" then return { height = BLANK } end
  local text = row.text
  if row.kind == "gap" then
    text = "⋯  " .. row.count .. (row.count == 1 and " unchanged line" or " unchanged lines") .. (row.context ~= "" and "   " .. row.context or "")
  end
  return { direction = "row", align = "center", height = height_of(row), padding = { 0, 16 },
    { text = text, size = 11, hl = "Dim", wrap = false, text_overflow = "ellipsis", grow = 1, width = 0 } }
end

local function word(text, hl, more)
  local node = { text = text, size = 12, hl = hl, wrap = false, shrink = 0 }
  for key, value in pairs(more or {}) do node[key] = value end
  return node
end

local function flexible(text, hl, more)
  local node = word(text, hl, { text_overflow = "ellipsis", grow = 1, shrink = 1, width = 0, tooltip = text })
  for key, value in pairs(more or {}) do node[key] = value end
  return node
end

local function entry(s, v, i, width)
  local it, now = v.items[i], os.time()
  if not it then return { height = 0 } end
  if it.head then return { direction = "row", align = "end", height = 34, padding = { 6, 14 }, flexible(it.head, "Dim", { size = 11 }) } end
  local row = { direction = "row", align = "center", gap = 10, height = 34, padding = { 0, 14 }, cursor = "pointer", focusable = false,
    bg = i == v.at and "Selection" or nil, hover = { bg = "Selection" }, on_click = function()
      v.at = i
      s.act.open(it)
    end }
  if it.kind == "commit" then
    row[1], row[2] = word(it.short, "Accent", { font = "mono" }), flexible(it.subject, "Normal", { size = 13 })
    if width >= 560 then row[3] = word(it.author, "Dim") end
  elseif it.kind == "since" then
    row[1] = flexible(s.together(it), "Normal", { size = 13, bold = true })
  else
    row[1] = word(it.name, "Normal", { size = 13, bold = it.current })
    if it.current then row[2] = word("you are here", "Accent") end
    row[#row + 1] = flexible(it.subject, "Dim")
    if (it.ahead or 0) > 0 then row[#row + 1] = word(it.ahead .. " ahead", "Success") end
    if (it.behind or 0) > 0 then row[#row + 1] = word(it.behind .. " behind", "Dim") end
  end
  if it.at then row[#row + 1] = word(model.age(it.at, now), "Dim") end
  row[#row + 1] = word("›", "Dim")
  return row
end

local function scroll_to(id, at, how)
  if bone.gui.scroll_item(id, at, how) then return true end
  bone.gui.invalidate(30)
end

local function tree(s, v, width)
  local id = "git-diff:tree " .. v.id
  local rows, stop = model.tree(v.files, v.closed), v.stops[v.at]
  local at = model.tree_at(rows, v.side == "tree" and v.pick or stop.file.path) or 1
  if v.tree_seen ~= at then v.tree_want, v.tree_seen = true, at end
  if v.tree_want and scroll_to(id, at, "nearest") then v.tree_want = nil end
  return { id = id, width = width, grow = not width and 1 or nil, shrink = 0, list = { count = #rows, estimate = 26, key = id, item = function(i)
    local row = rows[i]
    local node = { direction = "row", align = "center", gap = 6, height = 26, padding = { 0, 8, 0, 10 + row.depth * 14 }, cursor = "pointer",
      focusable = false, bg = i == at and "Selection" or nil, hover = { bg = "Selection" }, on_click = function()
        if row.dir then s.act.dir(row.dir) else s.act.open_file(row.file) end
      end,
      word(row.dir and (row.closed and "▸" or "▾") or "", "Dim", { size = 11, width = 10 }),
      flexible(row.name .. (row.dir and "/" or ""), row.dir and "Dim" or "Normal", { tooltip = row.file and row.file.path or row.dir }) }
    if row.closed then
      node[#node + 1] = word(row.count .. (row.count == 1 and " file" or " files"), "Dim")
    elseif row.file then
      if s.reviewed(row.file) then node[#node + 1] = word("✓", "Success") end
      node[#node + 1] = counts(row.file.added, row.file.deleted)
    end
    if i == at and v.side == "tree" then node[#node + 1] = mark() end
    return node
  end } }
end

local function help(s)
  local out = { id = "git-diff:help", overflow = "scroll", grow = 1, direction = "column", gap = 8, padding = { 14, 16 } }
  for _, key in ipairs(s.keys) do
    out[#out + 1] = { direction = "row", gap = 12, shrink = 0, word(key[1], "Accent", { font = "mono", width = 84 }),
      { text = key[2], size = 13, hl = "Normal", grow = 1, width = 0 } }
  end
  return out
end

local function toolbar(s, v)
  local act = s.act
  local row = { direction = "row", align = "center", gap = 6, height = 36, padding = { 0, 12 }, shrink = 0 }
  local function add(node) row[#row + 1] = node end
  if v.listed then
    add(button("Find", "Find by name (/)", act.find))
    add(button("Ask", "Put this in the prompt (a)", act.ask))
    return row
  end
  local shown = s.narrow and v.side == "tree" or not s.narrow and not s.tree_hidden
  add(button(shown and "Hide files" or "Show files", "Show or hide the file tree (f)", act.tree))
  add(button(s.any_open() and "Collapse all" or "Expand all", "Collapse or expand every file (c)", act.fold_all))
  add(button("Find file", "Find a file by name (/)", act.find))
  add(button("Ask", "Put this change in the prompt (a)", act.ask))
  add({ grow = 1 })
  add(word(s.counter(v), "Dim"))
  add(button("↑", "The change before (p)", function() act.step(-1) end))
  add(button("↓", "The next change (n)", function() act.step(1) end))
  return row
end

local function context(s, v, widgets)
  local row = { direction = "row", align = "center", gap = 10, height = 38, padding = { 0, 12 }, shrink = 0 }
  if v.tab == 1 then
    local names = {}
    for i in ipairs(s.scopes) do names[i] = s.scope_label(i) end
    row[1] = widgets.segmented(names, s.scope, s.act.scope, { align_self = "center", shrink = 0 })
    row[2] = { grow = 1 }
  else
    if v.parent then row[1] = button("‹ Back", "Back to the list (esc)", s.act.back) end
    row[#row + 1] = flexible(s.title(v), "Normal", { size = 13, bold = true })
  end
  if #v.files > 0 then
    local done = 0
    for _, file in ipairs(v.files) do if s.reviewed(file) then done = done + 1 end end
    row[#row + 1] = word(done > 0 and done .. "/" .. #v.files .. " reviewed" or #v.files .. (#v.files == 1 and " file" or " files"), "Dim")
    row[#row + 1] = counts(v.added, v.deleted)
  end
  return row
end

local function diff(s, v)
  local id, stop = list_id(v), v.stops[v.at]
  if s.drawn ~= v then v.keep_at = v.keep_at or v.seen end
  if v.want then
    if scroll_to(id, v.want == "top" and stop.file.row or stop.first, v.want == "top" and "top" or "center") then v.want, v.keep_at = nil, nil end
  elseif v.keep_at and scroll_to(id, math.min(v.keep_at, #v.rows), "top") then
    v.keep_at = nil
  end
  return { id = id, grow = 1, width = 0, list = { count = #v.rows, estimate = LINE, key = id .. tostring(s.cwd), item = function(i) return item(s, v, i) end } }
end

function M.node(s, ctx)
  paint.sync()
  local widgets, v, width = require("bone.nodes.widgets"), s.view, ctx and ctx.width or 800
  s.narrow = width < NARROW
  local root = { direction = "column", grow = 1, bg = "Normal",
    { direction = "row", align = "center", gap = 8, height = 44, padding = { 0, 12 }, shrink = 0,
      widgets.segmented(s.tabs, v.tab, s.act.tab, { align_self = "center", shrink = 0 }),
      flexible(s.branch and "on " .. s.branch or "", "Dim", { text_align = "right" }),
      button("?", "Every key (?)", s.act.help, s.help),
      widgets.icon_button("close", "Close (q)", s.act.close) },
    context(s, v, widgets) }
  local empty = v.listed and #v.items == 0 or not v.listed and #v.stops == 0
  if s.help then
    root[#root + 1] = help(s)
  elseif empty then
    root[#root + 1] = { text = v.message or "", size = 13, hl = v.failed and "ErrorMsg" or "Dim", padding = { 16, 16 } }
  else
    root[#root + 1] = toolbar(s, v)
    if v.notice then root[#root + 1] = { text = v.notice, size = 12, hl = "WarningMsg", padding = { 6, 16 }, shrink = 0 } end
    if v.listed then
      local id = list_id(v)
      if (v.want or s.drawn ~= v) and scroll_to(id, v.at, "nearest") then v.want = nil end
      root[#root + 1] = { id = id, grow = 1, list = { count = #v.items, estimate = 34, key = id .. tostring(s.cwd),
        item = function(i) return entry(s, v, i, width) end } }
    elseif s.narrow and v.side == "tree" then
      root[#root + 1] = tree(s, v)
    elseif s.narrow or s.tree_hidden then
      root[#root + 1] = { direction = "row", grow = 1, height = 0, diff(s, v) }
    else
      root[#root + 1] = { direction = "row", grow = 1, height = 0, tree(s, v, math.max(190, math.min(300, math.floor(width * 0.28)))),
        { width = 1, border = 1, border_color = "WinSeparator", shrink = 0 }, diff(s, v) }
    end
  end
  s.drawn = v
  return root
end

function M.scroll(s, how, by)
  local v = s.view
  local id = list_id(v)
  v.want = nil
  if how == "top" or how == "end" then return bone.gui.scroll(id, how) end
  local info = bone.gui.scroll_info(id)
  if info then
    local step = how == "page" and math.max(LINE, info.viewport - 3 * LINE) or LINE * 2
    bone.gui.scroll(id, math.max(0, math.min(info.max, info.offset + by * step)))
  end
end

function M.top(s) return (visible(s.view)) end

function M.keep(s, top, before)
  if top ~= before then s.view.keep_at = top end
end

function M.redraw() bone.gui.invalidate() end

return M
