local M = {}

M.LARGE = 800
M.PAIRS = 40
M.WIDEST = 2000

local ESCAPES = { t = "\t", n = "\n", r = "\r", ["\\"] = "\\", ['"'] = '"' }

local function path_of(raw)
  raw = raw:gsub("\t$", "")
  if raw:sub(1, 1) == '"' then
    raw = raw:sub(2, -2):gsub("\\(%d%d%d)", function(n) return string.char(tonumber(n, 8)) end)
      :gsub("\\(.)", ESCAPES)
  end
  return raw
end

local function clean(text)
  if #text > M.WIDEST then
    local cut = M.WIDEST
    while cut > 0 and (text:byte(cut + 1) or 0) >= 128 and text:byte(cut + 1) < 192 do cut = cut - 1 end
    text = text:sub(1, cut) .. " …"
  end
  return (text:gsub("\r$", ""):gsub("\t", "    "):gsub("%c", " "))
end

local function pair(hunk)
  local lines, i = hunk.lines, 1
  while i <= #lines do
    local from = i
    while lines[i] and lines[i].sign == "-" do i = i + 1 end
    local middle = i
    while lines[i] and lines[i].sign == "+" do i = i + 1 end
    local gone, came = middle - from, i - middle
    if gone == came and gone <= M.PAIRS then
      for k = 0, gone - 1 do
        lines[from + k].pair, lines[middle + k].pair = lines[middle + k], lines[from + k]
      end
    end
    if i == from then i = i + 1 end
  end
end

local function header(file, line)
  local from = line:match("^%-%-%- (.*)$")
  local to = line:match("^%+%+%+ (.*)$")
  if from or to then
    local path = path_of(from or to)
    if path ~= "/dev/null" then file.path = path:gsub("^[ab]/", "") end
  elseif line:find("^rename from ") then
    file.status, file.from = "renamed", path_of(line:sub(13))
  elseif line:find("^rename to ") then
    file.path = path_of(line:sub(11))
  elseif line:find("^new file mode") then
    file.status = "new"
  elseif line:find("^deleted file mode") then
    file.status = "deleted"
  elseif line:find("^old mode") then
    file.mode = line:sub(10)
  elseif line:find("^new mode") and file.mode then
    file.mode = file.mode .. " → " .. line:sub(10)
  elseif line:find("^Binary files ") then
    file.binary = true
  end
end

local function body(file, hunk, line)
  local width = hunk.parents
  local prefix = line:sub(1, width)
  local sign = prefix:find("-", 1, true) and "-" or prefix:find("+", 1, true) and "+" or " "
  local row = { kind = "line", sign = sign, text = clean(line:sub(width + 1)), file = file, hunk = hunk,
    at = #hunk.lines + 1 }
  if sign ~= "+" then
    row.old, hunk.old_at, hunk.old_left = hunk.old_at, hunk.old_at + 1, hunk.old_left - 1
  end
  if sign ~= "-" then
    row.new, hunk.new_at, hunk.new_left = hunk.new_at, hunk.new_at + 1, hunk.new_left - 1
  end
  if sign == "+" then file.added = file.added + 1 end
  if sign == "-" then file.deleted = file.deleted + 1 end
  hunk.lines[row.at] = row
end

function M.parse(patch)
  local files, file, hunk = {}, nil, nil
  if patch ~= "" and patch:sub(-1) ~= "\n" then patch = patch .. "\n" end
  for line in patch:gmatch("([^\n]*)\n") do
    local combined = hunk and hunk.parents > 1
    local inside = hunk and (combined or hunk.old_left > 0 or hunk.new_left > 0)
    if line:find("^diff %-%-") and (combined or not inside) then
      local raw = line:match(' "?b/(.*)$') and (line:match(' ("b/.*")$') or line:match(" (b/.*)$"))
        or line:match("^diff %-%-%w+ (.*)$") or line
      file = { path = path_of(raw):gsub("^b/", ""), status = "changed", hunks = {}, added = 0, deleted = 0, raw = {} }
      if line:find("^diff %-%-c") then file.status = "conflict" end
      files[#files + 1], hunk = file, nil
    elseif file and line:find("^\\ ") then
      if hunk and hunk.lines[#hunk.lines] then hunk.lines[#hunk.lines].bare_end = true end
    elseif inside then
      body(file, hunk, line)
    elseif file then
      local marks, old, olds, new, news, context = line:match("^(@@+) %-(%d+),?(%d*).* %+(%d+),?(%d*) @@+ ?(.*)$")
      if marks then
        hunk = { parents = #marks - 1, lines = {}, context = clean(context),
          old = tonumber(old), new = tonumber(new),
          old_left = tonumber(olds) or 1, new_left = tonumber(news) or 1 }
        hunk.old_at, hunk.new_at = hunk.old, hunk.new
        file.hunks[#file.hunks + 1] = hunk
      else
        header(file, line)
      end
    end
    if file then file.raw[#file.raw + 1] = line end
  end
  for _, f in ipairs(files) do
    f.signature, f.raw = table.concat(f.raw, "\n"), nil
    f.large = f.added + f.deleted > M.LARGE
    for _, h in ipairs(f.hunks) do pair(h) end
  end
  table.sort(files, function(a, b) return a.path < b.path end)
  return files
end

local function plain_note(file)
  if file.binary then return "Binary file, not shown" end
  if file.status == "new" then return "Empty file" end
  if file.status == "deleted" then return "Was an empty file" end
  if file.status == "renamed" then return "Moved from " .. (file.from or "elsewhere"):gsub("%c", " ") .. ", with no changes inside" end
  if file.mode then return "File mode " .. file.mode end
  return "No lines to show"
end

function M.layout(files, folded)
  local rows, stops = {}, {}
  local function stop(file, first, header_only)
    stops[#stops + 1] = { file = file, first = first, last = first, header = header_only,
      line = rows[first].new or rows[first].old or 0 }
    return #stops
  end
  for _, file in ipairs(files) do
    local head = { kind = "file", file = file, folded = folded(file) }
    rows[#rows + 1] = head
    file.row, file.digits = #rows, 1
    if head.folded or #file.hunks == 0 then
      head.stop = stop(file, #rows, true)
      if not head.folded then rows[#rows + 1] = { kind = "note", text = plain_note(file), file = file } end
    else
      local ended = 1
      for _, hunk in ipairs(file.hunks) do
        local hidden = hunk.new - ended
        if hidden > 0 and file.status ~= "new" and file.status ~= "deleted" then
          rows[#rows + 1] = { kind = "gap", count = hidden, context = hunk.context, file = file }
        end
        ended = hunk.new_at
        file.digits = math.max(file.digits, #tostring(hunk.old_at), #tostring(hunk.new_at))
        local current
        for _, line in ipairs(hunk.lines) do
          rows[#rows + 1] = line
          if line.sign == " " then
            current = nil
          else
            current = current or stop(file, #rows)
            stops[current].last = #rows
          end
          line.stop = current
        end
      end
    end
    if not head.folded then rows[#rows + 1] = { kind = "blank", file = file } end
  end
  if #rows > 0 and rows[#rows].kind == "blank" then rows[#rows] = nil end
  return rows, stops
end

local function word(byte)
  return byte and (byte >= 128 or byte == 95 or (byte >= 48 and byte <= 57) or (byte >= 65 and byte <= 90)
    or (byte >= 97 and byte <= 122))
end

function M.changed(a, b)
  if a == b or a == "" or b == "" then return nil end
  local head, tail, short = 0, 0, math.min(#a, #b)
  while head < short and a:byte(head + 1) == b:byte(head + 1) do head = head + 1 end
  while tail < short - head and a:byte(#a - tail) == b:byte(#b - tail) do tail = tail + 1 end
  while head > 0 and word(a:byte(head)) and (word(a:byte(head + 1)) or word(b:byte(head + 1))) do head = head - 1 end
  while tail > 0 and word(a:byte(#a - tail + 1)) and (word(a:byte(#a - tail)) or word(b:byte(#b - tail))) do
    tail = tail - 1
  end
  local shared = #a:sub(1, head):gsub("%s", "") + #a:sub(#a - tail + 1):gsub("%s", "")
  if shared * 3 < math.min(#a:gsub("%s", ""), #b:gsub("%s", "")) then return nil end
  return { head + 1, #a - tail }
end

function M.locate(rows, path, line)
  local best, distance
  for i, row in ipairs(rows) do
    if row.file.path == path then
      local away = math.abs((row.new or row.old or 0) - (line or 0))
      if not distance or away < distance then best, distance = i, away end
    end
  end
  return best
end

function M.nearest(stops, path, line)
  local best, distance
  for i, s in ipairs(stops) do
    if s.file.path == path then
      local away = math.abs((s.line or 0) - (line or 0))
      if not distance or away < distance then best, distance = i, away end
    end
  end
  return best
end

return M
