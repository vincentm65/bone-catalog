-- Standalone mocks; run from catalog root: luajit tests/files_refresh_test.lua
-- The live refresh's baseline is the folder as the tree read it. A file made
-- after that read shows at the first look (2 s later). A folder that does not
-- change is not read again: a read starts the sizes job, which counts reads.
package.path = "plugins/files/lua/?.lua;plugins/files/lua/?/init.lua;" .. package.path

local fs, jobs, timers, cmds = {}, {}, {}, {}
local clock = 0 -- ms

-- Anything not stubbed below: a table that is callable and takes any key.
local function deep()
  return setmetatable({}, {
    __index = function(t, k) local v = deep() rawset(t, k, v) return v end,
    __call = function() return deep() end,
  })
end

local panel = setmetatable({ is_open = function() return true end },
  { __index = function() return function() end end })

bone = setmetatable({
  has_capability = function() return false end,
  settings = { get = function() return nil end },
  fs = { list = function(dir)
    local list = fs[dir]
    if not list then return nil, "no such folder" end
    local copy = {}
    for i, e in ipairs(list) do copy[i] = e end
    return copy
  end },
  job = { start = function(_, opts)
    jobs[#jobs + 1] = { name = opts and opts.name }
    return deep()
  end },
  state = { load = function() return nil end, save = function() end },
  now = function() return clock end,
  defer = function(ms, fn) timers[#timers + 1] = { at = clock + ms, fn = fn } end,
  cmd = { create = function(name, fn) cmds[name] = fn end },
  ui = { panel = { open = function() return panel end, get = function() return nil end,
    close = function() end }, views = {} },
  chat = { session = function() return nil end },
  api = { cwd = function() return "/work" end },
}, { __index = function(t, k) local v = deep() rawset(t, k, v) return v end })

local function entry(name, kind, size)
  return { name = name, type = kind, size = size, modified = 1 }
end

-- Run the timers due within `ms` of the fake clock, in order.
local function advance(ms)
  local stop = clock + ms
  while true do
    local best
    for i, t in ipairs(timers) do
      if t.at <= stop and (not best or t.at < timers[best].at) then best = i end
    end
    if not best then break end
    local t = table.remove(timers, best)
    clock = math.max(clock, t.at)
    t.fn()
  end
  clock = stop
end

-- Reads of a folder: each one starts the sizes job (a folder with files).
local function reads()
  local n = 0
  for _, j in ipairs(jobs) do
    if j.name == "files: sizes" then n = n + 1 end
  end
  return n
end

dofile("plugins/files/ui.lua")

fs["/work"] = { entry("notes.txt", "file", 34) }
cmds.files({ args = "" })
local opened = reads()
assert(opened >= 1, "opening the sidebar did not read the folder")

-- Another program makes a file after the read and before the first look.
table.insert(fs["/work"], entry("fresh.txt", "file", 20))
advance(2100)
assert(reads() == opened + 1, "a file made after the read was missed by the live refresh")

-- A folder that does not change is not read again.
local settled = reads()
advance(60000)
assert(reads() == settled, "an unchanged folder was read again: " .. (reads() - settled) .. " times in 60 s")

-- A file that grew is seen too.
fs["/work"][1] = entry("notes.txt", "file", 2049)
advance(2100)
assert(reads() == settled + 1, "a file that grew was missed by the live refresh")

print("files_refresh_test: ok")
