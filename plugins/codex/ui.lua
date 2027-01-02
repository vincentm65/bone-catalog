-- A persistent override for every Codex provider, applied on the next request.
bone.cmd.create("fast", function(c)
  local arg = (c.args or ""):match("^%s*(.-)%s*$"):lower()
  if arg ~= "" and arg ~= "on" and arg ~= "off" then
    return bone.notify("usage: /fast [on|off]", "error")
  end
  local enabled = arg == "on" or (arg == "" and not bone.settings.get("codex.fast"))
  bone.settings.set("codex.fast", enabled, function(_, err)
    if err then
      return bone.notify("codex: " .. tostring(err), "error")
    end
    bone.notify("Codex fast mode " .. (enabled and "on (priority service tier)" or "off") .. "; applies to the next Codex request")
  end)
end, { desc = "toggle Codex fast mode; /fast on|off sets it explicitly" })

local function show_usage()
  bone.rpc.call("codex.usage", {}, function(u, err)
    if err or not u then return bone.notify(err and tostring(err) or "codex: usage request cancelled", err and "error") end
    -- One page for both frontends: a section per limit, a meter per window.
    local page = { kind = "column", { kind = "text", text = "Plan: " .. tostring(u.plan_type or "unknown"), tone = "accent", strong = true } }
    local function add(el) page[#page + 1] = el end
    for _, section in ipairs({ { "Codex", u.rate_limit }, { "Code review", u.code_review_rate_limit } }) do
      local title, limit = section[1], section[2]
      if type(limit) == "table" then
        local box = { kind = "section", title = title .. (limit.limit_reached and " — limit reached" or "") }
        for _, key in ipairs({ "primary_window", "secondary_window" }) do
          local w = limit[key]
          if type(w) == "table" then
            local seconds, used = tonumber(w.limit_window_seconds), tonumber(w.used_percent)
            local label = key == "primary_window" and "Primary window" or "Secondary window"
            if seconds then label = string.format("%g-%s window", seconds / (seconds >= 86400 and 86400 or 3600), seconds >= 86400 and "day" or "hour") end
            if used then
              local remaining = 100 - math.max(0, math.min(100, used))
              local tone = remaining <= 10 and "error" or (remaining <= 30 and "warning" or "accent")
              box[#box + 1] = { kind = "row", { kind = "text", text = label, strong = true },
                { kind = "meter", value = remaining / 100, label = string.format("%g%% remaining", remaining), tone = tone } }
            else
              box[#box + 1] = { kind = "row", { kind = "text", text = label, strong = true }, { kind = "text", text = "Usage unavailable", tone = "dim" } }
            end
            local reset = tonumber(w.reset_at) or (tonumber(w.reset_after_seconds) and os.time() + tonumber(w.reset_after_seconds))
            if reset then box[#box + 1] = { kind = "text", text = "Resets: " .. os.date("%Y-%m-%d %H:%M %Z", reset), tone = "dim" } end
          end
        end
        add(box)
      end
    end
    local c = type(u.credits) == "table" and u.credits or {}
    local balance = c.unlimited and "unlimited" or c.balance or (c.has_credits == false and "none")
    if balance then add({ kind = "section", { kind = "text", text = "Credits: " .. tostring(balance) } }) end
    if not u.rate_limit then add({ kind = "text", text = "Quota information is unavailable for this account.", tone = "dim" }) end
    bone.ui.pager(page, { title = "Codex usage" })
  end)
end
bone.cmd.create("codex-usage", show_usage, { desc = "show Codex plan usage and reset times" })

local host = bone.api_info().os
local showing = host ~= "android" and host ~= "ios"

local function limits_on()
  return showing and bone.settings.get("codex.status_limits") == true
end

local function tone_of(left)
  return left <= 10 and "ErrorMsg" or (left <= 30 and "WarningMsg" or "StatusLineDim")
end

local latest
local failed = false
local fetched_at = -math.huge

local function limit_spans()
  local limit = latest and type(latest.rate_limit) == "table" and latest.rate_limit or {}
  local out = {}
  for _, key in ipairs({ "primary_window", "secondary_window" }) do
    local w = limit[key]
    local seconds = type(w) == "table" and tonumber(w.limit_window_seconds)
    local used = type(w) == "table" and tonumber(w.used_percent)
    if seconds and used then
      local name = seconds == 604800 and "wk"
        or (seconds >= 86400 and string.format("%gd", seconds / 86400) or string.format("%gh", seconds / 3600))
      local left = 100 - math.max(0, math.min(100, used))
      out[#out + 1] = { #out == 0 and "Codex " or " ", "StatusLineDim" }
      out[#out + 1] = { string.format("%s %.0f%%", name, left), tone_of(left) }
    end
  end
  if #out == 0 then
    out[1] = { (latest or failed) and "Codex limits unavailable" or "Codex limits…", "StatusLineDim" }
  end
  return out
end

local function refresh_limits()
  if not limits_on() then return end
  fetched_at = os.time()
  bone.rpc.call("codex.usage", {}, function(u, err)
    if u then latest = u end
    failed = err ~= nil
    if failed then latest = nil end
    if bone.side == "gui" then bone.gui.invalidate() end
  end)
end

if bone.side == "gui" then
  bone.gui.slots.add("statusbar.right", { id = "codex-limits", order = 21, node = function()
    if not limits_on() then return nil end
    local row = { direction = "row", align = "center" }
    for _, span in ipairs(limit_spans()) do
      row[#row + 1] = { text = span[1], hl = span[2], size = 12, wrap = false }
    end
    return row
  end })
  bone.plugin.on_shutdown(function()
    showing = false
    bone.gui.slots.remove("statusbar.right", "codex-limits")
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
  if path == "" or path == "codex.status_limits" then refresh_limits() end
end)
bone.on("turn/finished", function()
  if os.time() - fetched_at >= 60 then refresh_limits() end
end)

local function poll()
  if not showing then return end
  refresh_limits()
  bone.defer(300000, poll)
end
poll()
