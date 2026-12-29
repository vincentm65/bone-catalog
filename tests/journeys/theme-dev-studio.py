"""theme-dev-studio: a chat turn in the Dev Studio library, its command menu
(/menu) as it opens and searched for that chat, its model picker (/model), and
its settings with the help, catalog and plugin pages inside them."""

from pathlib import Path

PACKAGES = ["dev-studio", "mcp", "subagent", "usage", "context"]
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

    for command, text in [
        ("help", "/attach"),
        ("mcp", "No servers yet"),
        ("subagents reviewer", "Allowed tools"),
        ("usage", "Tokens per day"),
        ("context", "Largest messages"),
        ("catalog", "Search the catalog"),
    ]:
        u.type("/" + command)
        u.wait("Models and providers")
        u.wait(text)
        u.snap(command)
        if command == "subagents reviewer":
            u.keys("n")
            u.wait("New agent name")
            u.snap("plugin text entry")
            u.keys("Escape")
            u.wait_gone("New agent name")
        elif command == "catalog":
            u.wait("Ask User")
            u.keys("2")
            u.wait("Dev Studio")
            u.snap("catalog libraries")
        u.keys("Escape")
        u.wait_gone("Models and providers")

    u.type("/subagents")
    u.wait("Agents that bone can hand work to.")
    u.keys("End", "Space")
    u.wait_gone("Agents that bone can hand work to.")
    u.snap("the subagent plugin turned off")
    u.keys("Escape")
    u.wait_gone("Models and providers")
    u.type("/config")
    u.wait("Models and providers")
    sidebar = "\n".join(line.split("│")[0] for line in u.screen().splitlines())
    assert "Subagents" not in sidebar, u.screen()
    assert "MCP servers" in sidebar, u.screen()
    u.snap("the settings without the subagent page")
