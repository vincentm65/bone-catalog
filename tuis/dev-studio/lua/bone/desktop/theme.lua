local M = {}

local graphite = require("bone.graphite")
local SCHEMES = { dark = "graphite", light = "graphite_light" }
local ASK = {
  linux = "gsettings get org.gnome.desktop.interface color-scheme",
  macos = "defaults read -g AppleInterfaceStyle",
  windows = "(Get-ItemProperty HKCU:/Software/Microsoft/Windows/CurrentVersion/Themes/Personalize).AppsUseLightTheme",
}

M.accents = graphite.accents

function M.active()
  local name = bone.api.colors_name()
  return name == SCHEMES.dark or name == SCHEMES.light
end

local function use(name)
  if not M.active() then return end
  bone.colorscheme(SCHEMES[name])
  bone.gui.invalidate()
end

local function system_theme(os, r)
  local out = r and r.stdout or ""
  if os == "macos" then return out:find("Dark", 1, true) and "dark" or "light" end
  if os == "windows" then return out:find("1", 1, true) and "light" or "dark" end
  return out:find("light", 1, true) and "light" or "dark"
end

local function apply(theme)
  if theme ~= "system" then return use(theme) end
  local os = require("bone.keylabel").os()
  bone.system(ASK[os] or ASK.linux, { timeout = 3000 }, function(r)
    if bone.o.theme == "system" then use(system_theme(os, r)) end
  end)
end

function M.setup()
  bone.o.define("accent", "blue", { desc = "colour of buttons, switches and the chosen item", choices = graphite.names,
    on_change = function() use(bone.api.colors_name() == SCHEMES.light and "light" or "dark") end })
  bone.o.define("theme", "dark", { desc = "dark, light, or the same as the system", choices = { "system", "dark", "light" },
    on_change = apply })
end

return M
