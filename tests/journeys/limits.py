"""limits: Codex and Claude Code each put what is left of their plan's windows in
the status bar while their setting is on."""

PACKAGES = ["codex", "claude-code"]
SIZE = (150, 40)
CORE = '''
bone.rpc.register("codex.usage", function()
  return { plan_type = "plus", rate_limit = {
    primary_window = { used_percent = 25, limit_window_seconds = 18000 },
    secondary_window = { used_percent = 80, limit_window_seconds = 604800 } } }
end)
bone.rpc.register("claude-code.limits", function()
  return { plan = "pro", at = 1, info = { unifiedWindows = {
    five_hour = { utilization = 0.08, status = "allowed", resetsAt = 4000000000 },
    seven_day = { utilization = 0.95, status = "allowed", resetsAt = 4000000000 } } } }
end)
'''


def play(u):
    u.type("hello")
    u.wait("ok")
    u.snap("both off")
    u.call("settings/set", {"path": "claude-code.status_limits", "value": True})
    u.wait("wk 5%")
    u.snap("Claude on")
    u.call("settings/set", {"path": "codex.status_limits", "value": True})
    u.wait("wk 20%")
    u.snap("both on")
    u.call("settings/set", {"path": "claude-code.status_limits", "value": False})
    u.wait_gone("wk 5%")
    u.call("settings/set", {"path": "codex.status_limits", "value": False})
    u.wait_gone("wk 20%")
    u.snap("both off again")
