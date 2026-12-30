local M = {}

local COMMANDS = {
  { "model", "Change model", "model" },
  { "new", "New chat", "compose", "Start fresh" },
  { "sessions", "Find a chat", "chat", "Search every chat" },
  { "config", "Settings", "gear", "Look, chat, tools and more" },
  { "compact", "Compact this chat", "compress", "Free up memory" },
  { "fork", "Fork this chat", "fork", "Try something else from here" },
  { "rename", "Rename this chat", "edit", "Give it another title" },
  { "archive", "Archive this chat", "archive", "Hide it from the list" },
  { "attach", "Attach files", "attach", "Send images with a message" },
  { "diff", "Review changes", "diff", "What changed in this folder" },
  { "recap", "Recap this chat", "clock", "A short summary so far" },
  { "usage", "Usage", "chart", "Tokens, models and tools" },
  { "catalog", "Plugin catalog", "layers", "Find and add plugins" },
  { "mcp", "MCP servers", "server", "Connect outside tools" },
  { "setup", "Add a provider", "plus", "Connect another model service" },
  { "gui", "Desktop library", "palette", "Switch how the app looks" },
  { "tui", "Terminal library", "palette", "Switch how the terminal looks" },
  { "term", "Open a terminal", "terminal" },
  { "update", "Update bone", "upload" },
  { "help", "Help", "question", "Commands and keys" },
  { "delete", "Delete this chat", "trash" },
}

local known = {}
for i, c in ipairs(COMMANDS) do known[c[1]] = { title = c[2], icon = c[3], note = c[4], at = i } end

local function current_model()
  local u = require("bone.usage").of((bone.chat.session() or {}).session_id)
  return u.model and u.model ~= "" and require("bone.models").pretty(u.model) or nil
end

local GROUPS = { [1] = "Quick actions", [5] = "This chat", [9] = "Workspace", [13] = "Customize", [19] = "Maintenance" }

local function commands()
  local out = {}
  for _, c in ipairs(require("bone.menu").commands()) do
    if c.name ~= "menu" then
      local k = known[c.name] or { at = math.huge }
      local title = k.title or (c.name:sub(1, 1):upper() .. c.name:sub(2):gsub("[-_]", " "))
      local note = c.name == "model" and current_model() or k.note or (c.desc:sub(1, 1):upper() .. c.desc:sub(2))
      out[#out + 1] = { section = "Commands", command = c.name, at = k.at,
        text = table.concat({ title, "/" .. c.name, table.concat(c.aliases, " ") }, " "),
        row = { title = title, note = note, icon = k.icon or "slash", key = "/" .. c.name } }
    end
  end
  table.sort(out, function(a, b)
    if a.at ~= b.at then return a.at < b.at end
    return a.row.title < b.row.title
  end)
  if not require("bone.keylabel").is_gui() then
    local group = "Quick actions"
    for _, it in ipairs(out) do
      group = GROUPS[it.at] or group
      it.section = it.at == math.huge and "More commands" or group
    end
  end
  return out
end

local function settings()
  local out = {}
  for _, it in ipairs(require("bone.config").index()) do
    out[#out + 1] = { section = "Settings", to = it.to, option = it.option, text = it.title .. (it.option and " " .. it.option or ""),
      row = { title = it.title, note = it.note, icon = it.icon, right = it.right, go = not it.right } }
  end
  return out
end

function M.open(only_settings)
  local chats = require("bone.chats")
  local fixed = only_settings and {} or commands()
  for _, it in ipairs(settings()) do fixed[#fixed + 1] = it end
  local picker = bone.ui.select(fixed, {
    title = only_settings and "Settings" or "Command menu",
    placeholder = only_settings and "Search settings" or "Search commands, settings and chats",
    place = { width = 620, height = 480, top = 130 },
    format = function(it) return it.text end,
    row = function(it) return it.row end,
    section = function(it) return it.section end,
    on_choice = function(it)
      if not it then return end
      if it.command then return bone.cmd("/" .. it.command) end
      if it.to then return require("bone.config").open(it.to, nil, it.option) end
      bone.api.open_session(it.chat)
    end,
  })
  if only_settings then return picker end
  chats.fetch_list(function(all)
    chats.fetch_stats(function(stats)
      local found, items = {}, { unpack(fixed) }
      for _, s in ipairs(all or {}) do
        if s.title and s.title ~= "" then
          found[#found + 1] = { section = "Chats", chat = s.session_id, at = chats.activity(s, stats),
            text = s.title .. " " .. chats.folder(s.cwd) }
          found[#found].row = { title = s.title, note = chats.folder(s.cwd), icon = "chat", right = chats.ago(found[#found].at) }
        end
      end
      table.sort(found, function(a, b) return a.at > b.at end)
      for _, it in ipairs(found) do items[#items + 1] = it end
      picker:set_items(items)
    end)
  end)
  return picker
end

return M
