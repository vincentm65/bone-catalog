"""ask_user: the model asks four questions in one form (a choice with a
recommended option and a preview, a confirm, a number and an optional date).
The user answers them one at a time with the keyboard, skips the date, changes
the confirm from the review and sends; then a second form is cancelled with
Escape. The model's reply says what came back."""

PACKAGES = ["ask_user"]
MODEL = '''
local last = req.messages[#req.messages]
if last.role == "tool" then
  local c = tostring(last.content)
  if c:find('"cancelled":%s*true') then return { content = "got: cancelled" } end
  local picked = {}
  for v in c:gmatch('"value":%s*"?([^",}%s]+)') do picked[#picked + 1] = v end
  local _, skipped = c:gsub('"skipped":%s*true', "")
  return { content = "got: " .. table.concat(picked, ", ") .. " skipped " .. skipped }
end
local qs = {
  { question = "Pick a color", options = { "red", { label = "green", recommended = true, preview = "```lua\\nlocal color = 'green'\\n```" }, "blue" } },
  { question = "Proceed now?", type = "confirm", default = false },
  { question = "How many", type = "number", min = 1, max = 5 },
  { question = "When", type = "date", optional = true },
}
if last.content == "ask once" then qs = { qs[1] } end
return { content = "", tool_calls = { { id = "a" .. #req.messages, name = "ask_user", arguments = { questions = qs } } } }
'''


def play(u):
    u.type("ask me")
    u.wait("Pick a color")
    u.wait("local color")
    u.snap("the form, green recommended with its preview")
    u.keys("Down")
    u.snap("blue highlighted, no preview")
    u.keys("Enter")
    u.wait("Question 2 of 4")
    u.snap("the confirm")
    u.keys("y")
    u.wait("Question 3 of 4")
    u.keys("9", "Enter")
    u.wait("At most 5")
    u.snap("a number out of range")
    u.keys("BSpace", "3", "Enter")
    u.wait("Question 4 of 4")
    u.snap("the optional date")
    u.keys("Enter")
    u.wait("Review your answers")
    u.snap("the review")
    u.keys("2")
    u.wait("Question 2 of 4")
    u.keys("n")
    u.wait("Review your answers")
    u.snap("the review after changing the confirm")
    u.keys("Enter")
    u.wait("got: blue, false, 3 skipped 1")
    u.wait("Worked for")
    u.snap("the answers back in the chat")
    u.type("ask once")
    u.wait("Pick a color")
    u.snap("asked again")
    u.type("purple", enter=False)
    u.wait("purple")
    u.snap("typing goes to the own answer row")
    u.keys("Escape")
    u.wait("got: cancelled")
    u.wait_for(lambda: u.screen().count("Worked for") >= 2, "the second turn's footer")
    u.snap("cancelled")
