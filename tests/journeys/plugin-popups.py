"""plugin-popups: the subagent, mcp, usage and context plugins under bone's own
library, which has no settings pages for plugins: each command opens the
plugin's popup."""

PACKAGES = ["mcp", "subagent", "usage", "context"]
SETTINGS = {"subagent": {"agents": {"reviewer": {"description": "Review patches"}}}}
MODEL = 'return { content = "plain reply" }'


def play(u):
    u.type("first question")
    u.wait("plain reply")
    for command, text in [
        ("subagents reviewer", "Review patches"),
        ("mcp", "No MCP servers"),
        ("usage", "Usage"),
        ("context", "LARGEST MESSAGES" if u.front == "gui" else "Largest messages"),
    ]:
        u.type("/" + command)
        u.wait(text)
        assert "Models and providers" not in u.screen(), u.screen()
        u.snap(command)
        u.keys("Escape")
        u.wait_gone(text)
