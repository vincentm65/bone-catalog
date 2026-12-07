-- Desktop presentation. Show the prediction in the composer's native input:
-- as its placeholder while empty, and as ghost text after a matching prefix.
-- Tab and Escape still go through bone.ui.actions, so the suggestion never
-- takes focus or adds controls above the composer.
local core = require("prompt_suggestions")

local function prompt_focused()
  local keymap = bone.keymap
  if type(keymap) == "table" and type(keymap.current) == "function" and keymap.current() == "popup" then
    return false
  end
  local panel = bone.ui and bone.ui.panel
  if type(panel) == "table" and type(panel.focused) == "function" and panel.focused() then
    return false
  end
  if type(bone.gui.focused) == "function" and bone.gui.focused() then return false end
  return true
end

local function visible_ctx()
  local ctx = bone.prompt.info()
  ctx.focused = prompt_focused()
  return ctx
end

require("prompt_decorate").install(function(ctx)
  -- Another window's composer (ctx.focused false) shows that chat's
  -- draft. Only the composer with the keys gets a prediction, and it
  -- reads the live prompt because the composer's ctx has no cursor.
  if type(ctx) == "table" and ctx.focused == false then return nil end
  local current = visible_ctx()
  if current.text == "" and core.suffix(current) then
    return { { core.suggestion(current), "Placeholder" } }
  end
end, function()
  if type(bone.gui.invalidate) == "function" then bone.gui.invalidate() end
end)
