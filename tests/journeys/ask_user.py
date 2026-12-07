"""ask_user: the model asks two questions in one call (a single choice, then a
multi-select), the user answers both with the keyboard, then cancels a
second ask with Escape; the model's reply says what came back (picked out of
the result, whose JSON keys come in any order)."""

PACKAGES = ["ask_user"]
MODEL = '''
local last = req.messages[#req.messages]
if last.role == "tool" then
  local c = tostring(last.content)
  if c:find('"cancelled":%s*true') then return { content = "got: cancelled" } end
  local picked = {}
  for v in c:gmatch('"value":%s*"([^"]+)"') do picked[#picked + 1] = v end
  for vs in c:gmatch('"values":%s*%[([^%]]*)%]') do
    for v in vs:gmatch('"([^"]+)"') do picked[#picked + 1] = v end
  end
  return { content = "got: " .. table.concat(picked, ", ") }
end
local qs = { { question = "Pick a color", options = { "red", "green", "blue" } } }
if last.content ~= "ask once" then
  qs[2] = { question = "Pick numbers", type = "multi_select", options = { "one", "two", "three" } }
end
return { content = "", tool_calls = { { id = "a" .. #req.messages, name = "ask_user", arguments = { questions = qs } } } }
'''


def play(u):
    u.type("ask me")
    u.wait("Pick a color")
    u.snap("the first question")
    u.keys("Down")
    u.snap("green highlighted")
    u.keys("Enter")
    u.wait("Pick numbers")
    u.snap("the second question")
    u.keys("Space", "Down", "Down", "Space")
    u.snap("one and three toggled")
    if u.front == "gui":
        u.click("Answer")
    else:
        u.keys("Enter")
    u.wait("got: green, one, three")
    u.snap("the answers back in the chat")
    u.type("ask once")
    u.wait("Pick a color")
    u.snap("asked again")
    u.keys("Escape")
    u.wait("got: cancelled")
    u.snap("cancelled")
