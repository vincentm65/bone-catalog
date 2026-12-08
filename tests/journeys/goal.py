"""goal: /goal starts an objective, the first reply carries no tag so the goal
continues once, and the reply to the continuation ends it with
<goal>done</goal>; the band goes and the chat says it is done."""

PACKAGES = ["goal"]
MODEL = '''
local last = req.messages[#req.messages]
if tostring(last.content):find("Continue the goal") then
  return { content = "all of it written <goal>done</goal>" }
end
return { content = "first half written" }
'''


def play(u):
    u.type("/goal write the haiku")
    u.wait("all of it written")
    u.wait("done")
    u.snap("the goal done after one continuation")
