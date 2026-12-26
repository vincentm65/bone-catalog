package.path = "plugins/files/lua/?.lua;plugins/files/lua/?/init.lua;" .. package.path

local text = require("files.text")

local counted = 0
local function count(line)
  counted = counted + 1
  return math.max(1, math.ceil(#line / 10))
end

local function fresh() return { before = {}, lines = {}, rows = 0 } end

local function check(w, lines, what)
  local rows = 0
  assert(#w.lines == #lines and #w.before == #lines, what .. ": as many lines")
  for i, line in ipairs(lines) do
    assert(w.lines[i] == line, what .. ": line " .. i)
    assert(w.before[i] == rows, what .. ": rows before line " .. i)
    rows = rows + math.max(1, math.ceil(#line / 10))
  end
  assert(w.rows == rows, what .. ": rows in all")
end

math.randomseed(7)
local function some() return string.rep("x", math.random(0, 45)) end

for round = 1, 40 do
  local lines, w = {}, fresh()
  for i = 1, math.random(1, 30) do lines[i] = some() end
  text.count_rows(w, lines, count)
  check(w, lines, "first")
  for step = 1, 60 do
    local kind, at = math.random(5), math.random(#lines)
    if kind == 1 then
      lines[at] = some()
    elseif kind == 2 then
      for _ = 1, math.random(6) do table.insert(lines, at, some()) end
    elseif kind == 3 then
      for _ = 1, math.min(#lines - 1, math.random(6)) do table.remove(lines, math.min(at, #lines)) end
    elseif kind == 4 then
      lines[at], lines[#lines] = some(), some()
    else
      local other = {}
      for i = 1, math.random(1, 30) do other[i] = lines[i] or some() end
      lines = other
    end
    text.count_rows(w, lines, count)
    check(w, lines, "round " .. round .. ", step " .. step .. ", kind " .. kind)
  end
end

local lines, w = {}, fresh()
for i = 1, 5000 do lines[i] = "line " .. i end
text.count_rows(w, lines, count)
counted = 0
lines[2500] = lines[2500] .. " and more of it"
text.count_rows(w, lines, count)
assert(counted == 1, "one line edited, " .. counted .. " counted again")
table.insert(lines, 100, "new")
text.count_rows(w, lines, count)
assert(counted == 2, "one line added, " .. (counted - 1) .. " counted again")
check(w, lines, "after both")
print("ok")
