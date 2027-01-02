-- /claude-usage: the Claude plan's usage windows, as the latest Claude Code
-- request reported them (every request does; none is made to ask).
local windows = { five_hour = "5-hour", seven_day = "Weekly", seven_day_opus = "Weekly Opus",
  seven_day_sonnet = "Weekly Sonnet" }
local order = { five_hour = 1, seven_day = 2, seven_day_opus = 3, seven_day_sonnet = 4 }

local function show_usage()
  bone.rpc.call("claude-code.limits", {}, function(u, err)
    if err or not u then return bone.notify(err and tostring(err) or "claude-code: usage request cancelled", err and "error") end
    local page = { kind = "column", { kind = "text", text = "Plan: " .. tostring(u.plan or "unknown"), tone = "accent", strong = true } }
    local info = type(u.info) == "table" and u.info or nil
    local spans = info and type(info.unifiedWindows) == "table" and info.unifiedWindows or {}
    local names = {}
    for name in pairs(spans) do names[#names + 1] = name end
    table.sort(names, function(a, b)
      local x, y = order[a] or 9, order[b] or 9
      return x < y or (x == y and a < b)
    end)
    for _, name in ipairs(names) do
      local w = spans[name]
      if type(w) == "table" then
        local row = { kind = "row", { kind = "text", text = windows[name] or name, strong = true } }
        local used = tonumber(w.utilization)
        if w.status == "rejected" then
          row[#row + 1] = { kind = "text", text = "limit reached", tone = "error" }
        elseif used then
          local left = 100 - math.max(0, math.min(100, used * 100))
          local tone = left <= 10 and "error" or (left <= 30 and "warning" or "accent")
          row[#row + 1] = { kind = "meter", value = left / 100, label = string.format("%.0f%% left", left), tone = tone }
        end
        local reset = tonumber(w.resetsAt)
        if reset then row[#row + 1] = { kind = "text", text = "resets " .. os.date("%a %H:%M", reset), tone = "dim" } end
        page[#page + 1] = row
      end
    end
    if info and info.isUsingOverage then
      page[#page + 1] = { kind = "text", text = "Using extra usage beyond the plan.", tone = "warning" }
    end
    if #names == 0 then
      page[#page + 1] = { kind = "text", text = "No usage reported yet; it arrives with the next Claude Code request.", tone = "dim" }
    elseif tonumber(u.at) then
      page[#page + 1] = { kind = "text", text = "As of the latest request, " .. os.date("%a %H:%M", tonumber(u.at)), tone = "dim" }
    end
    bone.ui.pager(page, { title = "Claude usage" })
  end)
end
bone.cmd.create("claude-usage", show_usage, { desc = "show Claude plan usage and reset times" })

local host = bone.api_info().os
local showing = host ~= "android" and host ~= "ios"

local function limits_on()
  return showing and bone.settings.get("claude-code.status_limits") == true
end

local function tone_of(left)
  return left <= 10 and "ErrorMsg" or (left <= 30 and "WarningMsg" or "StatusLineDim")
end

local latest

local function limit_spans()
  local info = latest and type(latest.info) == "table" and latest.info or {}
  local spans = type(info.unifiedWindows) == "table" and info.unifiedWindows or {}
  local out = {}
  for _, window in ipairs({ { "five_hour", "5h " }, { "seven_day", "wk " } }) do
    local w = spans[window[1]]
    local used = type(w) == "table" and (w.status == "rejected" and 1 or tonumber(w.utilization))
    if used then
      out[#out + 1] = { #out == 0 and "Claude " or " ", "StatusLineDim" }
      if (tonumber(w.resetsAt) or math.huge) <= os.time() then
        out[#out + 1] = { window[2] .. "reset", "StatusLineDim" }
      else
        local left = 100 - math.max(0, math.min(100, used * 100))
        out[#out + 1] = { string.format("%s%.0f%%", window[2], left), tone_of(left) }
      end
    end
  end
  if #out == 0 then out[1] = { "Claude limits: after the next request", "StatusLineDim" } end
  return out
end

local function refresh_limits()
  if not limits_on() then return end
  bone.rpc.call("claude-code.limits", {}, function(u)
    if u then latest = u end
    if bone.side == "gui" then bone.gui.invalidate() end
  end)
end

if bone.side == "gui" then
  bone.gui.slots.add("statusbar.right", { id = "claude-code-limits", order = 20, node = function()
    if not limits_on() then return nil end
    local row = { direction = "row", align = "center" }
    for _, span in ipairs(limit_spans()) do
      row[#row + 1] = { text = span[1], hl = span[2], size = 12, wrap = false }
    end
    return row
  end })
  bone.plugin.on_shutdown(function()
    showing = false
    bone.gui.slots.remove("statusbar.right", "claude-code-limits")
  end)
elseif bone.ui.statusline then
  local inner = bone.ui.statusline
  local function statusline(ctx)
    if not limits_on() then return inner(ctx) end
    local spans, width = limit_spans(), 2
    for _, span in ipairs(spans) do width = width + bone.strwidth(span[1]) end
    local room = (ctx.width or 0) - width
    if room < 40 then return inner(ctx) end
    local line = inner(setmetatable({ width = room }, { __index = ctx }))
    if type(line) ~= "table" then line = { line } end
    local out, stretches = {}, false
    for i, item in ipairs(line) do
      out[i] = item
      stretches = stretches or item == "%=" or (type(item) == "table" and item.fill ~= nil)
    end
    if not stretches then out[#out + 1] = "%=" end
    out[#out + 1] = { " ", "StatusLineDim" }
    for _, span in ipairs(spans) do out[#out + 1] = span end
    out[#out + 1] = { " ", "StatusLineDim" }
    return out
  end
  bone.ui.statusline = statusline
  bone.plugin.on_shutdown(function()
    showing = false
    if bone.ui.statusline == statusline then bone.ui.statusline = inner end
  end)
end

for _, event in ipairs({ "ready", "server/reconnected", "core/reloaded" }) do
  bone.on(event, function() refresh_limits() end)
end
bone.on("settings/changed", function(ev)
  local path = ev and ev.path or ""
  if path == "" or path == "claude-code.status_limits" then refresh_limits() end
end)
for _, event in ipairs({ "message/completed", "turn/finished" }) do
  bone.on(event, function() refresh_limits() end)
end
refresh_limits()
