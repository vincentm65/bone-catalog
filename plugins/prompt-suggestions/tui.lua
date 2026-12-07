-- Terminal prompt decoration only. Generation and cancellation live in
-- lua/prompt_suggestions.lua (loaded from ui.lua). This file must not run
-- in the GUI: it wraps bone.ui.prompt, which the desktop composer ignores.
local core = require("prompt_suggestions")
core.install()

require("prompt_decorate").install(function(ctx)
  if core.suffix(ctx) then return { { core.suggestion(ctx), "Placeholder" } } end
end)
