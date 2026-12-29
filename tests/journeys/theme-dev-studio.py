"""theme-dev-studio: a chat turn in the Dev Studio library, its command menu
(/menu) as it opens and searched for that chat, its model picker (/model) and
settings, help, catalog and plugin dialogs."""

from pathlib import Path

PACKAGES = ["dev-studio", "mcp", "subagent"]
SETTINGS = {
    "catalog": {"url": str(Path(__file__).resolve().parents[2])},
    "subagent": {"agents": {"reviewer": {"description": "Review patches"}}},
}
LIBRARY = "dev-studio"
FILES = {"sample.txt": "one\ntwo\n"}
MODEL = """
if req.messages[#req.messages].role == "user" then
  return { content = "Checking.", tool_calls = {
    { id = "read", name = "read_file", arguments = { path = "sample.txt" } },
  } }
end
return { content = "studio reply" }
"""


def play(u):
    u.type("first question")
    u.wait("studio reply")
    if u.front == "gui":
        u.wait("2 lines")
    u.snap("the first turn")
    u.type("/menu")
    u.wait("Search commands, settings and chats")
    u.wait("Change model")
    u.snap("the command menu")
    u.type("first q", enter=False)
    u.wait("Chats")
    u.wait_gone("Change model")
    u.snap("the chat found in the command menu")
    u.keys("Escape")
    u.wait_gone("Chats")
    u.type("/model")
    u.wait("Manage models")
    u.snap("the model picker")
    u.keys("Escape")
    u.wait_gone("Manage models")
    u.type("/config")
    u.wait("Models and providers")
    u.snap("the settings")
    if u.front == "gui":
        u.click("Light")
        u.snap("the settings in light")
        u.click("Dark")
        u.snap("the settings in dark")
    u.keys("Escape")
    u.wait_gone("Models and providers")

    for command, title, text in [
        ("help", "Help", "Commands"),
        ("mcp", "MCP servers", "No MCP servers"),
        ("subagents", "Subagents", "Review patches"),
        ("catalog", "Catalog", "Installed"),
    ]:
        u.type("/" + command)
        u.wait(("◆  " if u.front == "tui" else "") + title)
        u.wait(text)
        u.snap(command)
        if command == "subagents":
            u.keys("n")
            u.wait("New agent name")
            u.snap("plugin text entry")
            u.keys("Escape")
            u.wait_gone("New agent name")
        elif command == "catalog":
            u.keys("Enter")
            u.wait("permissions")
            u.wait("Installed")
            u.snap("catalog confirmation")
            u.keys("Escape", "Tab")
            u.wait("Dev Studio")
            u.snap("catalog libraries")
        u.keys("Escape")
        u.wait_gone(text)
