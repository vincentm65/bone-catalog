"""prompt-suggestions: a reply finishes and the next prompt is predicted. It shows
in the empty composer (placeholder in the TUI and the desktop app), Tab puts it
in the draft, Enter sends it, the next prediction comes after that reply, and a
typed matching prefix shows the rest as ghost text until Escape dismisses it."""

PACKAGES = ["prompt-suggestions"]
MODEL = '''
local last = req.messages[#req.messages]
if last.content == "Predict my next prompt, or return nothing." then
  local prev = ""
  for i = #req.messages - 1, 1, -1 do
    if req.messages[i].role == "user" then
      prev = req.messages[i].content
      break
    end
  end
  return { content = prev == "fix the parser tests" and "add a test" or "fix the parser tests" }
end
if last.content == "fix the parser tests" then return { content = "finished it" } end
return { content = "noted" }
'''


def play(u):
    u.type("hello")
    u.wait("noted")
    u.wait("fix the parser tests")
    u.snap("a prediction after the reply, in the empty composer")
    u.keys("Tab")
    u.snap("Tab put it in the draft")
    u.keys("Enter")
    u.wait("finished it")
    u.wait("add a test")
    u.snap("the next prediction")
    u.type("add", enter=False)
    u.snap("a matching prefix shows the rest as ghost text")
    u.keys("Escape")
    u.snap("Escape dismissed it")
