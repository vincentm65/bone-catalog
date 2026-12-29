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
    panel = { focus = function() end, open = function(spec)
      panel = { spec = spec, opened = true }
      function panel:is_open() return self.opened end
      function panel:update(value) self.size = value.size end
      function panel:info() return {} end
      function panel:focus() end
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
local function ended(job, result) job.opts.on_exit(result) end
local function finish()
  local job = last()
  write(root .. "-job", job.cmd)
  local env = ""
  for name, value in pairs(job.opts.env) do env = env .. " " .. name .. "=" .. quote(value) end
  os.execute("cd " .. quote(job.opts.cwd) .. " && env" .. env .. " bash " .. quote(root .. "-job") .. " >" .. quote(root .. "-out")
    .. " 2>" .. quote(root .. "-err") .. "; echo $? >" .. quote(root .. "-code"))
  ended(job, { state = "exited", code = tonumber(read(root .. "-code")), stdout = read(root .. "-out"), stderr = read(root .. "-err") })
end
local function screen()
  local out = {}
  for i, line in ipairs(panel.spec.render({ width = 100, height = 40 })) do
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
eq(panel.spec.size, 0.4); assert(shows("Reading changes"))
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
press("s"); finish(); assert(shows("No main branch to compare with") and shows("trunk"))
shell("git branch -m main; git stash -q; git checkout -qb topic")
write(root .. "/committed", "on the branch\n")
shell("git add committed; git commit -qm work")
local clean = state()
press("r"); finish(); assert(shows("topic vs main") and shows("on the branch") and shows("fresh"))
eq(state(), clean, "the repository after a branch read")
shell("git update-ref refs/remotes/origin/main HEAD")
press("r"); finish(); assert(shows("topic vs origin/main") and not shows("on the branch"), "the closest main branch")
shell("git checkout -q main; git update-ref -d refs/remotes/origin/main")
press("r"); finish(); assert(shows("No main branch to compare with"))
shell("git update-ref refs/remotes/origin/main HEAD; git add 'new file'; git commit -qm more")
press("r"); finish(); assert(shows("main vs origin/main") and shows("fresh"), "commits not pushed")
shell("git checkout -q --detach")
press("r"); finish(); assert(shows("detached at"))
shell("git checkout -q main; git reset -q HEAD~1; git stash pop -q --index")
press("s"); finish(); assert(shows("main") and not shows(" vs "))

press("g"); press("p"); press("p")
eq(notices[#notices], "That was the first change")
press("v"); assert(shows("1/2 reviewed") and shows("▸ new file") and not shows("fresh"))
press("a"); eq(inserted, "tracked:1 ", "the next file's change")
write(root .. "/new file", "fresher\n")
press("r"); finish(); assert(shows("fresher") and shows("2 files"), "a reviewed file that changed opens again")
press("z"); assert(shows("▸ new file") and shows("▸ tracked"))
eq(click(line_of("new file")), true); assert(shows("▾ new file") and shows("▸ tracked"))
press("z"); press("z"); press("f"); press("a"); eq(inserted, "tracked:1 tracked:1 ")
press("w"); eq(panel.size, 0.85); press("w"); eq(panel.size, 0.4)
eq(click(1, 8), true); eq(last().opts.env.SCOPE, "2"); finish()
press("s"); press("s"); press("s"); finish(); eq(last().opts.env.SCOPE, "1")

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
press("r"); ended(last(), { state = "exited", code = 0, truncated = true }); eq(last().opts.env.NEW_FILES, "0")
ended(last(), { state = "exited", code = 0, stdout = "root /x\ndiff --git a/a b/a\n@@ -1 +1 @@\n-x\n+y\n" })
assert(shows("New files are left out"))
press("r"); ended(last(), { state = "exited", code = 0, truncated = true })
ended(last(), { state = "exited", code = 0, truncated = true }); assert(shows("over 4 MB"))

press("r")
local closed = last()
press("q"); eq(closed.cancelled, true); eq(panel:is_open(), false)
ended(closed, { state = "exited", code = 0, stdout = "" })
bone.ui.show_changes(); eq(panel:is_open(), true, "the change counter opens the view")
shutdown(); eq(last().cancelled, true); eq(bone.ui.show_changes, nil)

eq(os.execute("rm -rf " .. quote(root) .. " " .. quote(root) .. "-*"), 0)
print("git-diff: parsing, layout, scopes, review, refresh and lifecycle passed")
