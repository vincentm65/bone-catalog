local M = {}

local function k(key, words, press, only)
  if press == nil then press = key end
  return { key = key, text = words, press = press, only = only }
end

local TABS = { "Open files",
  k("ctrl+tab", "the next open file"),
  k("ctrl+shift+tab", "the one before"),
  k("alt+1…9", "that open file", false),
  k("ctrl+w", "close this file"),
  k("ctrl+p", "find a file by its name"),
}

local ZOOM = { k("+", "zoom in"), k("-", "zoom out"), k("0", "fit the panel") }

local function reading(title, ...)
  local own = { title }
  for _, list in ipairs({ ... }) do for _, it in ipairs(list) do own[#own + 1] = it end end
  return { own,
    { "This file",
      k("e", "edit it"),
      k("o", "open it in the desktop's app"),
      k("v", "read it again"),
      k("P", "keep it open in its own tab"),
      k("ctrl+k", "add it to the chat"),
    },
    TABS,
    { "Leave", k("esc", "back to the folder"), k("q", "close the panel") },
  }
end

local SCROLL = { k("↑↓", "scroll", false), k("home end", "the start, the end", false) }

local PANES = {
  files = {
    { "Move",
      k("↑↓", "move", false),
      k("→ ←", "open a folder, close it", false),
      k("enter", "open it, in a tab of its own"),
      k("backspace", "up a folder"),
      k("g", "places: home, the project, the Trash"),
    },
    { "Find",
      k("p", "find a file by its name"),
      k("/", "search inside the files"),
      k("f", "show only the names that hold…", nil, "tui"),
      k("c", "what changed"),
      k("L", "the files the last reply names"),
    },
    { "This file",
      k("m", "everything that can be done to it"),
      k("e", "edit"),
      k("E", "edit in the built-in editor", nil, "external"),
      k("v", "preview"),
      k("d", "what changed in it"),
      k("o", "open in the desktop's app"),
      k("O", "open with…"),
      k("i", "properties"),
      k("y", "copy its path"),
      k("Y", "copy its full path"),
      k("ctrl+k", "add it to the chat"),
    },
    { "Change",
      k("a", "new file"),
      k("A", "new folder"),
      k("R", "rename"),
      k("D", "duplicate"),
      k("ctrl+c", "copy"),
      k("ctrl+x", "cut"),
      k("ctrl+v", "paste"),
      k("delete", "move to the Trash"),
      k("ctrl+z", "take the last change back"),
      k("z", "compress to .zip"),
      k("x", "extract an archive"),
      k("u", "put back out of the Trash"),
    },
    { "Several at once",
      k("space", "mark"),
      k("shift+↑↓", "mark a run", false),
      k("ctrl+a", "mark all"),
      k("esc", "clear the marks", false),
    },
    { "View",
      k("tab", "the open file"),
      k("S", "sort"),
      k("ctrl+h", "hidden files"),
      k("V", "preview files as you move, or not"),
      k("P", "keep the previewed file open in its own tab"),
      k("F", "follow the agent: open what it writes"),
      k("r", "read the folder again"),
      k("q", "close the panel"),
    },
  },
  search = {
    { "Search",
      k("letters", "lowercase matches any case, a capital exactly", false),
      k("alt+r", "regular expression, or plain text"),
      k("↑↓", "move through the results", false),
      k("enter", "open the result"),
    },
    { "Leave",
      k("→", "what changed", "right", "tui"),
      k("esc", "back to the folder"),
    },
  },
  changed = {
    { "Changed files",
      k("↑↓", "move", false),
      k("enter", "review what changed in it"),
      k("m", "everything that can be done to it"),
      k("s", "stage it, or unstage it"),
      k("x", "revert it to the last commit"),
      k("ctrl+z", "take the last revert back"),
      k("ctrl+k", "comment on it to the chat"),
      k("e", "edit"),
      k("g", "show it in the folder"),
      k("y", "copy its path"),
      k("/", "search inside the files"),
      k("ctrl+p", "find a file by its name"),
      k("r", "read again"),
    },
    { "Leave", k("esc", "back to the folder"), k("q", "close the panel") },
  },
  changes = {
    { "This change",
      k("n", "the next change, then the next file"),
      k("N", "the change before"),
      k("s", "stage it, or unstage it"),
      k("x", "revert it"),
      k("ctrl+z", "take the revert back"),
      k("ctrl+k", "comment on it to the chat"),
      k("e", "edit it"),
    },
    { "The file",
      k("↑↓", "scroll", false),
      k("b", "compare with the last commit, or as opened"),
      k("P", "keep it open in its own tab"),
      k("ctrl+s", "save"),
    },
    TABS,
    { "Leave", k("esc", "back") },
  },
  edit = {
    { "This file",
      k("ctrl+s", "save"),
      k("ctrl+o", "save over what changed on disk"),
      k("ctrl+r", "read it from disk again"),
      k("ctrl+g", "what changed"),
      k("ctrl+k", "add the lines, or the file, to the chat"),
      k("alt+m", "as it reads (Markdown, HTML)"),
      k("alt+t", "as a table (CSV)"),
      k("alt+z", "wrap long lines", nil, "gui"),
    },
    { "Find",
      k("ctrl+f", "find in the file"),
      k("f3", "the next match"),
      k("shift+f3", "the match before"),
      k("ctrl+l", "go to a line"),
    },
    { "Text",
      k("ctrl+z", "undo"),
      k("ctrl+y", "redo"),
      k("shift+arrows", "select", false),
      k("ctrl+d", "select the word"),
      k("ctrl+a", "select all"),
      k("ctrl+c", "copy"),
      k("ctrl+x", "cut"),
      k("ctrl+v", "paste", "shift+insert"),
      k("tab", "indent"),
      k("shift+tab", "indent less"),
      k("ctrl+← →", "a word at a time", false),
    },
    TABS,
    { "Leave", k("esc", "back to the folder") },
  },
  table = {
    { "Cells",
      k("arrows", "move", false),
      k("enter", "edit the value"),
      k("c", "a new value"),
      k("x", "empty it"),
      k("y", "copy the value"),
      k("p", "paste"),
      k("u", "undo"),
      k("ctrl+y", "redo"),
    },
    { "Rows and columns",
      k("o", "add a row under"),
      k("O", "add a row over"),
      k("D", "delete the row"),
      k("Y", "copy the row"),
      k("A", "add a column"),
      k("X", "delete the column"),
      k("s", "sort by this column"),
      k("/", "show only the rows that hold…"),
      k("H", "the first row names the columns, or not"),
    },
    { "This file",
      k("ctrl+s", "save"),
      k("e", "edit it as text"),
      k("ctrl+g", "what changed"),
      k("ctrl+k", "add it to the chat"),
    },
    TABS,
    { "Leave", k("esc", "back to the folder") },
  },
  page = {
    { "Reading",
      SCROLL[1], SCROLL[2],
      k("e", "edit it as text"),
      k("ctrl+k", "add it to the chat"),
      k("ctrl+s", "save"),
    },
    TABS,
    { "Leave", k("esc", "back to the folder") },
  },
  preview = reading("Reading", SCROLL),
  image = reading("Picture", ZOOM, { k("1", "actual size"), k("drag", "pan", false, "gui") }),
  gif = reading("GIF", { k("space", "play, pause") }, ZOOM, { k("1", "actual size") }),
  video = reading("Video", { k("space", "play, pause") }),
  pdf = reading("PDF", SCROLL, { k("t", "the pages, or their text") }, ZOOM,
    { k("w", "as wide as the panel"), k("g", "go to a page", nil, "gui") }),
  model = reading("Model", { k("arrows", "turn it", false) }, ZOOM, { k("w", "wireframe") }),
}

local TITLES = { files = "Files", search = "Search", changed = "Changed", changes = "Changes", edit = "Editor",
  table = "Table", page = "Reading" }

function M.title(pane) return TITLES[pane] or "Preview" end

function M.list(pane, has)
  local out = {}
  for _, group in ipairs(PANES[pane] or PANES.preview) do
    for i = 2, #group do
      local it = group[i]
      if not it.only or has[it.only] then
        out[#out + 1] = { key = it.key, text = it.text, press = it.press, section = group[1] }
      end
    end
  end
  return out
end

function M.line(pane, has)
  local out = {}
  for _, it in ipairs(M.list(pane, has)) do out[#out + 1] = it.key .. " " .. it.text end
  return table.concat(out, " · ")
end

return M
