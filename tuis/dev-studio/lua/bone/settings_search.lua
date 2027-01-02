local M = {}

function M.open()
  local items = {}
  for _, it in ipairs(require("bone.config").index()) do
    items[#items + 1] = { to = it.to, option = it.option, text = it.title .. (it.option and " " .. it.option or ""),
      row = { title = it.title, note = it.note, icon = it.icon, right = it.right, go = not it.right } }
  end
  return bone.ui.select(items, {
    title = "Settings",
    placeholder = "Search settings",
    place = { width = 620, height = 480, top = 130 },
    format = function(it) return it.text end,
    row = function(it) return it.row end,
    section = function() return "Settings" end,
    on_choice = function(it)
      if it then require("bone.config").open(it.to, nil, it.option) end
    end,
  })
end

return M
