local byte, sub, char, concat = string.byte, string.sub, string.char, table.concat
local floor, max, min = math.floor, math.max, math.min

local Screen = {}
Screen.__index = Screen

local GROUND, ESCAPE, ESCAPE_INTER, CSI, STRING, STRING_END = 0, 1, 2, 3, 4, 5
local HISTORY = 5000
local REPLACEMENT = "\239\191\189"

local ASCII, GRAPHICS = {}, {}
for b = 32, 126 do ASCII[b], GRAPHICS[b] = char(b), char(b) end
do
  local drawn = { "◆", "▒", "␉", "␌", "␍", "␊", "°", "±", "␤", "␋", "┘", "┐", "┌", "└", "┼", "⎺", "⎻", "─",
    "⎼", "⎽", "├", "┤", "┴", "┬", "│", "≤", "≥", "π", "≠", "£", "·" }
  for i, ch in ipairs(drawn) do GRAPHICS[95 + i] = ch end
  GRAPHICS[95] = " "
end

local FLAGS = { "bold", "dim", "italic", "underline", "reverse", "strike", "hidden" }
local LETTERS = { "b", "d", "i", "u", "r", "s", "h" }
local CODES = { 1, 2, 3, 4, 7, 9, 8 }

local IDS, SPECS, NAMES, HIDDEN, known = {}, {}, {}, {}, -1

local function has(flags, i) return floor(flags / 2 ^ (i - 1)) % 2 == 1 end

local function color_name(c)
  if c < 0 then return "-" end
  return c < 256 and tostring(c) or ("#%06x"):format(c - 256)
end

local function intern(fg, bg, flags)
  local by_bg = IDS[fg]
  if not by_bg then by_bg = {} IDS[fg] = by_bg end
  local by_flags = by_bg[bg]
  if not by_flags then by_flags = {} by_bg[bg] = by_flags end
  local id = by_flags[flags]
  if id then return id end
  known = known + 1
  id = known
  by_flags[flags] = id
  SPECS[id] = { fg, bg, flags }
  local letters = {}
  for i = 1, #LETTERS do if has(flags, i) then letters[#letters + 1] = LETTERS[i] end end
  NAMES[id] = id == 0 and "Normal" or "@termtext/" .. color_name(fg) .. "/" .. color_name(bg) .. "/" .. concat(letters)
  HIDDEN[id] = has(flags, 7)
  return id
end
intern(-1, -1, 0)

local function sgr_of(id)
  local spec, out = SPECS[id], { "0" }
  for i = 1, #CODES do if has(spec[3], i) then out[#out + 1] = tostring(CODES[i]) end end
  for i = 1, 2 do
    local c, base = spec[i], i == 1 and "38" or "48"
    if c >= 256 then
      c = c - 256
      out[#out + 1] = base .. ";2;" .. floor(c / 65536) .. ";" .. floor(c / 256) % 256 .. ";" .. c % 256
    elseif c >= 0 then
      out[#out + 1] = base .. ";5;" .. c
    end
  end
  return "\27[" .. concat(out, ";") .. "m"
end

local function plain_style()
  return { fg = -1, bg = -1, bold = 0, dim = 0, italic = 0, underline = 0, reverse = 0, strike = 0, hidden = 0 }
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

local function new_row() return { ch = {}, at = {}, n = 0 } end

local function open(row, from, to)
  local ch, at, n = row.ch, row.at, row.n
  row.items = nil
  for k = n + 1, from - 1 do ch[k], at[k] = " ", 0 end
  if from > 1 and from <= n and ch[from] == "" then ch[from - 1] = " " end
  if to < n and ch[to + 1] == "" then ch[to + 1] = " " end
  if to > n then row.n = to end
end

local function items(row)
  if row.items then return row.items end
  local ch, at, n = row.ch, row.at, row.n
  while n > 0 and at[n] == 0 and ch[n] == " " do n = n - 1 end
  local out, m, k = {}, 0, 1
  while k <= n do
    local id, j = at[k], k
    while j < n and at[j + 1] == id do j = j + 1 end
    m = m + 1
    out[m] = { HIDDEN[id] and (" "):rep(j - k + 1) or concat(ch, "", k, j), NAMES[id] }
    k = j + 1
  end
  row.items = out
  return out
end

local function new_grid(rows, history)
  local g = { lines = {}, first = 1, top = 1, history = history, r = 0, c = 0 }
  for i = 1, rows do g.lines[i] = new_row() end
  return g
end

local function init(self)
  self.main, self.alt = new_grid(self.rows, self.limit), new_grid(self.rows, 0)
  self.grid = self.main
  self.r, self.c, self.wrapnext = 0, 0, false
  self.t, self.b = 0, self.rows - 1
  self.style, self.attr, self.blank = plain_style(), 0, 0
  self.g0, self.g1, self.shift, self.map = false, false, 0, nil
  self.app_cursor, self.origin, self.autowrap, self.visible, self.insert = false, false, true, true, false
  self.newline, self.bracketed_paste, self.focus_events, self.alternate_scroll = false, false, false, true
  self.sync, self.held = false, nil
  self.mouse, self.mouse_encoding = "none", "default"
  self.cursor_style = 0
  self.stops, self.nostops = {}, false
  self.last, self.last_width = nil, 0
end

function Screen.new(opts)
  local self = setmetatable({
    rows = max(1, opts.rows or 24), cols = max(2, opts.cols or 80), limit = opts.limit or HISTORY,
    measure = opts.width, reply = opts.reply, color = opts.color,
    now = opts.now or function() return os.time() * 1000 end,
    widths = {}, pushed = 0, epoch = 0,
    state = GROUND, args = { 0 }, sep = { false }, n = 1, prefix = 0, inter = 0,
  }, Screen)
  init(self)
  return self
end

local function current(self)
  local g = self.grid
  return g.lines[g.top + self.r]
end

local function restyle(self)
  local s = self.style
  self.attr = intern(s.fg, s.bg, s.bold + s.dim * 2 + s.italic * 4 + s.underline * 8 + s.reverse * 16
    + s.strike * 32 + s.hidden * 64)
  self.blank = s.bg < 0 and 0 or intern(-1, s.bg, 0)
end

local function remap(self)
  local graphics = self.g0
  if self.shift == 1 then graphics = self.g1 end
  self.map = graphics and GRAPHICS or nil
end

local function erase(self, row, from, to)
  if to < from then return end
  if to >= self.cols then row.wrap = nil end
  if self.blank == 0 and to >= row.n then
    if from <= row.n then
      if from > 1 and row.ch[from] == "" then row.ch[from - 1] = " " end
      row.n, row.items = from - 1, nil
    end
    return
  end
  open(row, from, to)
  local ch, at, blank = row.ch, row.at, self.blank
  for k = from, to do ch[k], at[k] = " ", blank end
end

local function blank_row(self, row)
  row = row or new_row()
  row.n, row.wrap, row.items = 0, nil, nil
  if self.blank ~= 0 then erase(self, row, 1, self.cols) end
  return row
end

local function trim(g)
  local lines = g.lines
  while g.top - g.first > g.history do
    lines[g.first] = nil
    g.first = g.first + 1
  end
end

local function compact(g, rows)
  local lines, by, last = g.lines, g.first - 1, g.top + rows - 1
  for k = g.first, last do lines[k - by] = lines[k] end
  for k = last - by + 1, last do lines[k] = nil end
  g.first, g.top = 1, g.top - by
end

local function shift_up(self, t, b, n)
  local g = self.grid
  local lines, top = g.lines, g.top
  for _ = 1, min(n, b - t + 1) do
    local gone = lines[top + t]
    for k = top + t, top + b - 1 do lines[k] = lines[k + 1] end
    lines[top + b] = blank_row(self, gone)
  end
end

local function shift_down(self, t, b, n)
  local g = self.grid
  local lines, top = g.lines, g.top
  for _ = 1, min(n, b - t + 1) do
    local gone = lines[top + b]
    for k = top + b, top + t + 1, -1 do lines[k] = lines[k - 1] end
    lines[top + t] = blank_row(self, gone)
  end
end

local function scroll_up(self, n)
  local g = self.grid
  if g ~= self.main or self.t > 0 then return shift_up(self, self.t, self.b, n) end
  n = min(n, self.b + 1)
  local lines = g.lines
  for _ = 1, n do
    local at = g.top + self.b + 1
    for k = g.top + self.rows - 1, at, -1 do lines[k + 1] = lines[k] end
    lines[at] = blank_row(self)
    g.top = g.top + 1
  end
  self.pushed = self.pushed + n
  trim(g)
  if g.first > 4096 then compact(g, self.rows) end
end

local function linefeed(self)
  if self.r == self.b then scroll_up(self, 1)
  elseif self.r < self.rows - 1 then self.r = self.r + 1 end
end

local function continues(row, following, cols)
  return row.wrap and following and following.n > 0 and (row.n == cols or following.ch[2] == "") or false
end

local function wrap(self)
  local row = current(self)
  row.wrap = row.n >= self.cols - 1 or nil
  self.c, self.wrapnext = 0, false
  linefeed(self)
end

local function insert_cells(self, k)
  local row, from, cols = current(self), self.c + 1, self.cols
  k = min(k, cols - self.c)
  local ch, at, n, blank = row.ch, row.at, row.n, self.blank
  if from > n then
    if blank ~= 0 then erase(self, row, from, from + k - 1) end
    return
  end
  row.items = nil
  if ch[from] == "" then ch[from - 1], ch[from] = " ", " " end
  local stop = min(cols, n + k)
  local cut = stop - k < n and ch[stop - k + 1] == ""
  for x = stop, from + k, -1 do ch[x], at[x] = ch[x - k], at[x - k] end
  for x = from, from + k - 1 do ch[x], at[x] = " ", blank end
  if cut then ch[stop] = " " end
  row.n = stop
end

local function delete_cells(self, k)
  local row, from, cols = current(self), self.c + 1, self.cols
  k = min(k, cols - self.c)
  local ch, at, n, blank = row.ch, row.at, row.n, self.blank
  row.items = nil
  if from <= n then
    if ch[from] == "" then ch[from - 1] = " " end
    if from + k <= n and ch[from + k] == "" then ch[from + k] = " " end
    for x = from, n - k do ch[x], at[x] = ch[x + k], at[x + k] end
    row.n = max(from - 1, n - k)
  end
  if blank ~= 0 or row.wrap then
    for x = row.n + 1, cols do ch[x], at[x] = " ", x > cols - k and blank or 0 end
    row.n = cols
  end
end

local function print_ascii(self, data, i, e)
  local set, attr, cols = self.map or ASCII, self.attr, self.cols
  while i <= e do
    if self.wrapnext then wrap(self) end
    local c, left = self.c, e - i + 1
    local count = min(cols - c, left)
    if self.insert then insert_cells(self, count) end
    local row = current(self)
    open(row, c + 1, c + count)
    local ch, at, by = row.ch, row.at, i - c - 1
    for k = c + 1, c + count do
      ch[k] = set[byte(data, k + by)]
      at[k] = attr
    end
    c, i = c + count, i + count
    if c >= cols then
      row.wrap = nil
      c = cols - 1
      if self.autowrap then self.wrapnext = true
      elseif i <= e then i = e end
    end
    self.c = c
  end
  self.last, self.last_width = set[byte(data, e)], 1
end

local function combine(self, mark)
  local row = current(self)
  local k = self.wrapnext and self.c + 1 or self.c
  if k > row.n then return end
  if k > 1 and row.ch[k] == "" then k = k - 1 end
  if k < 1 or #row.ch[k] > 32 then return end
  row.ch[k], row.items = row.ch[k] .. mark, nil
end

local function put(self, text, width)
  if width == 0 then return combine(self, text) end
  local cols = self.cols
  if self.wrapnext then wrap(self) end
  if width == 2 and self.c == cols - 1 then
    if not self.autowrap then return end
    local row = current(self)
    open(row, cols, cols)
    row.n = cols - 1
    wrap(self)
  end
  if self.insert then insert_cells(self, width) end
  local row, c, attr = current(self), self.c, self.attr
  open(row, c + 1, c + width)
  row.ch[c + 1], row.at[c + 1] = text, attr
  if width == 2 then row.ch[c + 2], row.at[c + 2] = "", attr end
  c = c + width
  if c >= cols then
    row.wrap = nil
    c = cols - 1
    self.wrapnext = self.autowrap
  end
  self.c = c
  self.last, self.last_width = text, width
end

local function move(self, r, c)
  self.r = max(0, min(self.rows - 1, r))
  self.c = max(0, min(self.cols - 1, c))
  self.wrapnext = false
end

local function address(self, r, c)
  if self.origin then r = max(self.t, min(self.b, r + self.t)) end
  move(self, r, c)
end

local function up(self, n)
  move(self, max(self.r >= self.t and self.t or 0, self.r - n), self.c)
end

local function down(self, n)
  move(self, min(self.r <= self.b and self.b or self.rows - 1, self.r + n), self.c)
end

local function is_stop(self, c)
  local own = self.stops[c]
  if own ~= nil then return own end
  return not self.nostops and c % 8 == 0
end

local function tab(self, n)
  local c = self.c
  for _ = 1, min(n, self.cols) do
    repeat c = c + 1 until c >= self.cols - 1 or is_stop(self, c)
  end
  if c > self.c and self.c < self.cols - 1 then move(self, self.r, c) end
end

local function back_tab(self, n)
  local c = self.c
  for _ = 1, min(n, self.cols) do
    repeat c = c - 1 until c <= 0 or is_stop(self, c)
  end
  move(self, self.r, c)
end

local function save(self)
  self.grid.saved = { r = self.r, c = self.c, wrapnext = self.wrapnext, style = copy(self.style),
    origin = self.origin, g0 = self.g0, g1 = self.g1, shift = self.shift }
end

local function restore(self)
  local s = self.grid.saved
    or { r = 0, c = 0, style = plain_style(), origin = false, g0 = false, g1 = false, shift = 0 }
  move(self, s.r, s.c)
  self.wrapnext = s.wrapnext == true and s.c == self.cols - 1
  self.style, self.origin = copy(s.style), s.origin
  self.g0, self.g1, self.shift = s.g0, s.g1, s.shift
  restyle(self)
  remap(self)
end

local function erase_rows(self, from, to)
  local g = self.grid
  for r = from, to do erase(self, g.lines[g.top + r], 1, self.cols) end
end

local function switch(self, alternate, cursor)
  local main, alt = self.main, self.alt
  if alternate then
    if self.grid == alt then return end
    if cursor then save(self) end
    main.r, main.c, main.wrapnext = self.r, self.c, self.wrapnext
    self.grid = alt
    erase_rows(self, 0, self.rows - 1)
    self.wrapnext = false
  else
    if self.grid == main then return end
    self.grid = main
    if cursor then
      restore(self)
      self.r, self.c, self.wrapnext = main.r, main.c, main.wrapnext
    end
  end
  self.epoch = self.epoch + 1
end

local function answer(self, bytes, kind)
  if self.reply then self.reply(bytes, kind) end
end

local SWITCHES = { [1] = "app_cursor", [6] = "origin", [7] = "autowrap", [25] = "visible", [1004] = "focus_events",
  [1007] = "alternate_scroll", [2004] = "bracketed_paste", [2026] = "sync" }
local MOUSE = { [9] = "press", [1000] = "press_release", [1002] = "button_motion", [1003] = "any_motion" }
local ENCODING = { [1005] = "utf8", [1006] = "sgr" }
local ALTERNATE = { [47] = true, [1047] = true, [1049] = true }

local function private_mode(self, v, on)
  if SWITCHES[v] then
    self[SWITCHES[v]] = on
    if v == 6 then address(self, 0, 0)
    elseif v == 7 and not on then self.wrapnext = false
    elseif v == 2026 then self.sync_at = self.now() end
  elseif MOUSE[v] then self.mouse = on and MOUSE[v] or "none"
  elseif ENCODING[v] then
    if on then self.mouse_encoding = ENCODING[v]
    elseif self.mouse_encoding == ENCODING[v] then self.mouse_encoding = "default" end
  elseif ALTERNATE[v] then switch(self, on, v == 1049)
  elseif v == 1048 then
    if on then save(self) else restore(self) end
  end
end

local function private_state(self, v)
  local on
  if SWITCHES[v] then on = self[SWITCHES[v]]
  elseif MOUSE[v] then on = self.mouse == MOUSE[v]
  elseif ENCODING[v] then on = self.mouse_encoding == ENCODING[v]
  elseif ALTERNATE[v] then on = self.grid == self.alt
  else return 0 end
  return on and 1 or 2
end

local function rgb(r, g, b)
  return 256 + min(255, r or 0) * 65536 + min(255, g or 0) * 256 + min(255, b or 0)
end

local ON = { [1] = "bold", [2] = "dim", [3] = "italic", [7] = "reverse", [8] = "hidden", [9] = "strike", [21] = "underline" }
local OFF = { [23] = "italic", [24] = "underline", [27] = "reverse", [28] = "hidden", [29] = "strike" }

local function sgr(self)
  local a, sep, n, i, s = self.args, self.sep, self.n, 1, self.style
  while i <= n do
    local v, subs = a[i], 0
    while i + subs < n and sep[i + subs + 1] do subs = subs + 1 end
    if v == 0 then
      s.fg, s.bg = -1, -1
      for k = 1, #FLAGS do s[FLAGS[k]] = 0 end
    elseif v == 4 then s.underline = (subs > 0 and a[i + 1] == 0) and 0 or 1
    elseif ON[v] then s[ON[v]] = 1
    elseif v == 22 then s.bold, s.dim = 0, 0
    elseif OFF[v] then s[OFF[v]] = 0
    elseif v >= 30 and v <= 37 then s.fg = v - 30
    elseif v >= 40 and v <= 47 then s.bg = v - 40
    elseif v >= 90 and v <= 97 then s.fg = v - 82
    elseif v >= 100 and v <= 107 then s.bg = v - 92
    elseif v == 39 then s.fg = -1
    elseif v == 49 then s.bg = -1
    elseif v == 38 or v == 48 or v == 58 then
      local kind, color, used = a[i + 1], nil, subs
      if kind == 5 then
        color = min(255, a[i + 2] or 0)
        if subs == 0 then used = 2 end
      elseif kind == 2 then
        local k = subs >= 5 and i + 3 or i + 2
        color = rgb(a[k], a[k + 1], a[k + 2])
        if subs == 0 then used = 4 end
      end
      if color and v == 38 then s.fg = color elseif color and v == 48 then s.bg = color end
      subs = used
    end
    i = i + subs + 1
  end
  restyle(self)
end

local function soft_reset(self)
  self.app_cursor, self.origin, self.autowrap, self.visible, self.insert = false, false, true, true, false
  self.t, self.b, self.wrapnext = 0, self.rows - 1, false
  self.style = plain_style()
  self.g0, self.g1, self.shift = false, false, 0
  self.grid.saved = nil
  restyle(self)
  remap(self)
end

local function count(self, i)
  local v = self.args[i or 1]
  return v and v > 0 and v or 1
end

local PLAIN = {
  ["@"] = function(self) self.wrapnext = false insert_cells(self, count(self)) end,
  A = function(self) up(self, count(self)) end,
  B = function(self) down(self, count(self)) end,
  C = function(self) move(self, self.r, self.c + count(self)) end,
  D = function(self) move(self, self.r, self.c - count(self)) end,
  E = function(self) down(self, count(self)) self.c = 0 end,
  F = function(self) up(self, count(self)) self.c = 0 end,
  G = function(self) move(self, self.r, count(self) - 1) end,
  H = function(self) address(self, count(self, 1) - 1, count(self, 2) - 1) end,
  I = function(self) tab(self, count(self)) end,
  J = function(self)
    local v, g = self.args[1], self.grid
    if v == 0 then
      erase(self, current(self), self.c + 1, self.cols)
      erase_rows(self, self.r + 1, self.rows - 1)
    elseif v == 1 then
      erase_rows(self, 0, self.r - 1)
      erase(self, current(self), 1, self.c + 1)
    elseif v == 2 then erase_rows(self, 0, self.rows - 1)
    elseif v == 3 then
      for k = g.first, g.top - 1 do g.lines[k] = nil end
      g.first = g.top
    end
    if v < 3 then self.wrapnext = false end
  end,
  K = function(self)
    local v, row = self.args[1], current(self)
    if v == 0 and self.wrapnext then return end
    if v == 0 then erase(self, row, self.c + 1, self.cols)
    elseif v == 1 then erase(self, row, 1, self.c + 1)
    elseif v == 2 then erase(self, row, 1, self.cols) end
    self.wrapnext = false
  end,
  L = function(self)
    if self.r < self.t or self.r > self.b then return end
    shift_down(self, self.r, self.b, count(self))
    self.c, self.wrapnext = 0, false
  end,
  M = function(self)
    if self.r < self.t or self.r > self.b then return end
    shift_up(self, self.r, self.b, count(self))
    self.c, self.wrapnext = 0, false
  end,
  P = function(self) self.wrapnext = false delete_cells(self, count(self)) end,
  S = function(self) scroll_up(self, count(self)) end,
  T = function(self) if self.n == 1 then shift_down(self, self.t, self.b, count(self)) end end,
  X = function(self)
    erase(self, current(self), self.c + 1, min(self.cols, self.c + count(self)))
    self.wrapnext = false
  end,
  Z = function(self) back_tab(self, count(self)) end,
  b = function(self)
    if not self.last then return end
    for _ = 1, min(count(self), self.rows * self.cols) do put(self, self.last, self.last_width) end
  end,
  c = function(self) if self.args[1] == 0 then answer(self, "\27[?62;22c", "attributes") end end,
  d = function(self) address(self, count(self) - 1, self.c) end,
  g = function(self)
    if self.args[1] == 0 then self.stops[self.c] = false
    elseif self.args[1] == 3 then self.stops, self.nostops = {}, true end
  end,
  h = function(self)
    for i = 1, self.n do
      if self.args[i] == 4 then self.insert = true elseif self.args[i] == 20 then self.newline = true end
    end
  end,
  l = function(self)
    for i = 1, self.n do
      if self.args[i] == 4 then self.insert = false elseif self.args[i] == 20 then self.newline = false end
    end
  end,
  m = sgr,
  n = function(self)
    if self.args[1] == 5 then answer(self, "\27[0n", "status")
    elseif self.args[1] == 6 then
      local r = self.origin and self.r - self.t or self.r
      answer(self, "\27[" .. r + 1 .. ";" .. self.c + 1 .. "R", "cursor")
    end
  end,
  r = function(self)
    local t, b = count(self, 1) - 1, self.args[2] or 0
    b = (b == 0 and self.rows or min(b, self.rows)) - 1
    if t >= b then return end
    self.t, self.b = t, b
    address(self, 0, 0)
  end,
  s = save,
  t = function(self)
    if self.args[1] == 18 then answer(self, "\27[8;" .. self.rows .. ";" .. self.cols .. "t", "size") end
  end,
  u = restore,
}
PLAIN["`"], PLAIN.a, PLAIN.e, PLAIN.f = PLAIN.G, PLAIN.C, PLAIN.B, PLAIN.H

local PRIVATE = {
  h = function(self) for i = 1, self.n do private_mode(self, self.args[i], true) end end,
  l = function(self) for i = 1, self.n do private_mode(self, self.args[i], false) end end,
  J = PLAIN.J,
  K = PLAIN.K,
  n = function(self)
    if self.args[1] == 6 then answer(self, "\27[?" .. self.r + 1 .. ";" .. self.c + 1 .. "R", "position") end
  end,
}

local PLAIN_BY_BYTE, PRIVATE_BY_BYTE = {}, {}
for k, f in pairs(PLAIN) do PLAIN_BY_BYTE[byte(k)] = f end
for k, f in pairs(PRIVATE) do PRIVATE_BY_BYTE[byte(k)] = f end

local function csi(self, b)
  local prefix, inter = self.prefix, self.inter
  if inter == 0 then
    if prefix == 0 then
      local f = PLAIN_BY_BYTE[b]
      if f then f(self) end
    elseif prefix == 63 then
      local f = PRIVATE_BY_BYTE[b]
      if f then f(self) end
    elseif prefix == 62 and b == 99 then answer(self, "\27[>0;300;0c", "version")
    elseif prefix == 62 and b == 113 then answer(self, "\27P>|term\27\\", "name") end
  elseif inter == 32 and b == 113 then self.cursor_style = self.args[1]
  elseif inter == 33 and b == 112 then soft_reset(self)
  elseif inter == 36 and b == 112 and prefix == 63 then
    local v = self.args[1]
    answer(self, "\27[?" .. v .. ";" .. private_state(self, v) .. "$y", "mode")
  end
end

local function control(self, b)
  if b == 10 or b == 11 or b == 12 then
    linefeed(self)
    if self.newline then self.c = 0 end
    self.wrapnext = false
  elseif b == 13 then self.c, self.wrapnext = 0, false
  elseif b == 8 then move(self, self.r, self.c - 1)
  elseif b == 9 then tab(self, 1)
  elseif b == 14 then self.shift = 1 remap(self)
  elseif b == 15 then self.shift = 0 remap(self) end
end

local function escape(self, b)
  if b == 55 then save(self)
  elseif b == 56 then restore(self)
  elseif b == 68 then linefeed(self) self.wrapnext = false
  elseif b == 69 then linefeed(self) self.c, self.wrapnext = 0, false
  elseif b == 72 then self.stops[self.c] = true
  elseif b == 77 then
    if self.r == self.t then shift_down(self, self.t, self.b, 1)
    elseif self.r > 0 then self.r = self.r - 1 end
    self.wrapnext = false
  elseif b == 99 then
    init(self)
    self.title, self.cwd = nil, nil
    self.epoch = self.epoch + 1
  end
end

local function escape_inter(self, b)
  if self.inter == 40 then self.g0 = b == 48 remap(self)
  elseif self.inter == 41 then self.g1 = b == 48 remap(self)
  elseif self.inter == 35 and b == 56 then
    local g = self.grid
    for r = 0, self.rows - 1 do
      local row = blank_row(self, g.lines[g.top + r])
      for k = 1, self.cols do row.ch[k], row.at[k] = "E", 0 end
      row.n = self.cols
    end
    move(self, 0, 0)
  end
end

local function color_reply(self, code, what, ending)
  local hex = self.color and self.color(what)
  local r, g, b = tostring(hex or ""):match("^#(%x%x)(%x%x)(%x%x)")
  if not r then return end
  answer(self, "\27]" .. code .. ";rgb:" .. r .. r .. "/" .. g .. g .. "/" .. b .. b .. ending, "color")
end

local function operating_system(self, ending)
  local code, rest = concat(self.parts):match("^(%d+);(.*)$")
  if code == "0" or code == "2" then self.title = (rest:gsub("%c", ""))
  elseif code == "7" then
    local path = rest:match("^file://[^/]*(/.*)$")
    self.cwd = path and path:gsub("%%(%x%x)", function(h) return char(tonumber(h, 16)) end) or self.cwd
  elseif code == "4" then
    for index, value in rest:gmatch("(%d+);([^;]*)") do
      if value == "?" then color_reply(self, "4;" .. index, tonumber(index), ending) end
    end
  elseif rest == "?" then
    local what = code == "10" and "fg" or code == "11" and "bg" or code == "12" and "cursor"
    if what then color_reply(self, code, what, ending) end
  end
end

local function decode(data, i, size)
  local a, b, c, d = byte(data, i, i + size - 1)
  local function rest(x) return x and x >= 128 and x < 192 end
  if size == 2 then return rest(b) and (a - 192) * 64 + b - 128 end
  if size == 3 then
    return rest(b) and rest(c) and (a > 224 or b >= 160) and (a - 224) * 4096 + (b - 128) * 64 + c - 128
  end
  return rest(b) and rest(c) and rest(d) and (a > 240 or b >= 144) and a < 245
    and (a - 240) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128
end

local function width_of(self, text)
  local w = self.widths[text]
  if not w then
    w = max(0, min(2, self.measure(text)))
    self.widths[text] = w
  end
  return w
end

local function begin_csi(self)
  local args = self.args
  for k = 2, self.n do args[k] = nil end
  args[1], self.n, self.prefix, self.inter = 0, 1, 0, 0
  self.state = CSI
end

function Screen:feed(data)
  if self.tail then data, self.tail = self.tail .. data, nil end
  local i, n = 1, #data
  while i <= n do
    local state, b = self.state, byte(data, i)
    if state == GROUND then
      if b >= 32 and b < 127 then
        local e = i
        while e < n do
          local x = byte(data, e + 1)
          if x < 32 or x > 126 then break end
          e = e + 1
        end
        print_ascii(self, data, i, e)
        i = e + 1
      elseif b == 27 then
        self.state = ESCAPE
        i = i + 1
      elseif b < 128 then
        control(self, b)
        i = i + 1
      else
        local size = b >= 240 and 4 or b >= 224 and 3 or b >= 194 and 2 or 1
        if size > 1 and i + size - 1 > n then
          self.tail = sub(data, i)
          return
        end
        local cp = size > 1 and decode(data, i, size)
        if not cp then
          put(self, REPLACEMENT, 1)
          i = i + 1
        else
          if cp >= 160 then
            local text = sub(data, i, i + size - 1)
            put(self, text, width_of(self, text))
          end
          i = i + size
        end
      end
    elseif state == CSI then
      i = i + 1
      if b >= 48 and b < 58 then
        self.args[self.n] = min(99999, self.args[self.n] * 10 + b - 48)
      elseif b == 59 or b == 58 then
        if self.n < 64 then
          self.n = self.n + 1
          self.args[self.n], self.sep[self.n] = 0, b == 58
        end
      elseif b >= 64 and b < 127 then
        self.state = GROUND
        csi(self, b)
      elseif b >= 60 and b < 64 then self.prefix = b
      elseif b >= 32 and b < 48 then self.inter = b
      elseif b == 27 then self.state = ESCAPE
      elseif b == 24 or b == 26 or b > 127 then self.state = GROUND
      elseif b < 32 then control(self, b) end
    elseif state == ESCAPE then
      i = i + 1
      if b == 91 then begin_csi(self)
      elseif b == 93 or b == 80 or b == 88 or b == 94 or b == 95 then
        self.state, self.parts, self.size, self.osc = STRING, {}, 0, b == 93
      elseif b >= 32 and b < 48 then self.state, self.inter = ESCAPE_INTER, b
      elseif b == 24 or b == 26 then self.state = GROUND
      elseif b < 32 then if b ~= 27 then control(self, b) end
      else
        self.state = GROUND
        escape(self, b)
      end
    elseif state == ESCAPE_INTER then
      i = i + 1
      if b == 27 then self.state = ESCAPE
      elseif b >= 48 then
        self.state = GROUND
        escape_inter(self, b)
      end
    elseif state == STRING then
      local e = i
      while e <= n do
        b = byte(data, e)
        if b == 27 or b == 24 or b == 26 or (b == 7 and self.osc) then break end
        e = e + 1
      end
      if self.osc and e > i and self.size < 65536 then
        self.parts[#self.parts + 1] = sub(data, i, e - 1)
        self.size = self.size + e - i
      end
      if e <= n then
        self.state = b == 27 and STRING_END or GROUND
        if b == 7 then operating_system(self, "\7") end
      end
      i = e + 1
    else
      if b == 92 then
        self.state = GROUND
        if self.osc then operating_system(self, "\27\\") end
        i = i + 1
      else
        self.state = ESCAPE
      end
    end
  end
end

local function drop_spaces(row)
  local n = row.n
  while n > 0 and row.at[n] == 0 and row.ch[n] == " " do n = n - 1 end
  row.n = n
end

local function rewrap(g, last, cols)
  local lines, cursor = g.lines, g.top + g.r
  local out, m, line, r, c, top = {}, 0, nil, nil, nil, nil
  for i = g.first, last do
    local row, here = lines[i], i == cursor
    if not row.wrap then drop_spaces(row) end
    if not line and not row.wrap and row.n <= cols then
      m = m + 1
      out[m] = row
      if here then r, c = m, g.c end
      if i == g.top then top = m end
    else
      if not line then
        m = m + 1
        line = new_row()
        out[m] = line
      end
      if i == g.top then top = m end
      local ch, at, n = row.ch, row.at, row.n
      for k = 1, n do
        local width = (k < n and ch[k + 1] == "") and 2 or ch[k] == "" and 0 or 1
        if line.n + width > cols or line.n == cols then
          line.wrap = true
          m = m + 1
          line = new_row()
          out[m] = line
        end
        local x = line.n + 1
        line.ch[x], line.at[x], line.n = ch[k], at[k], x
        if here and k == g.c + 1 then r, c = m, x - 1 end
      end
      if here and g.c >= n then r, c = m, line.n + g.c - n end
      if not row.wrap then line = nil end
    end
  end
  if g.wrapnext then c = c + 1 end
  g.wrapnext = c == cols
  g.c = min(c, cols - 1)
  g.lines, g.first = out, 1
  return m, r, top
end

local function resize_main(g, old_rows, old_cols, rows, cols)
  local last, r, top = g.top + old_rows - 1, g.top + g.r, g.top
  local full = last
  while last > r and g.lines[last].n == 0 do
    g.lines[last] = nil
    last = last - 1
  end
  local blanks = full - last
  if cols ~= old_cols then last, r, top = rewrap(g, last, cols) end
  local fitted = max(g.first, last - rows + 1)
  top = blanks == 0 and fitted or max(top, fitted)
  if r < top then top = r end
  for k = top + rows, last do g.lines[k] = nil end
  for k = last + 1, top + rows - 1 do g.lines[k] = new_row() end
  g.top, g.r = top, r - top
  trim(g)
end

local function resize_alt(g, old_rows, rows, cols, r)
  local lines, cut = g.lines, max(0, r - rows + 1)
  if cut > 0 then
    for k = 1, old_rows do lines[k] = lines[k + cut] end
    old_rows = old_rows - cut
  end
  for k = rows + 1, old_rows do lines[k] = nil end
  for k = old_rows + 1, rows do lines[k] = new_row() end
  for k = 1, rows do
    local row = lines[k]
    if row.n > cols then
      if row.ch[cols + 1] == "" then row.ch[cols] = " " end
      row.n, row.items = cols, nil
    end
    row.wrap = nil
  end
  return r - cut
end

function Screen:resize(rows, cols)
  rows, cols = max(1, rows), max(2, cols)
  if rows == self.rows and cols == self.cols then return false end
  local main, on_main = self.main, self.grid == self.main
  if on_main then main.r, main.c, main.wrapnext = self.r, self.c, self.wrapnext end
  resize_main(main, self.rows, self.cols, rows, cols)
  local r = resize_alt(self.alt, self.rows, rows, cols, on_main and 0 or self.r)
  self.rows, self.cols = rows, cols
  self.t, self.b = 0, rows - 1
  if on_main then self.r, self.c, self.wrapnext = main.r, main.c, main.wrapnext
  else move(self, r, self.c) end
  self.held = nil
  self.epoch = self.epoch + 1
  return true
end

function Screen:row(line)
  local g = self.grid
  local row = g.lines[g.top + line - 1]
  return row and items(row), row and continues(row, g.lines[g.top + line], self.cols)
end

local SHAPES = { [3] = "underline", [4] = "underline", [5] = "bar", [6] = "bar" }

function Screen:view(scroll)
  local g = self.grid
  local most = g.top - g.first
  scroll = max(0, min(most, scroll or 0))
  local held = self.held
  if self.sync and held and held.scroll == scroll and held.epoch == self.epoch
    and self.now() - self.sync_at < 1000 then return held end
  local lines, from = {}, g.top - scroll - 1
  for i = 1, self.rows do lines[i] = items(g.lines[from + i]) end
  local cursor
  if self.visible and scroll == 0 then
    local row, c = current(self), self.c + 1
    if c > 1 and c <= row.n and row.ch[c] == "" then c = c - 1 end
    cursor = { self.r + 1, c }
  end
  held = {
    lines = lines, scroll = scroll, max = most, cursor = cursor, cursor_shape = SHAPES[self.cursor_style] or "block",
    title = self.title, cwd = self.cwd, app_cursor = self.app_cursor, bracketed_paste = self.bracketed_paste,
    alt_screen = g == self.alt, alternate_scroll = self.alternate_scroll, focus_events = self.focus_events,
    mouse = self.mouse, mouse_encoding = self.mouse_encoding, pushed = self.pushed, epoch = self.epoch,
    width = self.cols, height = self.rows,
  }
  self.held = held
  return held
end

local function dump_row(out, row, from, to)
  local k = from
  while k <= to do
    local id, j = row.at[k], k
    while j < to and row.at[j + 1] == id do j = j + 1 end
    out[#out + 1] = sgr_of(id)
    out[#out + 1] = concat(row.ch, "", k, j)
    k = j + 1
  end
  out[#out + 1] = "\27[0m"
end

local function dump_cursor(out, row, r, c, wrapnext)
  if wrapnext and row.ch[c + 1] == "" then c = c - 1 end
  out[#out + 1] = "\27[" .. r + 1 .. ";" .. c + 1 .. "H"
  if wrapnext then dump_row(out, row, c + 1, row.n) end
end

function Screen:dump()
  local out, main, alt = {}, self.main, self.alt
  local on_main = self.grid == main
  local last = main.top + self.rows - 1
  for i = main.first, last do
    local row = main.lines[i]
    dump_row(out, row, 1, row.n)
    if i < last and not continues(row, main.lines[i + 1], self.cols) then out[#out + 1] = "\r\n" end
  end
  if not on_main then
    dump_cursor(out, main.lines[main.top + main.r], main.r, main.c, main.wrapnext)
    out[#out + 1] = "\27[?1049h"
    for r = 0, self.rows - 1 do
      local row, above = alt.lines[alt.top + r], alt.lines[alt.top + r - 1]
      if not (above and continues(above, row, self.cols)) then out[#out + 1] = "\27[" .. r + 1 .. ";1H" end
      dump_row(out, row, 1, row.n)
    end
  end
  out[#out + 1] = "\27[" .. self.t + 1 .. ";" .. self.b + 1 .. "r"
  dump_cursor(out, current(self), self.r, self.c, self.wrapnext)
  if self.origin then out[#out + 1] = "\27[?6h\27[" .. self.r - self.t + 1 .. ";" .. self.c + 1 .. "H" end
  for v, name in pairs(SWITCHES) do
    if v ~= 6 and v ~= 2026 then out[#out + 1] = "\27[?" .. v .. (self[name] and "h" or "l") end
  end
  for v, name in pairs(MOUSE) do if self.mouse == name then out[#out + 1] = "\27[?" .. v .. "h" end end
  for v, name in pairs(ENCODING) do if self.mouse_encoding == name then out[#out + 1] = "\27[?" .. v .. "h" end end
  if self.insert then out[#out + 1] = "\27[4h" end
  if self.newline then out[#out + 1] = "\27[20h" end
  if self.g0 then out[#out + 1] = "\27(0" end
  if self.g1 then out[#out + 1] = "\27)0" end
  if self.shift == 1 then out[#out + 1] = "\14" end
  if self.title then out[#out + 1] = "\27]2;" .. self.title .. "\27\\" end
  if self.cwd then out[#out + 1] = "\27]7;file://" .. self.cwd:gsub("[%%%c]", function(ch)
    return ("%%%02X"):format(byte(ch))
  end) .. "\27\\" end
  out[#out + 1] = "\27[" .. self.cursor_style .. " q"
  out[#out + 1] = sgr_of(self.attr)
  return concat(out)
end

return Screen
