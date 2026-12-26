local M = {}

function M.changes(rows)
  local out, cur, old, new = {}, nil, 0, 0
  for i, r in ipairs(rows or {}) do
    if r.sign == "-" or r.sign == "+" then
      if not cur then
        cur = { first = i, last = i, old = old + 1, new = new + 1, gone = {}, came = {} }
        out[#out + 1] = cur
      end
      cur.last = i
      if r.sign == "-" then
        cur.gone[#cur.gone + 1], old = r.text, r.old
      else
        cur.came[#cur.came + 1], new = r.text, r.new
      end
    else
      cur = nil
      if r.sign == " " then old, new = r.old, r.new end
    end
  end
  return out
end

function M.parse(diff)
  local out, cur = { head = {}, hunks = {}, new_file = false }, nil
  for line in tostring(diff or ""):gmatch("([^\n]*)\n") do
    local o, on, n, nn = line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
    if o then
      cur = { old = tonumber(o), olds = on == "" and 1 or tonumber(on),
        new = tonumber(n), news = nn == "" and 1 or tonumber(nn), lines = {} }
      out.hunks[#out.hunks + 1] = cur
    elseif cur then
      cur.lines[#cur.lines + 1] = line
    elseif line:find("^diff %-%-git ") or line:find("^%-%-%- ") or line:find("^%+%+%+ ") then
      out.head[#out.head + 1] = line
    elseif line:find("^new file mode") then
      out.new_file = true
    end
  end
  return out
end

function M.touching(diff, side, at, count)
  local out = {}
  for _, h in ipairs(diff and diff.hunks or {}) do
    local n = h[side .. "s"]
    local from = n == 0 and h[side] + 1 or h[side]
    if from <= at + count and at <= from + n then out[#out + 1] = h end
  end
  return out
end

function M.patch(diff, hunks, reverse)
  local out, moved = {}, 0
  for _, line in ipairs(diff.head) do out[#out + 1] = line end
  for _, h in ipairs(hunks) do
    local from, gone, came = h.old, h.olds, h.news
    if reverse then from, gone, came = h.new, h.news, h.olds end
    local before = (gone == 0 and from or from - 1) + moved
    out[#out + 1] = string.format("@@ -%d,%d +%d,%d @@", from, gone, came == 0 and before or before + 1, came)
    for _, line in ipairs(h.lines) do
      if reverse then line = line:gsub("^[+-]", { ["+"] = "-", ["-"] = "+" }) end
      out[#out + 1] = line
    end
    moved = moved + came - gone
  end
  return table.concat(out, "\n") .. "\n"
end

function M.counts(out, root)
  local counts = {}
  local cut = ("\0" .. out):find("%z\n") or 1
  for entry in out:sub(1, cut - 1):gmatch("[^%z]+") do
    local added, removed, path = entry:match("^([%d-]+)\t([%d-]+)\t(.+)$")
    if path then
      counts[root .. "/" .. path] = { added = tonumber(added), removed = tonumber(removed), binary = added == "-" }
    end
  end
  for line in out:sub(cut + 1):gmatch("[^\n]+") do
    local path, n = line:match("^(.*):(%d+)$")
    if path and path ~= "/dev/null" then counts[root .. "/" .. path] = { added = tonumber(n), removed = 0 } end
  end
  return counts
end

return M
