local model = require("git_diff")
local paint = require("git_diff_paint")

local M = {}

local LINE, HEAD, GAP, BLANK, NARROW, LABELS = 20, 42, 28, 12, 640, 520
local ROW, BRANCH_ROW, INSET = 36, 28, 8
local STATUS = { new = { "new", "Success" }, deleted = { "deleted", "ErrorMsg" }, renamed = { "moved", "Muted" },
  conflict = { "conflict", "WarningMsg" } }
local widgets, style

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

local function word(text, hl, more)
  local node = { text = text, size = style.size.small, hl = hl, wrap = false, shrink = 0 }
  for key, value in pairs(more or {}) do node[key] = value end
  return node
end

local function flexible(text, hl, more)
  local node = word(text, hl, { text_overflow = "ellipsis", grow = 1, shrink = 1, width = 0, tooltip = text })
  for key, value in pairs(more or {}) do node[key] = value end
  return node
end

local function taking(click)
  return function()
    click()
    return true
  end
end

local function icon(glyph, click, hl, size)
  return widgets.icon_button(glyph, nil, click, { box = 16, size = size or 14, hl = hl or "Dim", hover = { opacity = 1 },
    shrink = 0, focusable = false })
end

local function tool(glyph, label, tip, click)
  local run = taking(click)
  return widgets.press({ direction = "row", align = "center", gap = 6, height = 26, padding = { 0, label and 9 or 5, 0, label and 7 or 5 },
    radius = style.radius.sm, shrink = 0, tooltip = tip, role = "button", focusable = false,
    icon(glyph, run, "Muted"), label and word(label, "Muted") or nil }, run)
end

local function rule(more)
  local node = { height = 1, bg = style.alpha("PromptBorder", "", "fg", "#3a3a3a"), shrink = 0 }
  for key, value in pairs(more or {}) do node[key] = value end
  return node
end

local function path_node(path, size)
  local dir, name = path:match("^(.*/)([^/]*)$")
  return { spans = { { text = dir or "", hl = "Dim" }, { text = name or path, hl = "Normal", bold = true } }, size = size,
    wrap = false, text_overflow = "ellipsis", grow = 1, width = 0, tooltip = path }
end

local function counts(added, deleted)
  return { direction = "row", gap = 6, shrink = 0,
    added > 0 and word("+" .. added, "Success") or nil,
    deleted > 0 and word("−" .. deleted, "ErrorMsg") or nil }
end

local function meter(added, deleted)
  local total, row = added + deleted, { direction = "row", gap = 2, shrink = 0 }
  local filled = math.min(5, total)
  local green = total == 0 and 0 or math.floor(filled * added / total + 0.5)
  if added > 0 and deleted > 0 then green = math.max(1, math.min(filled - 1, green)) end
  for i = 1, 5 do
    local group = i <= green and "Success" or i <= filled and "ErrorMsg" or "PromptBorder"
    row[i] = { width = 7, height = 7, radius = 2, bg = style.alpha(group, "", "fg", "#3a3a3a") }
  end
  return row
end

local function mark()
  return { position = "absolute", left = 0, top = 0, bottom = 0, width = 3, bg = paint.accent() }
end

local function file_node(s, row, current)
  local file, seen, status = row.file, s.reviewed(row.file), STATUS[row.file.status]
  local function fold() s.act.fold(file) end
  local review = taking(function() s.act.review(file) end)
  return { height = HEAD, padding = { 3, INSET }, direction = "row",
    { direction = "row", align = "center", gap = 8, grow = 1, width = 0, padding = { 0, 6, 0, 10 }, bg = "Panel", radius = style.radius.lg,
      border = 1, border_color = current and "Dim" or "PromptBorder", cursor = "pointer", focusable = false, on_click = fold,
      icon(row.folded and "chevron_right" or "chevron_down", taking(fold), "Dim", 12),
      path_node(file.path, style.size.body),
      row.folded and file.large and not seen and not s.narrow and word("large, click to open", "Dim") or nil,
      status and widgets.pill(status[1], { hl = status[2], shrink = 0 }) or nil,
      counts(file.added, file.deleted),
      not s.narrow and meter(file.added, file.deleted) or nil,
      widgets.press({ direction = "row", align = "center", gap = 6, height = 24, padding = { 0, 8 }, radius = style.radius.sm, shrink = 0,
        tooltip = seen and "Not reviewed after all (v)" or "Fold this file and go to the next (v)", role = "button", focusable = false,
        widgets.checkbox(seen), word("Reviewed", seen and "Normal" or "Dim") }, review) } }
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
  return { direction = "row", padding = { 0, INSET },
    { direction = "row", align = "start", grow = 1, width = 0, min_height = LINE, bg = paint.band_color(sign), padding = { 0, 12, 0, 8 }, gap = 8,
      focusable = false, on_click = row.stop and function() s.act.pick(row.stop) end or nil,
      { text = tostring(row.new or row.old or ""), font = "mono", size = 11, line_height = LINE, hl = "Dim",
        width = 8 * math.max(3, row.file.digits) + 6, text_align = "right", shrink = 0 },
      { text = sign, font = "mono", size = 12.5, line_height = LINE, hl = band or "Dim", width = 9, shrink = 0 },
      { spans = spans, font = "mono", size = 12.5, line_height = LINE, hl = "Normal", grow = 1, width = 0 },
      current and mark() or nil } }
end

local function item(s, v, i)
  local row, stop = v.rows[i], v.stops[v.at]
  if not row then return { height = 0 } end
  local current = stop and i >= stop.first and i <= stop.last
  follow_soon(s, v)
  if row.kind == "file" then return file_node(s, row, current) end
  if row.kind == "line" then return code_node(s, row, current) end
  if row.kind == "blank" then return { height = BLANK } end
  local out = { direction = "row", align = "center", gap = 10, height = height_of(row), padding = { 0, INSET + 12 } }
  if row.kind ~= "gap" then
    out[1] = flexible(row.text, "Dim")
    return out
  end
  out[1] = rule({ width = 18 })
  out[2] = word(row.count .. (row.count == 1 and " unchanged line" or " unchanged lines"), "Dim", { size = style.size.micro })
  if row.context ~= "" then
    out[3] = word(row.context, "Dim", { size = style.size.micro, font = "mono", text_overflow = "ellipsis", shrink = 1 })
  end
  out[#out + 1] = rule({ grow = 1, width = 0, shrink = 1 })
  return out
end

local function entry(s, v, i, width)
  local it, now = v.items[i], os.time()
  if not it then return { height = 0 } end
  if it.head then
    return { direction = "row", align = "end", height = ROW, padding = { 6, INSET + 10 }, flexible(it.head, "Dim", { medium = true }) }
  end
  local function open()
    v.at = i
    s.act.open(it)
  end
  local row = { direction = "row", align = "center", gap = 10, grow = 1, width = 0, padding = { 0, 10 }, radius = style.radius.lg,
    focusable = false, bg = i == v.at and "Selection" or nil }
  if it.kind == "commit" then
    row[1] = widgets.pill(it.short, { font = "mono", bg = i == v.at and "Panel" or nil, shrink = 0 })
    row[2] = flexible(it.subject, "Normal", { size = style.size.body })
    if width >= 560 then row[3] = word(it.author, "Dim") end
  elseif it.kind == "since" then
    row[1] = flexible(s.together(it), "Normal", { size = style.size.body, medium = true })
  else
    row[1] = word(it.name, "Normal", { size = style.size.body, medium = it.current })
    if it.current then row[2] = widgets.pill("you are here", { hl = "Success", bg = i == v.at and "Panel" or nil, shrink = 0 }) end
    row[#row + 1] = flexible(it.subject, "Dim")
    if (it.ahead or 0) > 0 then row[#row + 1] = word(it.ahead .. " ahead", "Success") end
    if (it.behind or 0) > 0 then row[#row + 1] = word(it.behind .. " behind", "Dim") end
  end
  if it.at then row[#row + 1] = word(model.age(it.at, now), "Dim") end
  row[#row + 1] = icon("chevron_right", taking(open), "Dim", 12)
  return { direction = "row", height = ROW, padding = { 1, INSET }, widgets.press(row, open, nil, i ~= v.at) }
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
  return { id = id, width = width, grow = not width and 1 or nil, shrink = 0, list = { count = #rows, estimate = BRANCH_ROW, key = id, item = function(i)
    local row = rows[i]
    local seen = row.file and s.reviewed(row.file)
    local function open()
      if row.dir then s.act.dir(row.dir) else s.act.open_file(row.file) end
    end
    local node = { direction = "row", align = "center", gap = 5, grow = 1, width = 0, padding = { 0, 8, 0, 6 + row.depth * 14 },
      radius = style.radius.sm, focusable = false, bg = i == at and "Selection" or nil,
      border = 1, border_color = i == at and v.side == "tree" and "Muted" or "transparent",
      row.dir and icon(row.closed and "chevron_right" or "chevron_down", taking(open), "Dim", 11) or { width = 16, shrink = 0 },
      flexible(row.name, (row.dir or seen) and "Dim" or "Normal", { tooltip = row.file and row.file.path or row.dir }) }
    if row.closed then
      node[#node + 1] = word(row.count .. (row.count == 1 and " file" or " files"), "Dim")
    elseif row.file then
      node[#node + 1] = seen and icon("check", taking(open), "Success", 12) or counts(row.file.added, row.file.deleted)
    end
    return { direction = "row", height = BRANCH_ROW, padding = { 1, 6 }, widgets.press(node, open, nil, i ~= at) }
  end } }
end

local function help(s)
  local out = { id = "git-diff:help", overflow = "scroll", grow = 1, direction = "column", gap = 10, padding = { 16, 18 } }
  for _, key in ipairs(s.keys) do
    out[#out + 1] = { direction = "row", align = "start", gap = 12, shrink = 0,
      { direction = "row", width = 92, shrink = 0, widgets.pill(key[1], { font = "mono" }) },
      { text = key[2], size = style.size.body, hl = "Muted", grow = 1, width = 0 } }
  end
  return out
end

local function empty_page(v)
  return { direction = "column", grow = 1, align = "center", justify = "center", gap = 12, padding = 24,
    { width = 40, height = 40, radius = 20, bg = "Panel", border = 1, border_color = "PromptBorder", direction = "row",
      align = "center", justify = "center", icon(v.failed and "close" or "check", function() end, v.failed and "ErrorMsg" or "Success", 16) },
    { text = v.message or "", size = style.size.body, hl = v.failed and "ErrorMsg" or "Muted", text_align = "center", max_width = 420 } }
end

local function toolbar(s, v, width)
  local act, named = s.act, width >= LABELS
  local row = { direction = "row", align = "center", gap = 2, height = 36, padding = { 0, INSET }, shrink = 0 }
  local function add(glyph, label, tip, click) row[#row + 1] = tool(glyph, named and label or nil, tip, click) end
  if v.listed then
    add("search", "Find", "Find by name (/)", act.find)
    add("chat", "Ask", "Put this in the prompt (a)", act.ask)
    return row
  end
  local shown = s.narrow and v.side == "tree" or not s.narrow and not s.tree_hidden
  add("sidebar", shown and "Hide files" or "Show files", "Show or hide the file tree (f)", act.tree)
  add(s.any_open() and "compress" or "layers", s.any_open() and "Collapse all" or "Expand all", "Collapse or expand every file (c)", act.fold_all)
  add("search", "Find file", "Find a file by name (/)", act.find)
  add("chat", "Ask", "Put this change in the prompt (a)", act.ask)
  row[#row + 1] = { grow = 1 }
  local function step(glyph, tip, by)
    return widgets.icon_button(glyph, tip, taking(function() act.step(by) end), { box = 24, size = 13, hl = "Muted", focusable = false, shrink = 0 })
  end
  row[#row + 1] = { direction = "row", align = "center", gap = 6, height = 28, padding = { 0, 1 }, radius = style.radius.md, border = 1,
    border_color = "PromptBorder", shrink = 0,
    step("arrow_up", "The change before (p)", -1), word(s.counter(v), "Muted"), step("arrow_down", "The next change (n)", 1) }
  return row
end

local function progress(done, count)
  return { width = 56, height = 4, radius = 2, bg = "Selection", shrink = 0, direction = "row",
    { width = math.max(4, math.floor(56 * done / count + 0.5)), height = 4, radius = 2, bg = style.alpha("Success", "", "fg", "Normal") } }
end

local function context(s, v, width)
  local row = { direction = "row", align = "center", gap = 10, height = 38, padding = { 0, 12 }, shrink = 0 }
  if v.tab == 1 then
    local names = {}
    for i in ipairs(s.scopes) do names[i] = s.scope_label(i) end
    row[1] = widgets.segmented(names, s.scope, s.act.scope, { align_self = "center", shrink = 0 })
    row[2] = { grow = 1 }
  else
    if v.parent then row[1] = tool("‹", "Back", "Back to the list (esc)", s.act.back) end
    row[#row + 1] = flexible(s.title(v), "Normal", { size = style.size.body, medium = true })
  end
  if #v.files > 0 then
    local done = 0
    for _, file in ipairs(v.files) do if s.reviewed(file) then done = done + 1 end end
    if done > 0 and width >= LABELS then row[#row + 1] = progress(done, #v.files) end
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
  widgets, style = require("bone.nodes.widgets"), require("bone.nodes.style")
  local v, width = s.view, ctx and ctx.width or 800
  s.narrow = width < NARROW
  local root = { direction = "column", grow = 1, bg = "Normal",
    { direction = "row", align = "center", gap = 8, height = 44, padding = { 0, 12 }, shrink = 0,
      widgets.segmented(s.tabs, v.tab, s.act.tab, { align_self = "center", shrink = 0 }),
      flexible(s.branch and "on " .. s.branch or "", "Dim", { text_align = "right" }),
      widgets.icon_button("question", "Every key (?)", s.act.help, { box = 26, hl = s.help and "Normal" or "Dim", bg = s.help and "Selection" or nil }),
      widgets.icon_button("close", "Close (q)", s.act.close, { box = 26 }) },
    context(s, v, width) }
  local empty = v.listed and #v.items == 0 or not v.listed and #v.stops == 0
  if s.help then
    root[#root + 1] = help(s)
  elseif empty then
    root[#root + 1] = empty_page(v)
  else
    root[#root + 1] = toolbar(s, v, width)
    root[#root + 1] = rule()
    if v.notice then root[#root + 1] = { text = v.notice, size = 12, hl = "WarningMsg", padding = { 6, 16 }, shrink = 0 } end
    if v.listed then
      local id = list_id(v)
      if (v.want or s.drawn ~= v) and scroll_to(id, v.at, "nearest") then v.want = nil end
      root[#root + 1] = { id = id, grow = 1, list = { count = #v.items, estimate = ROW, key = id .. tostring(s.cwd),
        item = function(i) return entry(s, v, i, width) end } }
    elseif s.narrow and v.side == "tree" then
      root[#root + 1] = tree(s, v)
    elseif s.narrow or s.tree_hidden then
      root[#root + 1] = { direction = "row", grow = 1, height = 0, diff(s, v) }
    else
      root[#root + 1] = { direction = "row", grow = 1, height = 0, tree(s, v, math.max(190, math.min(300, math.floor(width * 0.28)))),
        { width = 1, bg = style.alpha("PromptBorder", "", "fg", "#3a3a3a"), shrink = 0 }, diff(s, v) }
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
