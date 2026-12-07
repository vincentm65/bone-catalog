"""todo: the model keeps a checklist, the drawer shows it, /todo toggles it; in
the desktop app the collapsed drawer opens and closes with a click."""

PACKAGES = ["todo"]
MODEL = '''
local last = req.messages[#req.messages]
if last.role ~= "tool" then
  local done = last.content == "finish it"
  return { content = "", tool_calls = { { id = "t" .. #req.messages, name = "todo", arguments = {
    title = "Parser fixes", items = {
      { text = "inspect the parser", status = "completed" },
      { text = "fix the parser", status = done and "completed" or "in_progress" },
      { text = "add a test", status = done and "completed" or "pending" } } } } } }
end
return { content = "checklist updated" }
'''


def play(u):
    u.type("keep a checklist for this")
    u.wait("checklist updated")
    u.snap("the drawer after the model's todo call")
    if u.front == "gui":
        u.click("2 more")
        u.snap("the drawer opened")
        u.click("add a test")
        u.snap("the drawer closed again")
    u.type("/todo")
    u.snap("after /todo")
    u.type("/todo")
    u.snap("after /todo again")
    u.type("finish it")
    u.wait("checklist updated")
    u.snap("every item completed")
