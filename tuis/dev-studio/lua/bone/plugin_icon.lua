local ICONS = { { "titl", "chat" }, { "ask", "question" }, { "goal", "clock" }, { "diff", "diff" }, { "mcp", "server" },
  { "ssh", "server" }, { "phone", "phone" }, { "recap", "clock" }, { "cron", "clock" }, { "idle", "clock" }, { "usage", "chart" },
  { "context", "gauge" }, { "fork", "fork" }, { "subagent", "fork" }, { "agent", "model" }, { "codex", "model" }, { "claude", "model" }, { "grok", "model" },
  { "shell", "terminal" }, { "term", "terminal" }, { "file", "folder" }, { "search", "search" }, { "todo", "check" }, { "canvas", "edit" } }

return function(name)
  for _, it in ipairs(ICONS) do
    if name:find(it[1], 1, true) then return it[2] end
  end
  return "plug"
end
