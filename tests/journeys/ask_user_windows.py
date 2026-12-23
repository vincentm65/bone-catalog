"""ask_user beside a terminal: a chat and a term terminal in two windows. Each
question shows once, in the chat that asks, and the terminal stays on screen:
with the chat on the left, with it on the right, and when the question comes
while the terminal has the keyboard."""

PACKAGES = ["windows", "term", "ask_user"]
MODEL = '''
local last, asked = req.messages[#req.messages], 0
for _, m in ipairs(req.messages) do if m.role == "tool" then asked = asked + 1 end end
if last.role == "tool" then return { content = "asked " .. asked .. " so far" } end
local options = ({ color = { "red", "teal" }, shape = { "round", "oblong" }, size = { "huge", "tiny" } })[last.content:match("^ask (%a+)")]
if not options then return { content = "hello back" } end
if options[2] == "tiny" then bone.sleep(1500) end
return { content = "", tool_calls = { { id = "a" .. #req.messages, name = "ask_user",
  arguments = { questions = { { question = "Which one?", options = options } } } } } }
'''


def asked(u, option, label):
    u.wait(option)
    u.snap(label)
    screen = u.screen()
    assert screen.count(option) == 1, "%s: the question shows %d times\n%s" % (label, screen.count(option), screen)
    assert "ready-42" in screen, "%s: the terminal is gone\n%s" % (label, screen)


def play(u):
    u.type("hello")
    u.wait("hello back")
    u.type("/term")
    u.snap("a terminal beside the chat")
    u.type("echo ready-$((40+2))")
    u.wait("ready-42")
    u.keys("M-w", "h")
    u.type("ask color")
    asked(u, "teal", "the chat on the left asks")
    u.keys("Escape")
    u.wait("asked 1 so far")
    u.keys("M-w", "L")
    u.type("ask shape")
    asked(u, "oblong", "the chat on the right asks")
    u.keys("Escape")
    u.wait("asked 2 so far")
    u.type("ask size")
    u.keys("M-w", "h")
    asked(u, "tiny", "asked while the terminal had the keyboard")
    u.keys("Enter")
    u.wait("asked 3 so far")
    u.keys("M-w", "h")
    u.type("echo again-$((1+1))")
    u.wait("again-2")
    u.snap("back in the terminal")
