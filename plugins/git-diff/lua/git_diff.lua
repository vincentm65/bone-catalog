local M = {}

M.LARGE = 800
M.PAIRS = 40
M.WIDEST = 2000
M.LISTED = 200
M.MOST = 32 * 1024 * 1024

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

function M.before(a, b)
  local at = 1
  while true do
    local x, y = a:find("/", at, true), b:find("/", at, true)
    local p, q = a:sub(at, x and x - 1 or -1), b:sub(at, y and y - 1 or -1)
    if p ~= q or not x or not y then
      if (x ~= nil) ~= (y ~= nil) then return x ~= nil end
      return p < q
    end
    at = x + 1
  end
end

function M.tree(files, closed)
  local root, rows = { dirs = {}, named = {}, files = {} }, {}
  for _, file in ipairs(files) do
    local node, path = root, ""
    for name in file.path:gmatch("([^/]+)/") do
      path = path .. name .. "/"
      if not node.named[name] then
        node.named[name] = { path = path, name = name, dirs = {}, named = {}, files = {}, count = 0 }
        node.dirs[#node.dirs + 1] = node.named[name]
      end
      node = node.named[name]
      node.count = node.count + 1
    end
    node.files[#node.files + 1] = file
  end
  local function add(node, depth)
    for _, dir in ipairs(node.dirs) do
      local label = dir.name
      while #dir.files == 0 and #dir.dirs == 1 do
        dir = dir.dirs[1]
        label = label .. "/" .. dir.name
      end
      rows[#rows + 1] = { dir = dir.path, name = label, depth = depth, closed = closed[dir.path], count = dir.count }
      if not closed[dir.path] then add(dir, depth + 1) end
    end
    for _, file in ipairs(node.files) do
      rows[#rows + 1] = { file = file, name = file.path:match("[^/]+$") or file.path, depth = depth }
    end
  end
  add(root, 0)
  return rows
end

function M.tree_at(rows, path)
  local best
  for i, row in ipairs(rows) do
    if row.file and row.file.path == path or row.dir == path then return i end
    if row.closed and path:sub(1, #row.dir) == row.dir then best = i end
  end
  return best
end

local UNITS = { { 31536000, "y" }, { 2592000, "mo" }, { 604800, "w" }, { 86400, "d" }, { 3600, "h" }, { 60, "m" } }

function M.age(at, now)
  local gone = math.max(0, now - (tonumber(at) or now))
  for _, unit in ipairs(UNITS) do
    if gone >= unit[1] then return math.floor(gone / unit[1]) .. unit[2] .. " ago" end
  end
  return "just now"
end

function M.commits(text, info, name)
  local items, own, old = {}, {}, {}
  for line in text:gmatch("[^\n]+") do
    local group, rev, short, at, author, subject = line:match("^(%a+)\t(%x+)\t(%x+)\t(%d+)\t([^\t]*)\t(.*)$")
    if group then
      local list = group == "new" and own or old
      list[#list + 1] = { kind = "commit", key = rev, ref = rev, short = short, at = at, author = clean(author), subject = clean(subject) }
    end
  end
  local count = tonumber(info.count) or 0
  if count > 0 then
    items[1] = { head = "Only on " .. name .. ", not in " .. info.base }
    items[2] = { kind = "since", key = "since", base = info.base, count = count, edits = tonumber(info.edits) or 0 }
    for _, item in ipairs(own) do
      item.own = true
      items[#items + 1] = item
    end
    if #own < count then items[#items + 1] = { head = (count - #own) .. " more not listed" } end
  end
  if #old > 0 then
    if info.base then items[#items + 1] = { head = "Already in " .. info.base } end
    for _, item in ipairs(old) do items[#items + 1] = item end
    if #old >= M.LISTED then items[#items + 1] = { head = "Older commits are not listed" } end
  end
  return items
end

function M.branches(text)
  local here, there, by, items = {}, {}, {}, {}
  for line in text:gmatch("[^\n]+") do
    local ref, mark, link, at, subject = line:match("^ref\t([^\t]+)\t([^\t]*)\t([^\t]*)\t(%d*)\t(.*)$")
    if ref and link == "" then
      local item = { kind = "branch", key = ref, ref = ref, name = ref:gsub("^refs/%a+/", ""), current = mark == "*", at = at,
        subject = clean(subject) }
      by[ref] = item
      local list = ref:find("^refs/heads/") and here or there
      if item.current then table.insert(list, 1, item) else list[#list + 1] = item end
    end
    local counted, behind, ahead = line:match("^count\t([^\t]+)\t(%d+)\t(%d+)$")
    if counted and by[counted] then by[counted].behind, by[counted].ahead = tonumber(behind), tonumber(ahead) end
  end
  for _, part in ipairs({ { "On this computer", here }, { "On the remote, as of the last fetch", there } }) do
    if #part[2] > 0 then items[#items + 1] = { head = part[1] } end
    for _, item in ipairs(part[2]) do items[#items + 1] = item end
  end
  return items
end

function M.cut(patch)
  local first, last
  for at in patch:gmatch("\n()diff %-%-") do first, last = first or at, at end
  if last and last ~= first then return patch:sub(1, last - 1) end
  return patch:match("^.*\n") or patch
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
  table.sort(files, function(a, b) return M.before(a.path, b.path) end)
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
