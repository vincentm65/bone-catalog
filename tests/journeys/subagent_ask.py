"""subagent + ask_user: main starts an agent, which calls ask_user whether or not
it was offered. Only main may ask the user (subagent 3.4.1): the agent's call
is denied and points it at main, and the agent finishes. Before, the agent
waited for good on a question the main chat never showed (only "waiting for
you"), so this journey times out on subagent 3.4.0. The agent's answer says
whether ask_user was offered and what the call returned, and main repeats it."""

PACKAGES = ["subagent", "ask_user"]
MODEL = '''
local first, last = "", req.messages[#req.messages]
for _, m in ipairs(req.messages) do
  if m.role == "user" then first = tostring(m.content) break end
end
if first:find("CHILD-TASK", 1, true) then
  local offered = "no"
  for _, t in ipairs(req.tools or {}) do
    if t.name == "ask_user" then offered = "yes" end
  end
  if last.role == "tool" then
    local c = tostring(last.content):gsub("%s+", " ")
    return { content = "agent: ask_user offered " .. offered .. "; the call said: " .. c:sub(1, 48) }
  end
  return { content = "", tool_calls = { { id = "ask1", name = "ask_user", arguments = {
    questions = { { question = "Agent asks: pick a size", options = { "small", "large" } } } } } } }
end
if last.role == "user" and last.content == "delegate" then
  return { content = "", tool_calls = { { id = "sa1", name = "subagent", arguments = {
    name = "picker", task = "pick a size", prompt = "CHILD-TASK pick a size" } } } }
end
if last.role == "tool" then return { content = "main: started the agent" } end
return { content = "main heard: " .. (tostring(last.content):match("agent: [^\\n]*") or "?") }
'''


def play(u):
    u.type("delegate")
    u.wait("main heard", 30)
    u.snap("main heard back from the agent")
