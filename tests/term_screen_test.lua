package.path = "plugins/term/lua/?.lua;" .. package.path
local Screen = require("term.screen")

local E = "\27["
local function width(ch)
  local b = ch:byte()
  if b == 0xCC then return 0 end
  return (b >= 0xE3 and b <= 0xE9 or b >= 0xF0) and 2 or 1
end

local replies = {}
local clock = 0
local function new(rows, cols, limit)
  replies = {}
  return Screen.new({ rows = rows, cols = cols, limit = limit, width = width,
    now = function() return clock end,
    color = function(what) return what == "bg" and "#102030" or what == 1 and "#aa0000" or nil end,
    reply = function(bytes, kind) replies[#replies + 1] = kind .. ":" .. bytes end })
end

local function line_text(line)
  local out = {}
  for _, item in ipairs(line) do out[#out + 1] = item[1] end
  return table.concat(out)
end

local function text(s, scroll)
  local out = {}
  for i, line in ipairs(s:view(scroll).lines) do out[i] = line_text(line) end
  return table.concat(out, "|")
end

local function history(s)
  local out = {}
  for i = 1 - s:view().max, s.rows do out[#out + 1] = line_text((s:row(i))) end
  while out[#out] == "" do out[#out] = nil end
  return table.concat(out, "|")
end

local function same(got, want, what)
  if got ~= want then error(("%s:\n  got  %q\n  want %q"):format(what, tostring(got), tostring(want)), 2) end
end

local function cursor(s)
  local c = s:view().cursor
  return c and c[1] .. "," .. c[2] or "none"
end

local function shows(rows, cols, bytes, want, at, what)
  local s = new(rows, cols)
  s:feed(bytes)
  same(text(s), want, what)
  if at then same(cursor(s), at, what .. " cursor") end
  return s
end

shows(2, 5, "abcdefg", "abcde|fg", "2,3", "autowrap")
shows(2, 5, "abcde", "abcde|", "1,5", "the last column waits before it wraps")
shows(2, 5, "abcde\r\nf", "abcde|f", "2,2", "a newline after a full row does not skip one")
shows(2, 5, E .. "?7labcdefg", "abcdg|", "1,5", "no autowrap")
shows(2, 5, "abcd界", "abcd|界", "2,3", "a wide character does not split")
shows(1, 6, "a界b\r" .. E .. "2Cx", "a xb", "1,4", "writing over half of a wide character")
shows(1, 6, "e\204\129x", "e\204\129x", "1,3", "combining marks")
shows(3, 5, "1\r\n2\r\n3" .. E .. "1;1H" .. E .. "L", "|1|2", "1,1", "insert line")
shows(3, 5, "1\r\n2\r\n3" .. E .. "1;1H" .. E .. "M", "2|3|", "1,1", "delete line")
shows(1, 6, "abcdef" .. E .. "2G" .. E .. "2@", "a  bcd", "1,2", "insert characters")
shows(1, 6, "abcdef" .. E .. "2G" .. E .. "2P", "adef", "1,2", "delete characters")
shows(1, 6, "abcdef" .. E .. "2G" .. E .. "2X", "a  def", "1,2", "erase characters")
shows(2, 5, "abcde" .. E .. "K\r\nf", "abcde|f", "2,2", "erasing after a full row keeps its last character")
shows(1, 6, "abc" .. E .. "4h\rX", "Xabc", "1,2", "insert mode")
shows(1, 6, "a" .. E .. "3b", "aaaa", "1,5", "repeat")
shows(1, 20, "a\tb\tc", "a       b       c", "1,18", "tabs")
shows(1, 6, "\27(0lqk\27(Bq", "┌─┐q", "1,5", "line drawing")
shows(4, 4, "1\r\n2\r\n3\r\n4" .. E .. "2;3r" .. E .. "3;1H\nx", "1|3|x|4", "3,2", "scroll region")
shows(4, 4, "1\r\n2\r\n3\r\n4" .. E .. "2;3r" .. E .. "2;1H\27M", "1||2|4", "2,1", "reverse index")
shows(2, 6, "a\27]0;name\7b\27P+q544e\27\\c\27_x\27\\d", "abcd|", nil, "strings are not printed")
shows(2, 6, "a" .. E .. ">4;2m" .. E .. "?u" .. E .. ">1u" .. E .. "<ub", "ab|", "1,3", "kitty and xterm key modes")
shows(1, 8, "\255a\226\130", "\239\191\189a", nil, "invalid and unfinished text")

local s = shows(3, 5, "1\r\n2\r\n3\r\n4\r\n5", "3|4|5", "3,2", "scrolling")
same(text(s, 1), "2|3|4", "scrolled back")
same(s:view(99).scroll, 2, "scroll stops at the oldest row")
same(s:view(1).cursor, nil, "no cursor while scrolled back")
same(line_text((s:row(-1))), "1", "a row off the screen")
s:feed(E .. "3J")
same(s:view().max, 0, "clearing the scrollback")

s = new(2, 10, 3)
for i = 1, 9000 do s:feed(i .. "\r\n") end
same(text(s, 3), "8997|8998", "the scrollback keeps its limit")
same(s:view().pushed, 8999, "rows that left the screen are counted past the limit")

s = new(4, 6)
s:feed("a\r\nb\r\nc\r\nd" .. E .. "1;3r" .. E .. "3;1H\n")
same(text(s), "b|c||d", "a region from the top")
same(text(s, 1), "a|b|c|", "goes to the scrollback")

local long = "abcdefghijklmnopqrstuvwxyz0123"
s = new(5, 40)
s:feed(long .. "\r\n$ ")
s:resize(5, 20)
same(text(s), "abcdefghijklmnopqrst|uvwxyz0123|$||", "narrower")
same(cursor(s), "3,3", "narrower cursor")
s:resize(5, 7)
s:resize(5, 40)
same(history(s), long .. "|$", "wide again")
same(cursor(s), "2,3", "wide again cursor")

s = new(5, 20)
s:feed("1\r\n2\r\n3\r\n4\r\n$ prompt")
s:resize(3, 20)
same(text(s), "3|4|$ prompt", "shorter")
same(text(s, 2), "1|2|3", "shorter keeps the rows above")
s:resize(5, 20)
same(text(s), "1|2|3|4|$ prompt", "taller")
same(cursor(s), "5,9", "taller cursor")

s = new(3, 20)
s:feed("1\r\n2\r\n3\r\n4\r\n" .. E .. "H" .. E .. "2J$ ")
s:resize(4, 18)
same(text(s), "$|||", "a cleared screen stays clear")
same(cursor(s), "1,3", "a cleared screen's cursor")

s = new(4, 10)
s:feed("ab        \r\ncd")
s:resize(4, 5)
same(text(s), "ab|cd||", "trailing spaces do not wrap into empty rows")

s = new(2, 6)
s:feed("ab界界c")
s:resize(2, 5)
same(text(s), "ab界|界c", "wide characters re-wrap whole")
s:resize(2, 6)
same(text(s), "ab界界|c", "wide characters come back")

s = new(3, 10)
s:feed("shell" .. E .. "?1049h" .. E .. "HFULL" .. E .. "3;1Hend")
same(text(s), "FULL||end", "alternate screen")
same(s:view().alt_screen, true, "alternate screen flag")
s:resize(4, 4)
s:feed(E .. "?1049l")
same(text(s), "shel|l||", "the main screen re-wraps behind it")
same(cursor(s), "2,2", "the main cursor follows")

s = new(1, 40)
s:feed(E .. "1;2;3;4;7;9;31;48;5;200mA" .. E .. "0;38;2;1;2;3mB" .. E .. "38:2::4:5:6mC" .. E .. "38:2:7:8:9mD"
  .. E .. "0;58;5;3;4:3mE" .. E .. "4:0;97;100mF" .. E .. "mG")
local groups = {}
for _, item in ipairs(s:view().lines[1]) do groups[#groups + 1] = item[1] .. item[2] end
same(table.concat(groups, " "), "A@termtext/1/200/bdiurs B@termtext/#010203/-/ C@termtext/#040506/-/ D@termtext/#070809/-/ "
  .. "E@termtext/-/-/u F@termtext/15/8/ GNormal", "styles")

s = new(1, 4)
s:feed(E .. "44m" .. E .. "K")
same(s:view().lines[1][1][1] .. s:view().lines[1][1][2], "    @termtext/-/4/", "erasing fills with the background")

s = new(2, 4)
s:feed(E .. "8mpw" .. E .. "0m")
same(s:view().lines[1][1][1], "  ", "hidden text")

s = new(4, 9)
s:feed(E .. "2;3H" .. E .. "6n" .. E .. "c" .. E .. ">c" .. E .. "5n" .. E .. "18t" .. E .. "?2026$p" .. E .. "?5555$p"
  .. "\27]11;?\7\27]4;1;?\27\\")
same(table.concat(replies, " "):gsub("\27", "^"), "cursor:^[2;3R attributes:^[?62;22c version:^[>0;300;0c status:^[0n "
  .. "size:^[8;4;9t mode:^[?2026;2$y mode:^[?5555;0$y color:^]11;rgb:1010/2020/3030\7 color:^]4;1;rgb:aaaa/0000/0000^\\",
  "replies")

s = new(2, 9)
s:feed(E .. "?1;1002;1006;2004;1004h" .. E .. "?25l" .. E .. "5 q\27]2;hi\7\27]7;file://pc/a%20b\7")
local v = s:view()
same(table.concat({ tostring(v.app_cursor), v.mouse, v.mouse_encoding, tostring(v.bracketed_paste), tostring(v.focus_events),
  tostring(v.cursor), v.cursor_shape, v.title, v.cwd }, " "), "true button_motion sgr true true nil bar hi /a b", "modes")
s:feed(E .. "?1002;1006l")
same(s:view().mouse .. s:view().mouse_encoding, "nonedefault", "mouse off")

s = new(1, 9)
s:feed("old")
s:view()
s:feed(E .. "?2026h\rnew")
same(text(s), "old", "a frame being drawn is not shown")
clock = 2000
same(text(s), "new", "but not held for ever")
s:feed(E .. "?2026l")
same(text(s), "new", "a finished frame")

local seed = 7
local function random(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end
local finals = { "A", "B", "C", "D", "E", "F", "G", "H", "H", "H", "J", "K", "L", "M", "P", "S", "T", "X", "@", "b", "d", "m", "m", "m", "r", "I", "Z" }
local words = { "hello world", "界界", "e\204\129", "\r\n", "\r\n", "\n", "\r", "\t", "\8", "\27M", "\0277", "\0278", "─│", ("x"):rep(30) }
local function noise(n)
  local out = {}
  for i = 1, n do
    if random(3) == 1 then
      out[i] = E .. (random(3) == 1 and "" or random(12) .. ";" .. random(20)) .. finals[random(#finals)]
    elseif random(60) == 1 then out[i] = E .. "?1049" .. (random(2) == 1 and "h" or "l")
    else out[i] = words[random(#words)] end
  end
  return table.concat(out)
end

local function picture(s)
  local out = { cursor(s), tostring(s.wrapnext), tostring(s.grid == s.alt), s.attr, s.t, s.b }
  for i = 1 - s:view().max, s.rows do
    local items, wrapped = s:row(i)
    for _, item in ipairs(items) do out[#out + 1] = item[1] .. "/" .. item[2] end
    out[#out + 1] = wrapped and "~" or "$"
  end
  return table.concat(out, "\n")
end

local function sound(s, what)
  local last = s.grid.top + s.rows - 1
  assert(s.r >= 0 and s.r < s.rows and s.c >= 0 and s.c < s.cols, what .. ": the cursor left the screen")
  for _, g in ipairs({ s.main, s.alt }) do
    for i = g.first, g.top + s.rows - 1 do
      local row = assert(g.lines[i], what .. ": a missing row")
      assert(row.n <= s.cols, what .. ": a row too long")
      for k = 1, row.n do
        assert(row.ch[k] and row.at[k], what .. ": a hole in a row")
        if row.ch[k] == "" then assert(k > 1 and width(row.ch[k - 1]) == 2, what .. ": half a character") end
        if row.ch[k] ~= "" and width(row.ch[k]) == 2 then assert(k < row.n and row.ch[k + 1] == "", what .. ": half a character") end
      end
    end
    assert(not g.lines[g.top + s.rows] and not g.lines[g.first - 1], what .. ": a row too many")
  end
  return last
end

for round = 1, 400 do
  local rows, cols = random(8) + 1, random(20) + 1
  local bytes = noise(120)
  local whole, pieces = new(rows, cols, 50), new(rows, cols, 50)
  whole:feed(bytes)
  local i = 1
  while i <= #bytes do
    local n = random(5)
    pieces:feed(bytes:sub(i, i + n - 1))
    i = i + n
  end
  same(picture(pieces), picture(whole), "round " .. round .. ": the same in pieces")
  sound(whole, "round " .. round)
  local again = new(rows, cols, 50)
  again:feed(whole:dump())
  same(picture(again), picture(whole), "round " .. round .. ": dumped and read back")
  for _ = 1, 4 do
    whole:resize(random(9), random(24))
    sound(whole, "round " .. round .. " resized")
    whole:feed(noise(10))
    sound(whole, "round " .. round .. " after a resize")
  end
end

print("term_screen_test: ok")
