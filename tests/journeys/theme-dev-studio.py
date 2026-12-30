"""theme-dev-studio: a chat turn in the Dev Studio library, its command menu
(/menu) as it opens and searched for that chat, its model picker (/model), and
its settings with the help, catalog and plugin pages inside them. In the
desktop app also the Config button of the chat sidebar and the way back. In the
terminal also the Config tab of the chat sidebar, and the pages that are a list
beside its details, with a plugin that has no version."""

from pathlib import Path

PACKAGES = ["dev-studio", "mcp", "subagent", "usage", "context"]
SETTINGS = {
    "catalog": {"url": str(Path(__file__).resolve().parents[2])},
    "subagent": {"agents": {"reviewer": {"description": "Review patches"}}},
}
LIBRARY = "dev-studio"
FILES = {
    "sample.txt": "one\ntwo\n",
    "../.bone/plugins/plain/ui/init.lua": "",
}
MODEL = """
if req.messages[#req.messages].role == "user" then
  return { content = "Checking.", tool_calls = {
    { id = "read", name = "read_file", arguments = { path = "sample.txt" } },
  } }
end
return { content = "studio reply" }
"""


def play(u):
    chats = "CHATS" if u.front == "tui" else "Chats"
    u.type("first question")
    u.wait("studio reply")
    u.snap("the first turn")
    u.type("/menu")
    u.wait("Search commands, settings and chats")
    u.wait("Change model")
    u.snap("the command menu")
    u.type("first q", enter=False)
    u.wait(chats)
    u.wait_gone("Change model")
    u.snap("the chat found in the command menu")
    u.keys("Escape")
    u.wait_gone(chats)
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
        ("context", "Tool costs"),
        ("catalog", "Search the catalog"),
    ]:
        # In the terminal the two dashboards take the whole width.
        full = u.front == "tui" and command in ("usage", "context")
        page = "← menu" if full else "Models and providers"
        u.type("/" + command)
        u.wait(page)
        u.wait("Context window" if full and command == "context" else text)
        u.snap(command)
        if command == "subagents reviewer":
            u.keys("n")
            u.wait("New agent name")
            u.snap("plugin text entry")
            u.keys("Escape")
            u.wait_gone("New agent name")
        elif command == "usage" and u.front == "gui":
            u.keys("Left")
            u.wait("Tokens per hour")
            u.keys("w")
            u.wait("Tokens per day")
            u.keys("t", "C-u")
            u.type("2026-12-22..2026-12-23", enter=False)
            u.wait("2026-12-22..2026-12-23")
            u.snap("the dates while typing them")
            u.keys("Enter")
            u.wait("No requests in this period")
        elif command == "context" and u.front == "gui":
            u.keys("Tab")
            u.wait("What the last request sent")
            u.snap("the last request")
        elif command == "catalog":
            u.wait("Ask User")
            u.keys("2")
            u.wait("Dev Studio")
            u.snap("catalog libraries")
        u.keys("Escape")
        u.wait_gone(page)

    if u.front == "tui":
        # The terminal's panes: the list of pages, the page, its detail.
        u.type("/config")
        u.wait("→/enter open")
        u.keys("Home")
        u.wait("How bone looks on this computer.")
        u.keys("Down")
        u.wait("How messages, reasoning and tool calls are shown.")
        u.snap("the next page in the sidebar")
        u.keys("Up")
        u.wait("How bone looks on this computer.")
        u.keys("Right")
        u.wait("← menu")
        u.keys("Left")
        u.wait("→/enter open")
        u.keys("Escape")
        u.wait_gone("Models and providers")
        u.type("/plugins")
        u.wait("→ details")
        u.wait("Check for updates")
        u.snap("the installed plugins beside their details")
        u.keys("Right")
        u.wait("← back")
        u.keys("Escape")
        u.wait("→ details")
        u.keys("Escape")
        u.wait_gone("Models and providers")
        u.type("/plugins")
        u.wait("→ details")
        u.keys("/")
        u.type("plain", enter=False)
        u.wait_gone("Context window (tokens)")
        u.wait("Enabled")
        u.snap("a plugin without a version")
        u.keys("Escape")
        u.wait("Context window (tokens)")
        u.keys("Escape")
        u.wait_gone("Models and providers")
        u.type("/config")
        u.wait("→/enter open")
        u.keys("Home", "Down", "Down")
        u.wait("Reasoning effort")
        u.snap("the providers beside their details")
        u.keys("Escape")
        u.wait_gone("Models and providers")
        u.type("/catalog")
        u.wait("→ details")
        u.keys("/")
        u.type("zzqzz")
        u.wait("No matches")
        u.keys("Enter", "Enter")
        u.snap("a catalog search without a match")
        u.keys("Escape")
        u.wait_gone("No matches")
        u.keys("Right")
        u.wait("← back")
        u.snap("the catalog detail")
        u.keys("Escape")
        u.wait("→ details")
        u.keys("Left")
        u.wait("→/enter open")
        u.keys("Escape")
        u.wait_gone("Models and providers")

    if u.front == "tui":
        u.keys("C-o")
        u.wait("Processes")
        u.wait("Config")
        u.snap("the chat sidebar")
        u.keys("Tab")
        u.wait("tab config")
        u.keys("Tab")
        u.wait("Models and providers")
        u.wait("→/enter open")
        u.snap("settings from the Config tab")
        u.keys("Escape")
        u.wait_gone("Models and providers")
        u.wait("Processes")
        u.keys("C-o")
        u.wait_gone("Processes")
        u.type("/conf", enter=False)
        u.wait("provider and model, plugins")
        u.snap("the command list")
        u.keys("Escape", "C-u")
        u.wait_gone("provider and model, plugins")

    else:
        u.keys("C-o")
        u.wait("Processes")
        u.snap("the chat sidebar")
        u.click("Config")
        u.wait("Models and providers")
        u.snap("settings from the Config button")
        u.click("Processes")
        u.wait_gone("Models and providers")
        u.wait("Nothing running in the background")
        u.click("Config")
        u.wait("Models and providers")
        u.click("Chats")
        u.wait_gone("Models and providers")
        u.wait("Active")
        u.snap("back in the chats")
        u.keys("C-o")
        u.wait_gone("Processes")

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
