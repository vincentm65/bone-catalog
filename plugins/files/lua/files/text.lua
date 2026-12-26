-- Reading a file's text, and the lines of it. The editor reads the file
-- itself, so the text it edits is exactly what is on the disk.

local M = {}

--- The text of `path`, or nil and why not.
function M.read(path)
  local file, err = io.open(path, "rb")
  if not file then return nil, tostring(err) end
  local content = file:read("*a")
  file:close()
  if not content then return nil, "could not read " .. tostring(path) end
  return content
end

--- Whether `content` holds bytes that are not text.
function M.is_binary(content)
  return tostring(content or ""):find("%z") ~= nil
end

--- `content` as its lines, and whether it ended with a newline. The two
--- together are the text again (M.join).
function M.split(content)
  content = tostring(content or ""):gsub("\r\n", "\n")
  if content == "" then return { "" }, false end
  local lines = {}
  for line in (content .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  local trailing = false
  if lines[#lines] == "" then
    table.remove(lines)
    trailing = true
  end
  if #lines == 0 then lines = { "" } end
  return lines, trailing
end

--- The lines back as text.
function M.join(lines, trailing)
  local text = table.concat(lines and #lines > 0 and lines or { "" }, "\n")
  if trailing then text = text .. "\n" end
  return text
end

function M.count_rows(w, lines, count)
  local before, kept, m, n = w.before, w.lines, #w.lines, #lines
  local head, tail = 0, 0
  while head < n and head < m and lines[head + 1] == kept[head + 1] do head = head + 1 end
  while tail < n - head and tail < m - head and lines[n - tail] == kept[m - tail] do tail = tail + 1 end
  local rows, changed = before[head + 1] or w.rows, {}
  for i = head + 1, n - tail do
    changed[i - head] = rows
    rows = rows + count(lines[i])
  end
  local by, to = rows - (before[m - tail + 1] or w.rows), n - m
  if by ~= 0 or to ~= 0 then
    local a, b, step = m - tail + 1, m, 1
    if to > 0 then a, b, step = b, a, -1 end
    for i = a, b, step do before[i + to], kept[i + to] = before[i] + by, kept[i] end
  end
  for i = head + 1, n - tail do before[i], kept[i] = changed[i - head], lines[i] end
  for i = m, n + 1, -1 do before[i], kept[i] = nil, nil end
  w.rows = w.rows + by
end

--- Where the character before the cursor at `col` begins (a byte offset).
function M.prev_offset(line, col)
  if col <= 0 then return 0 end
  local i = col
  while i > 1 do
    local byte = line:byte(i)
    if not byte or byte < 0x80 or byte >= 0xC0 then break end
    i = i - 1
  end
  return i - 1
end

--- Where the character at the cursor ends (a byte offset).
function M.next_offset(line, col)
  local i, n = col + 1, #line
  if i > n then return col end
  local j = i + 1
  while j <= n do
    local byte = line:byte(j)
    if not byte or byte < 0x80 or byte >= 0xC0 then break end
    j = j + 1
  end
  return j - 1
end

--- The whitespace a line starts with. A new line takes it over, so breaking a
--- line inside an indented block does not drop the block's indentation.
function M.leading(line)
  return tostring(line or ""):match("^[ \t]*") or ""
end

--- How many characters the first `bytes` bytes of `line` hold (`bytes` left out:
--- all of them). Counting characters, not bytes, is what a cut needs to line up
--- with what the screen shows.
function M.chars(line, bytes)
  line = tostring(line or "")
  local limit = math.min(math.max(tonumber(bytes) or #line, 0), #line)
  local count, at = 0, 0
  while at < limit do
    local next = M.next_offset(line, at)
    if next <= at then break end
    at, count = next, count + 1
  end
  return count
end

--- The byte offset after `count` characters of `line` — the whole line when it
--- has fewer. Cut here and at M.chars and a line never splits in the middle of
--- a character.
function M.after(line, count)
  line = tostring(line or "")
  local at = 0
  for _ = 1, math.max(0, math.floor(tonumber(count) or 0)) do
    local next = M.next_offset(line, at)
    if next <= at then break end
    at = next
  end
  return at
end

function M.pieces(snippet, term)
  local out = {}
  local function add(a, b, hit) if b >= a then out[#out + 1] = { text = snippet:sub(a, b), hit = hit } end end
  local at = 1
  if snippet:find("\1", 1, true) then
    while at <= #snippet do
      local a = snippet:find("\1", at, true)
      if not a then break end
      local b = snippet:find("\2", a, true) or #snippet + 1
      add(at, a - 1)
      add(a + 1, b - 1, true)
      at = b + 1
    end
  elseif term ~= "" then
    local exact = term:match("%u")
    local hay, needle = exact and snippet or snippet:lower(), exact and term or term:lower()
    while true do
      local a, b = hay:find(needle, at, true)
      if not a then break end
      add(at, a - 1)
      add(a, b, true)
      at = b + 1
    end
  end
  add(at, #snippet)
  return out
end

return M
