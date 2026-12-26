package.path = "plugins/files/lua/?.lua;plugins/files/lua/?/init.lua;" .. package.path

local review = require("files.review")

local function eq(got, want, what)
  if got ~= want then
    error(("%s: got %s, want %s"):format(what, tostring(got), tostring(want)), 2)
  end
end

local p = assert(io.popen("mktemp -d /tmp/files-review-test.XXXXXX"))
local root = p:read("*l")
p:close()
assert(root and root:find("^/tmp/files%-review%-test%."), "no temporary folder")

local ENV = "GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t "
  .. "GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t"

local function write(path, body)
  local f = assert(io.open(path, "wb"))
  f:write(body)
  f:close()
end

local function sh(cmd)
  write(root .. "/.git-test.sh", "export " .. ENV .. "\ncd '" .. root .. "/work' || exit 1\n" .. cmd .. "\n")
  local out = assert(io.popen("sh '" .. root .. "/.git-test.sh' 2>&1; printf '\\n%s' $?"))
  local all = out:read("*a")
  out:close()
  local body, code = all:match("^(.*)\n(%d+)$")
  return body, tonumber(code)
end

local function diff(cached, name)
  return review.parse((sh("git --no-pager diff --no-color --src-prefix=a/ --dst-prefix=b/ -U0 "
    .. (cached and "--cached " or "") .. "-- '" .. name .. "'")))
end

local function apply(patch)
  write(root .. "/patch", patch)
  local out, code = sh("git apply --cached --unidiff-zero --whitespace=nowarn - < ../patch")
  eq(code, 0, "git apply took the patch (" .. out .. ")\n" .. patch)
end

local function index(name) return (sh("git show ':" .. name .. "'")) end

local function run()
  local rows = {
    { sign = " ", old = 1, new = 1, text = "a" },
    { sign = "-", old = 2, text = "b" },
    { sign = "+", new = 2, text = "B" },
    { sign = "+", new = 3, text = "B2" },
    { sign = " ", old = 3, new = 4, text = "c" },
    { sign = "-", old = 4, text = "d" },
    { sign = "~" },
    { sign = "+", new = 9, text = "z" },
  }
  local list = review.changes(rows)
  eq(#list, 3, "changes: a run of signs is one change")
  eq(list[1].first .. "-" .. list[1].last, "2-4", "changes: the rows of the first")
  eq(list[1].old .. "," .. list[1].new, "2,2", "changes: where the first starts")
  eq(table.concat(list[1].gone, "|") .. ">" .. table.concat(list[1].came, "|"), "b>B|B2", "changes: its lines")
  eq(list[2].new .. ":" .. #list[2].came, "5:0", "changes: lines taken out sit before the next line")
  eq(#review.changes(nil), 0, "changes: nothing to read")

  assert(os.execute("mkdir '" .. root .. "/work'"))
  local work = root .. "/work"
  local before = {}
  for i = 1, 20 do before[i] = "line " .. i end
  local old = table.concat(before, "\n") .. "\n"
  sh("git init -q .")

  write(work .. "/first.txt", "one\ntwo\n")
  sh("git add first.txt")
  local COUNT = 'base=HEAD; git rev-parse -q --verify HEAD >/dev/null || base=$(git hash-object -t tree /dev/null)\n'
    .. 'git --no-pager diff --no-ext-diff --numstat -z --no-renames "$base"\necho\n'
    .. 'git ls-files --others --exclude-standard -z | xargs -0 grep -IHc "" -- /dev/null'
  eq(review.counts((sh(COUNT)), "/r")["/r/first.txt"].added, 2, "counts: before the first commit")

  write(work .. "/a b.txt", old)
  write(work .. "/end.txt", "x\ny")
  sh("git add . && git commit -qm one")

  local now = {}
  for i = 1, 20 do now[#now + 1] = i ~= 10 and (i == 15 and "LINE 15" or before[i]) or nil end
  table.insert(now, 3, "added")
  table.insert(now, 4, "-- added")
  write(work .. "/a b.txt", table.concat(now, "\n") .. "\n")

  local d = diff(false, "a b.txt")
  eq(#d.hunks, 3, "parse: one hunk for each change")
  eq(#d.head, 3, "parse: the lines git apply needs")
  eq(d.new_file, false, "parse: a file that was there")
  eq(#review.touching(d, "new", 3, 2), 1, "touching: the lines added")
  eq(review.touching(d, "new", 3, 2)[1], d.hunks[1], "touching: that hunk")
  eq(review.touching(d, "new", 12, 0)[1], d.hunks[2], "touching: where lines were taken out")
  eq(#review.touching(d, "new", 7, 1), 0, "touching: a line that did not change")
  eq(#review.touching(nil, "new", 1, 1), 0, "touching: no diff yet")

  local function staged_only(i, want)
    apply(review.patch(d, { d.hunks[i] }))
    eq(index("a b.txt"), want, "patch: only change " .. i .. " is staged")
    local held = diff(true, "a b.txt")
    eq(#held.hunks, 1, "one change staged")
    apply(review.patch(held, held.hunks, true))
    eq(index("a b.txt"), old, "patch: and change " .. i .. " is unstaged")
  end
  staged_only(1, (old:gsub("line 3\n", "added\n-- added\nline 3\n")))
  staged_only(2, (old:gsub("line 10\n", "")))
  staged_only(3, (old:gsub("line 15\n", "LINE 15\n")))

  apply(review.patch(d, { d.hunks[1], d.hunks[3] }))
  local held = diff(true, "a b.txt")
  eq(#held.hunks, 2, "patch: two at once")
  apply(review.patch(held, { held.hunks[2] }, true))
  eq(index("a b.txt"), (old:gsub("line 3\n", "added\n-- added\nline 3\n")), "patch: the later of two is unstaged alone")

  write(work .. "/end.txt", "x\nY\n")
  local e = diff(false, "end.txt")
  apply(review.patch(e, e.hunks))
  eq(index("end.txt"), "x\nY\n", "patch: a last line with no newline")
  e = diff(true, "end.txt")
  apply(review.patch(e, e.hunks, true))
  eq(index("end.txt"), "x\ny", "patch: and back")

  write(work .. "/new.txt", "1\n2\n3\n")
  write(work .. "/bin.dat", "\0\1\2")
  sh("git add bin.dat")
  sh("git add -N new.txt")
  eq(diff(false, "new.txt").new_file, true, "parse: a new file")
  sh("git rm -q --cached new.txt")
  local counts = review.counts((sh(COUNT)), "/r")
  eq(counts["/r/a b.txt"].added .. "/" .. counts["/r/a b.txt"].removed, "3/2", "counts: a changed file")
  eq(counts["/r/new.txt"].added, 3, "counts: a file Git does not track")
  eq(counts["/r/bin.dat"].binary, true, "counts: a binary")
  eq(counts["/r//dev/null"], nil, "counts: not the file grep is given")
  eq(next(review.counts("", "/r")), nil, "counts: nothing to read")
end

local ok, why = xpcall(run, debug.traceback)
os.execute("rm -rf '" .. root .. "'")
if not ok then error(why, 0) end
print("files_review_test: ok")
