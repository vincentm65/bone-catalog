package.path = "plugins/git-diff/lua/?.lua;" .. package.path
local diff = require("git_diff")

local function eq(got, want, what)
  if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local one = diff.parse("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -2,2 +3,2 @@ top\n context\n-line 3\n+line three\n\\ No newline at end of file\n")
local lines = one[1].hunks[1].lines
eq(#one, 1); eq(#lines, 3)
eq(lines[1].old, 2); eq(lines[1].new, 3)
eq(lines[2].old, 3); eq(lines[2].sign, "-"); eq(lines[2].pair, lines[3])
eq(lines[3].new, 4); eq(lines[3].sign, "+"); eq(lines[3].bare_end, true)
eq(#diff.parse(""), 0)

local dashes = diff.parse("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1 +1 @@\n--- a/x\n+++ b/y\n")[1]
eq(dashes.path, "a", "a removed line that looks like a header"); eq(dashes.added, 1); eq(dashes.deleted, 1)

for _, case in ipairs({
  { "diff --git a/b/foo b/b/foo\ndeleted file mode 100644\n--- a/b/foo\n+++ /dev/null\n", "b/foo", "deleted" },
  { 'diff --git "a/sp ace" "b/sp ace"\n+++ "b/sp ace"\n', "sp ace", "changed" },
  { 'diff --git "a/\\303\\251" "b/\\303\\251"\nnew file mode 100644\n', "é", "new" },
  { "diff --git a/a b/b\nsimilarity index 100%\nrename from a\nrename to b\n", "b", "renamed" },
}) do
  local file = diff.parse(case[1])[1]
  eq(file.path, case[2]); eq(file.status, case[3], case[2])
end

local conflict = diff.parse("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1 +1 @@\n-x\n+y\n"
  .. "diff --cc c\nindex 1,2..0\n--- a/c\n+++ b/c\n@@@ -1,1 -1,1 +1,3 @@@\n++<<<<<<< HEAD\n +ours\n")
eq(#conflict, 2); eq(conflict[1].added, 1); eq(conflict[2].path, "c"); eq(conflict[2].status, "conflict"); eq(conflict[2].added, 2)

local range = diff.changed("line 3", "line three")
eq(range[1], 6); eq(range[2], 6)
eq(diff.changed("abc", "xyz"), nil, "lines with nothing in common")

local function none() return false end
local rows, stops = diff.layout(one, none)
eq(rows[2].kind, "gap"); eq(rows[2].count, 2); eq(rows[2].context, "top")
eq(#stops, 1); eq(stops[1].first, 4); eq(stops[1].last, 5)
eq(rows[diff.locate(rows, "a", 4)].new, 4); eq(diff.nearest(stops, "a", 9), 1); eq(diff.nearest(stops, "b", 1), nil)
rows, stops = diff.layout(one, function() return true end)
eq(#rows, 1); eq(stops[1].header, true, "a folded file is one stop")
rows = diff.layout(diff.parse("diff --git a/a b/b\nrename from a\nrename to b\n"), none)
eq(rows[2].text, "Moved from a, with no changes inside")
rows = diff.layout(diff.parse("diff --git a/a b/a\nBinary files a/a and b/a differ\n"), none)
eq(rows[2].text, "Binary file, not shown")
eq(diff.parse("diff --git a/a b/a\n@@ -0,0 +1,801 @@\n" .. ("+x\n"):rep(801))[1].large, true)

eq(diff.before("b/a", "a"), true, "folders before files"); eq(diff.before("a/b", "a/c"), true); eq(diff.before("a", "a"), false)
local files = { { path = "a/b/one" }, { path = "a/b/two" }, { path = "top" } }
local tree = diff.tree(files, {})
eq(#tree, 4); eq(tree[1].name, "a/b"); eq(tree[1].dir, "a/b/"); eq(tree[2].depth, 1); eq(tree[4].name, "top")
tree = diff.tree(files, { ["a/b/"] = true })
eq(#tree, 2); eq(tree[1].count, 2); eq(diff.tree_at(tree, "a/b/two"), 1, "a file in a closed folder")
eq(diff.age(100, 100), "just now"); eq(diff.age(0, 7200), "2h ago"); eq(diff.age(0, 86400 * 3), "3d ago")

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local root = os.tmpname()
os.remove(root)
eq(os.execute("mkdir -p " .. quote(root)), 0)
local function read(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end
local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end
local function shell(cmd)
  eq(os.execute("cd " .. quote(root) .. " && ( " .. cmd .. " ) >" .. quote(root .. "-out") .. " 2>&1"), 0, cmd)
  return read(root .. "-out")
end

local focus
local session = { cwd = root, session_id = "one" }
local commands, events, jobs, timers, notices, keys, inserted, shutdown, panel = {}, {}, {}, {}, {}, {}, "", nil, nil
bone = {
  api = { cwd = function() return root end },
  chat = { session = function() return session end },
  has_capability = function() return false end,
  cmd = { create = function(name, fn) commands[name] = fn end },
  keymap = { set = function(key, action) keys[key] = action end },
  on = function(name, fn) events[name] = fn end,
  notify = function(text) notices[#notices + 1] = text end,
  defer = function(_, fn) timers[#timers + 1] = fn end,
  plugin = { on_shutdown = function(fn) shutdown = fn end },
  hl = { get = function() return { fg = "#808080", bg = "#202020" } end, set = function() end },
  prompt = { get = function() return inserted end, insert = function(text) inserted = inserted .. text end },
  text = {
    width = function(s) return select(2, s:gsub("[^\128-\191]", "")) end,
    clip = function(spans) return spans end,
    wrap = function(spans) return { spans } end,
  },
  ui = {
    geometry = function() return { leaves = { { x = 0, width = 300 } } } end,
    markdown = function() error("no colors here") end,
    refresh_in = function() end,
    select = function(items, opts) opts.on_choice(items[#items]) end,
    panel = { focus = function(id) focus = id end, focused = function() return focus end, open = function(spec)
      panel = { spec = spec, opened = true }
      function panel:is_open() return self.opened end
      function panel:update(value) self.size = value.size end
      function panel:info() return {} end
      function panel:focus() focus = "git-diff" end
      panel:focus()
      function panel:close()
        self.opened = false
        self.spec.on_close()
      end
      return panel
    end },
  },
  job = { start = function(cmd, opts)
    local job = { cmd = cmd, opts = opts }
    function job:cancel() self.cancelled = true end
    jobs[#jobs + 1] = job
    return job
  end },
}

local function last() return jobs[#jobs] end
local function ended(job, result)
  if result.stdout then job.opts.on_stdout(result.stdout, job) end
  if result.stderr then job.opts.on_stderr(result.stderr, job) end
  job.opts.on_exit(result)
end
local function finish()
  local job = last()
  write(root .. "-job", job.cmd)
  local env = ""
  for name, value in pairs(job.opts.env) do env = env .. " " .. name .. "=" .. quote(value) end
  os.execute("cd " .. quote(job.opts.cwd) .. " && env" .. env .. " bash " .. quote(root .. "-job") .. " >" .. quote(root .. "-out")
    .. " 2>" .. quote(root .. "-err") .. "; echo $? >" .. quote(root .. "-code"))
  ended(job, { state = "exited", code = tonumber(read(root .. "-code")), stdout = read(root .. "-out"), stderr = read(root .. "-err") })
end
local function screen(height)
  local out = {}
  for i, line in ipairs(panel.spec.render({ width = 100, height = height or 40, focused = focus == "git-diff" })) do
    local text = ""
    for _, span in ipairs(type(line) == "table" and line or { { line } }) do text = text .. span[1] end
    out[i] = text
  end
  return table.concat(out, "\n"), out
end
local function shows(text) return screen():find(text, 1, true) ~= nil end
local function press(key) panel.spec.keys[key]() end
local function line_of(text)
  local _, out = screen()
  for i, line in ipairs(out) do if line:find(text, 1, true) then return i end end
  error("not on screen: " .. text)
end
local function click(line, col)
  return events.mouse({ panel = "git-diff", action = "down", button = "left", panel_line = line, col = col or 5 })
end

dofile("plugins/git-diff/ui.lua")
eq(keys["ctrl+d"], "/diff")
commands.diff({ args = "" })
eq(panel.spec.size, 0.4); assert(shows("Reading from Git"))
finish(); assert(shows("not in a Git repository"))

shell("git init -q; git config user.email test@example.invalid; git config user.name Test")
write(root .. "/tracked", "before\n")
shell("git add tracked")
write(root .. "/new file", "fresh\n")
local function state() return shell("git status --porcelain; cksum .git/index; find .git/objects -type f | sort") end
local untouched = state()
press("r"); finish()
assert(shows("before") and shows("fresh"), "before the first commit")
eq(state(), untouched, "the repository after a read")

shell("git commit -qm initial")
write(root .. "/tracked", "staged\n")
shell("git add tracked")
write(root .. "/tracked", "unstaged\n")
press("r"); assert(shows("fresh"), "the old view stays until Git answers")
finish(); assert(shows("before") and shows("unstaged") and shows("fresh"))
press("s"); finish(); assert(shows("staged") and shows("unstaged") and shows("fresh") and not shows("before"))
press("s"); finish(); assert(shows("before") and not shows("unstaged") and not shows("fresh"))
shell("git branch -m trunk")
press("2"); finish(); assert(shows("Commits on trunk") and shows("initial") and not shows("Only on"))
shell("git branch -m main; git stash -q; git checkout -qb topic")
write(root .. "/committed", "on the branch\n")
shell("git add committed; git commit -qm work")
local clean = state()
press("r"); finish()
assert(shows("Only on topic, not in main") and shows("Whole branch in one diff: 1 commit and 1 uncommitted file") and shows("Already in main"))
press("g"); press("enter"); finish()
assert(shows("Everything on topic since main") and shows("on the branch") and shows("fresh"))
eq(state(), clean, "the repository after a branch read")
shell("git update-ref refs/remotes/origin/main HEAD")
press("r"); finish(); assert(shows("since origin/main") and not shows("on the branch"), "the closest main branch")
press("esc"); finish(); assert(shows("Already in origin/main") and not shows("Only on"))
press("g"); press("enter"); eq(last().opts.env.KIND, "commit"); finish()
assert(shows("‹ Back") and shows("work · Test") and shows("on the branch") and not shows("fresh"))
press("a"); assert(inserted:find("^committed:1 in commit %x+ $"), inserted)
inserted = ""
press("esc"); finish(); assert(shows("Commits on topic"))
press("3"); finish()
assert(shows("● topic") and shows("you are here") and shows("1 ahead") and shows("origin/main") and shows("compared with main"))
press("down"); press("enter"); eq(last().opts.env.REF, "refs/heads/main"); finish()
assert(shows("Commits on main") and shows("initial"))
press("left"); finish(); assert(shows("compared with main"))
press("a"); eq(inserted, "branch main ")
inserted = ""
press("?"); assert(shows("next, previous change") and not shows("you are here"))
press("esc"); assert(shows("you are here"), "esc closes only the help")
shell("git checkout -q --detach")
press("r"); finish(); assert(shows("on detached at"))
shell("git checkout -q main; git update-ref -d refs/remotes/origin/main; git stash pop -q --index")
press("1"); finish(); assert(shows("● Staged"), "the scope is kept")
press("s"); finish(); assert(shows("● All") and shows("on main"))

press("g"); press("p"); press("p")
eq(notices[#notices], "That was the first change")
press("v"); assert(shows("1/2 reviewed") and shows("▸ new file") and not shows("fresh"))
press("a"); eq(inserted, "tracked:1 ", "the next file's change")
write(root .. "/new file", "fresher\n")
press("r"); finish(); assert(shows("fresher") and shows("2 files"), "a reviewed file that changed opens again")
press("z"); assert(shows("▸ new file") and shows("▸ tracked"))
eq(click(line_of("▸ new file"), 40), true); assert(shows("▾ new file") and shows("▸ tracked"))
press("z"); press("z"); press("/"); press("a"); eq(inserted, "tracked:1 tracked:1 ")
press("w"); eq(panel.size, 0.85); press("w"); eq(panel.size, 0.4)
eq(click(2, 12), true); eq(last().opts.env.KIND, "unstaged"); finish()
press("s"); press("s"); finish(); eq(last().opts.env.KIND, "all")
eq(click(1, 20), true); finish(); assert(shows("Commits on main"))
eq(click(line_of("initial"), 14), true); finish(); assert(shows("‹ Back"))
eq(click(2, 4), true); finish(); assert(shows("Commits on main"))
eq(click(1, 3), true); finish()

local count = #jobs
events["turn/finished"]({ session_id = "other" }); eq(#timers, 0)
events["tool/finished"]({ session_id = "one" }); events["turn/finished"]({ session_id = "one" }); eq(#timers, 1)
table.remove(timers)(); eq(#jobs, count + 1)
press("r"); press("r"); eq(#jobs, count + 1)
finish(); eq(#jobs, count + 2, "one more read after those asked for meanwhile"); finish()

press("r")
local stale = last()
session = { cwd = root .. "/other", session_id = "two" }
events["chat/shown"]({}); eq(stale.cancelled, true); eq(last().opts.cwd, session.cwd)
ended(stale, { state = "exited", code = 0, stdout = "root /x\ndiff --git a/STALE b/STALE\n" }); assert(not shows("STALE"))

ended(last(), { state = "timed_out", timed_out = true }); eq(last().opts.env.NEW_FILES, "0")
ended(last(), { state = "timed_out", timed_out = true }); assert(shows("Git took too long"))
press("r"); ended(last(), { state = "timed_out", timed_out = true }); eq(last().opts.env.NEW_FILES, "0")
ended(last(), { state = "exited", code = 0, stdout = "root /x\ndiff --git a/a b/a\n@@ -1 +1 @@\n-x\n+y\n" })
assert(shows("New files are left out"))

local function patch(name, lines)
  return ("diff --git a/%s b/%s\n@@ -0,0 +1,%d @@\n"):format(name, name, lines) .. ("+" .. ("x"):rep(99) .. "\n"):rep(lines)
end
eq(diff.cut("root /x\n" .. patch("a", 2) .. patch("b", 2):sub(1, 60)), "root /x\n" .. patch("a", 2), "only whole files are kept")
eq(#diff.parse(diff.cut("root /x\n" .. patch("a", 4):sub(1, -5))), 1, "a single file that is cut")
press("r"); ended(last(), { state = "exited", code = 0, stdout = "root /x\n" .. patch("first", 60000) .. patch("second", 3) })
assert(shows("first") and shows("+60000") and shows("enter to open") and shows("second") and shows("xxx"), "over 4 MB of changes")
local most = diff.MOST
diff.MOST = 5000
press("r"); ended(last(), { state = "cancelled", stdout = "root /x\n" .. patch("first", 30) .. patch("second", 40) })
eq(last().cancelled, true); assert(shows("first") and not shows("second") and shows("left out"), "more than fits")
diff.MOST = most

press("r")
local long = "root /x\n"
for i = 1, 30 do
  long = long .. ("diff --git a/d%02d/f b/d%02d/f\n@@ -0,0 +1,40 @@\n"):format(i, i)
  for n = 1, 40 do long = long .. "+line " .. n .. " of " .. i .. "\n" end
end
ended(last(), { state = "exited", code = 0, stdout = long })
press("g")
local function wheel(way, col) return events.mouse({ panel = "git-diff", action = "wheel", button = way, panel_line = 8, col = col }) end
local function at(line, text)
  local _, out = screen(21)
  assert(out[line]:find(text, 1, true), "line " .. line .. ": " .. out[line])
end
at(6, "line 1 of 1"); at(5, "d01/")
for _ = 1, 5 do eq(wheel("down", 60), true) end
at(6, "line 15 of 1"); at(5, "d01/f"); at(5, "d01/")
wheel("up", 60); at(6, "line 12 of 1")
wheel("down", 5); at(6, "d03/"); at(6, "line 12 of 1")
press("tab"); press("down"); press("down"); at(5, "▾ d02/f")
press("enter"); press("tab"); press("left"); press("left"); assert(shows("▸ d02/"), "a closed folder")
press("right"); assert(shows("▾ d02/"))
press("f"); assert(shows("Show files") and not shows("▾ d02/ ")); press("f"); assert(shows("Hide files"))
press("esc"); press("end"); screen(); assert(shows("line 40 of 30") and shows("100%"))
press("c"); assert(shows("Expand all") and not shows("line 40 of 30"))
press("c"); assert(shows("Collapse all"))
press("g"); screen(20)
for _ = 1, 500 do wheel("down", 60) end
assert(shows("change 30 of 30 · 100%"), "the last change at the end")
press("c"); assert(shows("file 30 of 30"), "collapsed files are counted as files"); press("c")
press("esc"); assert(shows("Typing goes to the prompt"))
commands.diff({ args = "" }); eq(panel:is_open(), true, "ctrl+d comes back from the prompt"); assert(not shows("Typing goes to the prompt"))
press("c"); press("g"); press("enter"); assert(shows("Expand all"), "one open file does not turn it into Collapse all")
press("c"); assert(shows("Collapse all") and shows("change 1 of 30"))
press("end"); press("g"); press("n"); assert(shows("change 2 of 30"), "keys pressed before the next draw")
press("g"); screen(20)
for _ = 1, 20 do wheel("down", 60) end
press("n"); assert(shows("change 3 of 30"), "the next change after a scroll that is not drawn yet")

press("r")
local closed = last()
press("q"); eq(closed.cancelled, true); eq(panel:is_open(), false)
ended(closed, { state = "exited", code = 0, stdout = "" })
bone.ui.show_changes(); eq(panel:is_open(), true, "the change counter opens the view")
shutdown(); eq(last().cancelled, true); eq(bone.ui.show_changes, nil)

eq(os.execute("rm -rf " .. quote(root) .. " " .. quote(root) .. "-*"), 0)
print("git-diff: parsing, tree, commits, branches, scopes, wheel, review, refresh and lifecycle passed")
