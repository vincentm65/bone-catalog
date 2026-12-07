-- Prompt decoration both frontends share: the prediction as the composer's
-- placeholder, as ghost text after a matching prefix, and Tab and Escape on
-- it. tui.lua and gui.lua call install() with their own placeholder rule.
local core = require("prompt_suggestions")

local M = {}
local show
local prompt, previous_placeholder, previous_highlight, previous_complete, previous_dismiss
local placeholder, highlight, complete, dismiss

-- Preserve the final UI supplied by the user's ui.lua or front file. Install
-- again at ready because user config runs after plugins and may replace it.
local function decorate()
  prompt = bone.ui.prompt or {}
  bone.ui.prompt = prompt
  if not placeholder or prompt.placeholder ~= placeholder then
    local old = prompt.placeholder
    previous_placeholder = old
    placeholder = function(ctx)
      local shown = show(ctx)
      if shown then return shown end
      if type(old) == "function" then return old(ctx) end
      return old
    end
    prompt.placeholder = placeholder
  end
  if not highlight or bone.ui.prompt_highlight ~= highlight then
    local old = bone.ui.prompt_highlight
    previous_highlight = old
    highlight = function(ctx)
      local original = old and old(ctx) or {}
      local marks = {}
      for key, value in pairs(original) do marks[key] = value end
      local rest = core.suffix(ctx)
      if rest and not marks.ghost then
        marks.ghost, marks.ghost_hl = rest, "Placeholder"
      end
      return marks
    end
    bone.ui.prompt_highlight = highlight
  end
  if not complete or bone.ui.actions.complete ~= complete then
    local old = bone.ui.actions.complete
    previous_complete = old
    complete = function()
      local ctx = bone.prompt.info()
      ctx.focused = true -- action is routed to the prompt, not to a popup or panel
      local rest = core.suffix(ctx)
      local visible = ctx.text == ""
      if rest and not visible and bone.ui.prompt_highlight then
        local marks = bone.ui.prompt_highlight(ctx) or {}
        visible = marks.ghost == rest
      end
      if rest and visible then return core.accept() end
      return old and old() or false
    end
    bone.ui.actions.complete = complete
  end
  if not dismiss or bone.ui.actions.dismiss ~= dismiss then
    local old = bone.ui.actions.dismiss
    previous_dismiss = old
    dismiss = function()
      -- Slash-menu and other UI handlers keep their precedence.
      if old and old() then return true end
      if core.pending() then
        core.clear()
        return true
      end
      return false
    end
    bone.ui.actions.dismiss = dismiss
  end
end

-- show(ctx): the placeholder for this prompt, or nil to keep the user's.
-- on_change: run when a prediction lands (the desktop app redraws on it).
function M.install(show_placeholder, on_change)
  show = show_placeholder
  core.on_change = on_change
  decorate()
  bone.on("ready", decorate)
  bone.plugin.on_shutdown(function()
    core.on_change = nil
    if prompt and prompt.placeholder == placeholder then prompt.placeholder = previous_placeholder end
    if bone.ui.prompt_highlight == highlight then bone.ui.prompt_highlight = previous_highlight end
    if bone.ui.actions.complete == complete then bone.ui.actions.complete = previous_complete end
    if bone.ui.actions.dismiss == dismiss then bone.ui.actions.dismiss = previous_dismiss end
  end)
end

return M
