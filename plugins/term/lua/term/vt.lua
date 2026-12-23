local M = {}

local function utf8(n)
  return n < 128 and string.char(n) or string.char(192 + math.floor(n / 64), 128 + n % 64)
end

function M.mouse(s, action, button, col, row)
  local mode = s and s.mouse
  if mode == nil or mode == "none" then return nil end
  if action == "up" and mode == "press" then return nil end
  if action == "drag" and mode ~= "button_motion" and mode ~= "any_motion" then return nil end
  local sgr = s.mouse_encoding == "sgr"
  local code
  if action == "wheel" then code = button == "up" and 64 or 65
  elseif action == "down" or action == "up" or action == "drag" then
    code = ({ left = 0, middle = 1, right = 2 })[button or "left"]
    if not code then return nil end
    if action == "up" then code = sgr and code or 3
    elseif action == "drag" then code = code + 32 end
  else
    return nil
  end
  if sgr then
    return string.format("\27[<%d;%d;%d%s", code, col, row, action == "up" and "m" or "M")
  end
  if s.mouse_encoding == "utf8" then return "\27[M" .. utf8(32 + code) .. utf8(32 + col) .. utf8(32 + row) end
  return "\27[M" .. string.char(32 + code, 32 + math.min(223, col), 32 + math.min(223, row))
end

function M.scroll(t, key)
  local s = t.view
  local max, page = s and s.max or 0, math.max(1, (s and #s.lines or 24) - 1)
  local by = key == "wheelup" and 3 or key == "wheeldown" and -3
    or (key == "shift+pageup" or (key == "pageup" and t.scroll > 0)) and page
    or (key == "shift+pagedown" or (key == "pagedown" and t.scroll > 0)) and -page
    or (key == "ctrl+home" and max > 0) and max
    or (key == "ctrl+end" and t.scroll > 0) and -max
  if not by then return false end
  t.scroll = math.max(0, math.min(max, t.scroll + by))
  return true
end

function M.scroll_by(t, rows)
  t.scroll = math.max(0, math.min(t.view and t.view.max or 0, t.scroll + rows))
end

function M.wheel_keys(s, encode, button, rows)
  if not (s and s.alt_screen and s.alternate_scroll) then return nil end
  local bytes = encode(button, s.app_cursor)
  return bytes and bytes:rep(rows)
end

function M.paste(s, text)
  text = text:gsub("\r?\n", "\r")
  if s and s.bracketed_paste then
    text = "\27[200~" .. text:gsub("\27%[20[01]~", "") .. "\27[201~"
  end
  return text
end

local CHAR = "[%z\1-\127\194-\244][\128-\191]*"

local function codepoint(ch)
  local b1, b2, b3, b4 = ch:byte(1, 4)
  b2, b3, b4 = b2 or 0x80, b3 or 0x80, b4 or 0x80
  if b1 < 0x80 then return b1 end
  if b1 < 0xE0 then return (b1 % 0x20) * 0x40 + b2 % 0x40 end
  if b1 < 0xF0 then return (b1 % 0x10) * 0x1000 + (b2 % 0x40) * 0x40 + b3 % 0x40 end
  return (b1 % 0x08) * 0x40000 + (b2 % 0x40) * 0x1000 + (b3 % 0x40) * 0x40 + b4 % 0x40
end

local function regular(ch)
  if #ch == 1 then return true end
  local cp = codepoint(ch)
  return cp < 0x530 or (cp >= 0x2000 and cp < 0x2070) or (cp >= 0x2500 and cp < 0x25A0)
end

local function char_width(ch)
  if #ch == 1 then return 1 end
  return bone.text.width(ch)
end

function M.cells(line)
  local cells = {}
  for _, item in ipairs(line or {}) do
    for ch in (item[1] or ""):gmatch(CHAR) do
      local w = char_width(ch)
      if w == 0 and #cells > 0 then
        local i = #cells
        while i > 1 and cells[i] == "" do i = i - 1 end
        cells[i] = cells[i] .. ch
      else
        cells[#cells + 1] = ch
        for _ = 2, w do cells[#cells + 1] = "" end
      end
    end
  end
  return cells
end

local WORD_STOP = "^[%s\"'`()%[%]{}<>|,:]$"
local function word_stop(ch) return ch == "│" or ch:match(WORD_STOP) ~= nil end

local function seen_row(t, line) return t.screen:row(line - (t.screen.pushed - t.pushed)) end

local function word_edge(t, line, col, dir)
  local cells = M.cells((seen_row(t, line)))
  while col > 1 and cells[col] == "" do col = col - 1 end
  local ch = cells[col]
  if not ch or word_stop(ch) then return col end
  while true do
    local n = col + dir
    while cells[n] == "" do n = n + dir end
    local c = cells[n]
    if not c or word_stop(c) then break end
    col = n
  end
  if dir > 0 then while cells[col + 1] == "" do col = col + 1 end end
  return col
end

function M.sel_range(t)
  local s = t.sel
  if not s then return end
  local a, b = s.a, s.b
  if a[1] > b[1] or (a[1] == b[1] and a[2] > b[2]) then a, b = b, a end
  local l1, c1, l2, c2 = a[1], a[2], b[1], b[2]
  if s.unit == 2 then
    c1, c2 = word_edge(t, l1, c1, -1), word_edge(t, l2, c2, 1)
  elseif s.unit == 3 then
    c1, c2 = 1, math.huge
  end
  return l1, c1, l2, c2
end

function M.sel_text(t)
  local l1, c1, l2, c2 = M.sel_range(t)
  if not l1 then return nil end
  local out = {}
  for line = l1, l2 do
    local row, wrapped = seen_row(t, line)
    local cells = M.cells(row)
    local part = table.concat(cells, "", line == l1 and c1 or 1, line == l2 and math.min(c2, #cells) or #cells)
    if line < l2 and wrapped then out[#out + 1] = part
    else out[#out + 1] = part:gsub("%s+$", "") .. (line < l2 and "\n" or "") end
  end
  local text = table.concat(out)
  return text:find("%S") and text or nil
end

local last_press
function M.sel_start(t, line, col)
  local now = bone.now and bone.now() or os.time() * 1000
  local p, unit = last_press, 1
  if p and p.t == t and now - p.time < 400 and p.line == line and p.col == col then unit = p.unit % 3 + 1 end
  last_press = { t = t, time = now, line = line, col = col, unit = unit }
  t.sel = { a = { line, col }, b = { line, col }, unit = unit }
end

function M.sel_finish(t)
  local s = t.sel
  if not s then return end
  local click = s.unit == 1 and s.a[1] == s.b[1] and s.a[2] == s.b[2]
  local text = not click and M.sel_text(t)
  if text then
    if bone.clipboard then bone.clipboard.copy(text) end
  else
    t.sel = nil
  end
end

local function group(name) return bone.hl.get(name) or {} end

local function term_group(hl)
  if hl == "Normal" then return "-", "-", "" end
  return hl:match("^@termtext/([^/]*)/([^/]*)/(%a*)$")
end

local STYLES = { b = "bold", d = "dim", i = "italic", u = "underline", s = "strikethrough" }
local function styled(flags, g)
  for letter in flags:gmatch("%a") do
    if STYLES[letter] then g[STYLES[letter]] = true end
  end
  return g
end

local defined = {}
local function define(row)
  for _, item in ipairs(row) do
    local hl = item[2]
    if hl and not defined[hl] then
      defined[hl] = true
      local fg, bg, flags = term_group(hl)
      if fg and hl ~= "Normal" then
        local function value(c) return c ~= "-" and (tonumber(c) or c) or nil end
        bone.hl.set(hl, styled(flags, { fg = value(fg), bg = value(bg), reverse = flags:find("r") and true or nil }))
      end
    end
  end
end

function M.color(what)
  local look = M.look({ w = 1, h = 1 })
  if what == "fg" then return look.normal.fg end
  if what == "bg" then return look.normal.bg end
  if what == "cursor" then return look.cursor end
  return look.palette[tostring(what)]
end

local cell_groups = {}
local function cell_group(fg, bg, flags, reverse, look)
  local function value(c, default) return c == "-" and default or look.palette[c] or tonumber(c) or c end
  local front, back = value(fg, look.normal.fg or "#eeeeee"), value(bg, look.normal.bg or "#000000")
  if reverse then front, back = back, front end
  local filled = reverse or bg ~= "-"
  local name = "@termcell/" .. fg .. "/" .. bg .. "/" .. flags .. (reverse and "/reverse" or "")
  local key = tostring(front) .. "/" .. tostring(back)
  if cell_groups[name] ~= key then
    bone.hl.set(name, styled(flags, { fg = front, bg = filled and back or nil }))
    cell_groups[name] = key
  end
  return name, filled and name or nil
end

function M.line_group(hl, look, selected, cursor)
  if cursor and not look.hollow and look.shape ~= "underline" then return "TermCursor" end
  local fg, bg, flags = term_group(hl)
  if not fg or not (selected or cursor or look.custom) then return hl end
  local function value(c, default)
    if c == "-" then return default end
    return look.palette[c] or tonumber(c) or c
  end
  local front, back = value(fg, look.normal.fg), value(bg, look.normal.bg)
  local reverse = flags:find("r") ~= nil
  if selected and look.selection_reverse then reverse = not reverse
  elseif selected then front, back, reverse = look.selection_fg or front, look.selection, false end
  local name = "@termline/" .. fg .. "/" .. bg .. "/" .. flags .. (selected and "/selected" or "") .. (cursor and "/cursor" or "")
  local key = tostring(front) .. "/" .. tostring(back) .. "/" .. tostring(reverse)
  if cell_groups[name] ~= key then
    bone.hl.set(name, styled(flags, { fg = front, bg = back, reverse = reverse or nil, underline = cursor or nil }))
    cell_groups[name] = key
  end
  return name
end

function M.look(cell, size, cols)
  local scheme, normal, sel, cur = group("Normal"), group("TermNormal"), group("TermSelection"), group("TermCursor")
  local palette = {}
  for i = 0, 15 do
    local n, fg = tostring(i), group("TermColor" .. i).fg
    if fg ~= n then palette[n] = fg end
  end
  local block, ink = cur.bg, cur.fg
  if cur.reverse then block, ink = ink, block end
  return {
    cw = cell.w, ch = cell.h, cols = cols, size = size,
    normal = normal, palette = palette,
    custom = normal.fg ~= scheme.fg or normal.bg ~= scheme.bg or next(palette) ~= nil,
    selection = sel.bg or "#2a3f55", selection_fg = sel.fg ~= group("TextSelection").fg and sel.fg or nil,
    selection_reverse = sel.reverse == true,
    cursor = block or normal.fg or "#eeeeee", cursor_text = ink or normal.bg or "#161616",
  }
end

local segment
function segment(seg, look)
  local width = seg.cols * look.cw
  local text = table.concat(seg.parts)
  local hl, bg = seg.hl ~= "Normal" and seg.hl or nil, nil
  local fg, b, flags = term_group(seg.hl)
  local swap = seg.sel and fg and look.selection_reverse or false
  local reverse = fg and (flags:find("r") ~= nil) ~= swap
  if fg and (reverse or look.custom) then
    hl, bg = cell_group(fg, b, flags, reverse, look)
  elseif fg and b ~= "-" then
    bg = seg.hl
  elseif not fg and group(hl).bg then
    bg = hl
  end
  local span = { text = text, hl = hl, strike = fg and flags:find("s") and true or nil }
  if seg.sel and not swap then bg, span.color = look.selection, look.selection_fg end
  if seg.cur and (look.hollow or look.shape ~= "block") then
    local under = {}
    for k, v in pairs(seg) do under[k] = v end
    under.cur = nil
    local mark = { position = "absolute", left = 0, top = 0, width = width, height = look.ch }
    local thick = math.max(1, math.floor(look.ch / 10 + 0.5))
    if look.hollow then mark.border, mark.border_color = 1, look.cursor
    elseif look.shape == "bar" then mark.width, mark.bg = thick, look.cursor
    else mark.top, mark.height, mark.bg = look.ch - thick, thick, look.cursor end
    return { width = width, height = look.ch, shrink = 0, direction = "row", segment(under, look), mark }
  end
  if seg.cur then bg, span.color = look.cursor, look.cursor_text end
  if not bg and not text:find("[^ ]") then
    return { width = width, height = look.ch, shrink = 0 }
  end
  return {
    width = width, height = look.ch, shrink = 0, bg = bg, line_height = look.ch,
    font = "mono", size = look.size, wrap = false, spans = { span },
  }
end

local function runs(row, line, sel, cursor, look)
  local out, seg, col = {}, nil, 1
  local l1, c1, l2, c2 = sel[1], sel[2], sel[3], sel[4]
  local selected = l1 and line >= l1 and line <= l2
  local function in_sel(c)
    return selected and (line > l1 or c >= c1) and (line < l2 or c <= c2)
  end
  local function flush()
    if seg then out[#out + 1] = seg end
    seg = nil
  end
  local function add(ch, w, hl, lone)
    local s, cur = in_sel(col), cursor and cursor >= col and cursor < col + w or false
    local key = hl .. (s and "|s" or "")
    if lone or cur or not seg or seg.lone or seg.cur or seg.key ~= key then
      flush()
      seg = { key = key, hl = hl, sel = s, cur = cur, lone = lone, parts = {}, cols = 0 }
    end
    seg.parts[#seg.parts + 1] = ch
    seg.cols = seg.cols + w
    col = col + w
  end
  for _, item in ipairs(row or {}) do
    local hl = item[2] or "Normal"
    for ch in (item[1] or ""):gmatch(CHAR) do
      local w = char_width(ch)
      if w == 0 and seg then
        seg.parts[#seg.parts + 1] = ch
      elseif col <= look.cols then
        w = math.max(w, 1)
        add(ch, w, hl, not regular(ch) or w > 1)
      end
    end
  end
  local to = cursor or 0
  if selected then to = math.max(to, line < l2 and look.cols or math.min(c2, look.cols)) end
  while col <= to do add(" ", 1, "Normal", false) end
  flush()
  return out
end

function M.row_node(row, line, sel, cursor, look)
  define(row)
  local kids = { direction = "row", height = look.ch, shrink = 0 }
  local text
  for _, seg in ipairs(runs(row, line, sel, cursor, look)) do
    local node = segment(seg, look)
    local joins = not (seg.lone or seg.cur or node.bg)
    if joins and text then
      text.width = text.width + node.width
      text.spans[#text.spans + 1] = node.spans and node.spans[1] or table.concat(seg.parts)
    else
      kids[#kids + 1] = node
      text = joins and node.spans and node or nil
    end
  end
  return kids
end

function M.row_line(row, line, sel, cursor, look)
  define(row)
  local out = {}
  if cursor or (sel[1] and line >= sel[1] and line <= sel[3]) then
    for _, seg in ipairs(runs(row, line, sel, cursor, look)) do
      out[#out + 1] = { table.concat(seg.parts), M.line_group(seg.hl, look, seg.sel, seg.cur) }
    end
  elseif look.custom then
    for _, item in ipairs(row) do out[#out + 1] = { item[1], M.line_group(item[2] or "Normal", look) } end
  else
    return row
  end
  return out
end

return M
