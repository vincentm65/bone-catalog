-- Run from the catalog root: luajit tests/subagent_restart_test.lua
-- After a reload or restart the plugin's memory is empty: the chat's
-- agents come back by name from its transcript, which keeps the old
-- messages after compacting. Nothing is read from a state file.
local tool, queued = nil, {}
local infos = {
  ["sess-a"] = { title = "Audit auth", owner = { session_id = "chat", call_id = "c1", name = "auth-audit" } },
  ["sess-b"] = { title = "Check billing", owner = { session_id = "chat", call_id = "c2", name = "billing" } },
}
local reads, made = 0, 0
local transcript = {
  { role = "user", content = "start a team" },
  { role = "assistant", tool_calls = { { id = "c1", name = "subagent" }, { id = "c2", name = "subagent" } } },
  { role = "tool", call_id = "c1", content = "Started auth-audit (session sess-a) on p/m. Its answer arrives later." },
  { role = "tool", call_id = "c2", content = "Started billing (session sess-b). Its answer arrives later." },
  -- From before 3.3.0: no session, so it can't be found.
  { role = "tool", call_id = "c0", content = "Started old-agent. Its answer arrives later." },
  -- Text that only looks like a start answer, not from a tool.
  { role = "user", content = "Started fake (session sess-a). hi" },
}
bone = {
  config = {},
  settings = { get = function() return nil end },
  hook = function() end,
  tool = { register = function(spec) tool = spec end },
  rpc = { register = function() end },
  sleep = function() return true end,
  session = {
    info = function(id)
      if not infos[id] then error("no session " .. id) end
      return infos[id]
    end,
    messages = function(id)
      if id ~= "chat" then return {} end
      reads = reads + 1
      return transcript
    end,
    create = function()
      made = made + 1
      return { session_id = made == 1 and "sess-new" or ("sess-new" .. made) }
    end,
  },
  queue = { add = function(id, text) queued[#queued + 1] = { to = id, text = text } end },
}
dofile("plugins/subagent/core.lua")
local ctx = { session_id = "chat", call_id = "m1" }

-- list shows the team read back from the transcript.
local listed = tool.run({ list = true }, ctx)
assert(listed:find("auth-audit", 1, true) and listed:find("billing", 1, true), listed)
assert(not listed:find("old-agent", 1, true) and not listed:find("fake", 1, true), listed)

-- Messaging by name reaches the old session, as more work for it.
local result = tool.run({ to = "billing", prompt = "also check refunds" }, ctx)
assert(result and result:match("^Started billing %(session sess%-b%)"), tostring(result))
assert(queued[1].to == "sess-b" and queued[1].text == "also check refunds", queued[1].text)

-- A new agent can't take an old agent's name, and its start answer names its session.
result = tool.run({ name = "auth-audit", prompt = "another audit" }, ctx)
assert(result and result:match("^Started auth%-audit%-2 %(session sess%-new%)"), tostring(result))

-- An agent from before 3.3.0 is not found.
local none, err = tool.run({ to = "old-agent", prompt = "hi" }, ctx)
assert(none == nil and err:find("no agent or chat old-agent", 1, true), tostring(err))

-- The transcript is read once per load.
assert(reads == 1, "read " .. reads .. " times")

-- More than list_max agents: all of them are listed.
for i = 1, 15 do tool.run({ name = "crew", prompt = "task " .. i }, ctx) end
listed = tool.run({ list = true }, ctx)
assert(listed:find("crew-15", 1, true) and not listed:find("not shown", 1, true), listed)
print("subagent restart tests passed")
