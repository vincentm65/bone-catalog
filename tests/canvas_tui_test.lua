package.path = "plugins/canvas/lua/?.lua;plugins/canvas/lua/?/init.lua;" .. package.path

local hl = { Selection = { bg = "#2a2a2a" } }

local function cp_of(ch)
  local b = { ch:byte(1, -1) }
  if #b == 1 then return b[1] end
  if #b == 2 then return (b[1] - 192) * 64 + (b[2] - 128) end
  if #b == 3 then return (b[1] - 224) * 4096 + (b[2] - 128) * 64 + (b[3] - 128) end
  return (b[1] - 240) * 262144 + (b[2] - 128) * 4096 + (b[3] - 128) * 64 + (b[4] - 128)
end

local function each_char(s)
  return tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*")
end

local function cell_width(cp)
  if (cp >= 0x1100 and cp <= 0x115F) or (cp >= 0x2E80 and cp <= 0xA4CF) or (cp >= 0xAC00 and cp <= 0xD7A3)
    or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0xFF00 and cp <= 0xFF60) then
    return 2
  end
  return 1
end

bone = {
  json = { null = {}, encode = function(v) return tostring(v) end, decode = function() return nil end },
  defer = function() end,
  now = function() return 1000 end,
  notify = function() end,
  system = function() end,
  job = { start = function() return { cancel = function() end } end },
  rpc = {},
  ui = {},
  hl = {
    set = function(name, spec) hl[name] = spec end,
    get = function(name) return hl[name] or { fg = "#eeeeee" } end,
  },
  text = {
    width = function(s)
      local w = 0
      for ch in each_char(s or "") do w = w + cell_width(cp_of(ch)) end
      return w
    end,
    wrap = function(spans, width)
      local lines, line, w = {}, {}, 0
      for _, s in ipairs(spans) do
        for ch in each_char(s[1]) do
          if w + 1 > width then
            lines[#lines + 1] = line
            line, w = {}, 0
          end
          line[#line + 1] = { ch, s[2] }
          w = w + 1
        end
      end
      lines[#lines + 1] = line
      return lines
    end,
    clip = function(spans, width)
      local out, w = {}, 0
      for _, s in ipairs(spans) do
        for ch in each_char(s[1]) do
          if w + 1 > width then return out end
          out[#out + 1] = { ch, s[2] }
          w = w + 1
        end
      end
      return out
    end,
    edit = function(s, key)
      if key == "backspace" then return s:match("^(.*)[%z\1-\127\194-\244][\128-\191]*$") or "" end
      if key == "space" then return s .. " " end
      if #key == 1 then return s .. key end
      return nil
    end,
  },
}

local T = require("canvas.tui")

local checks, fails = 0, 0

local function ok(name, cond, detail)
  checks = checks + 1
  if not cond then
    fails = fails + 1
    print("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or ""))
  end
end

local function eq(name, got, want)
  ok(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

local nid = 0

local function node(kind, f)
  nid = nid + 1
  f = f or {}
  f.kind = kind
  f.key = f.key or (kind .. "#" .. nid)
  return f
end

local function text(s, f)
  f = f or {}
  f.text = s
  return node("text", f)
end

local function row(children, f)
  f = f or {}
  f.children = children
  return node("row", f)
end

local function col(children, f)
  f = f or {}
  f.children = children
  return node("col", f)
end

local function btn(label, f)
  f = f or {}
  f.key = f.key or label
  f.width = f.width or 5
  f.focusable = true
  f.on_click = f.on_click or function() end
  return text(label, f)
end

local function render(root, width, ui)
  ui = ui or {}
  return T.render({}, root, width, ui), ui
end

local function draw_root(shapes, w, h)
  return col({ node("draw", { width = w, height = h, shapes = shapes }) }, { width = w })
end

local function stack_root()
  return node("stack", { width = 5, children = { text("aaaaa"), text("b") } })
end

local function line_text(lines, r)
  local out = {}
  for _, s in ipairs(lines[r] or {}) do out[#out + 1] = s[1] end
  return table.concat(out)
end

local function cell(lines, r, c)
  local i = 0
  for _, s in ipairs(lines[r] or {}) do
    for ch in each_char(s[1]) do
      i = i + 1
      if i == c then return ch, s[2] end
    end
  end
  return nil
end

local function br(n)
  local cp = 0x2800 + n
  return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function braille_count(lines)
  local n = 0
  for r = 1, #lines do
    for _, s in ipairs(lines[r]) do
      for ch in each_char(s[1]) do
        local cp = cp_of(ch)
        if cp >= 0x2801 and cp <= 0x28FF then n = n + 1 end
      end
    end
  end
  return n
end

do
  local a, b = text("a", { grow = 1 }), text("b", { grow = 3 })
  render(row({ a, b }, { width = 20 }), 20)
  eq("grow splits free space 1:3 first", a._w, 5)
  eq("grow splits free space 1:3 second", b._w, 15)
end

do
  local a, b = text("a", { width = 6 }), text("b", { grow = 1 })
  render(row({ a, b }, { width = 20 }), 20)
  eq("fixed width kept beside grow", a._w, 6)
  eq("grow takes the rest", b._w, 14)
end

do
  local a, b = text("x", { width = "50%" }), text("y")
  render(row({ a, b }, { width = 40 }), 40)
  eq("percent width", a._w, 20)
  eq("sibling after percent", b._x, 20)
end

do
  local a, b = text("abc", { width = 3, shrink = 1 }), text("de", { width = 4, shrink = 1 })
  render(row({ a, b }, { width = 5 }), 5)
  eq("shrink first", a._w, 2)
  eq("shrink second", b._w, 3)
end

do
  local a, b, c = text("a", { width = 2 }), text("b", { width = 2 }), text("c", { width = 2 })
  render(row({ a, b, c }, { width = 20, justify = "between" }), 20)
  eq("between first", a._x, 0)
  eq("between middle", b._x, 9)
  eq("between last", c._x, 18)
end

do
  local a = text("a", { width = 4 })
  render(row({ a }, { width = 20, justify = "center" }), 20)
  eq("justify center", a._x, 8)
  local b = text("a", { width = 4 })
  render(row({ b }, { width = 20, justify = "end" }), 20)
  eq("justify end", b._x, 16)
  local c = text("a", { width = 4 })
  render(row({ c }, { width = 20 }), 20)
  eq("justify start", c._x, 0)
end

do
  local a, b = text("a", { width = 3 }), text("b", { width = 3 })
  render(row({ a, b }, { width = 20, gap = 2 }), 20)
  eq("gap between children", b._x, 5)
end

do
  local a, b, c = text("a"), text("b"), text("c")
  local lines = render(col({ a, b, c }, { width = 10 }), 10)
  eq("col stacks rows", #lines, 3)
  eq("col second row y", b._y, 1)
  eq("col third row y", c._y, 2)
end

do
  local a, b, c = text("a"), text("b"), text("c")
  render(col({ a, b, c }, { height = 5, justify = "between" }), 10)
  eq("col justify between first", a._y, 0)
  eq("col justify between middle", b._y, 2)
  eq("col justify between last", c._y, 4)
end

do
  local a = text("ab")
  render(col({ a }, { width = 10, align = "center" }), 10)
  eq("align center x", a._x, 4)
  eq("align center width", a._w, 2)
  local b = text("ab")
  render(col({ b }, { width = 10, align = "stretch" }), 10)
  eq("align stretch width", b._w, 10)
  local c = text("ab")
  render(col({ c }, { width = 10, align = "end" }), 10)
  eq("align end x", c._x, 8)
end

do
  local a, b, c = text("a", { width = 4 }), text("b", { width = 4 }), text("c", { width = 4 })
  local lines = render(row({ a, b, c }, { width = 10, wrap = true }), 10)
  eq("wrap first row x", a._x, 0)
  eq("wrap first row y", a._y, 0)
  eq("wrap second item x", b._x, 4)
  eq("wrap third item wraps down", c._x, 0)
  eq("wrap third item y", c._y, 1)
  eq("wrap total height", #lines, 2)
end

do
  local a = text("abcdef", { max_width = 3 })
  local b = text("a", { min_width = 4 })
  render(row({ a, b }, { width = 20 }), 20)
  eq("max_width clamps width", a._w, 3)
  eq("max_width wraps text into height", a._h, 2)
  eq("min_width sets width", b._w, 4)
end

do
  local a = text("ab")
  local root = row({ a }, { width = 10, padding = { 1, 1, 1, 1 } })
  local lines = render(root, 10)
  eq("padding offsets child x", a._x, 1)
  eq("padding offsets child y", a._y, 1)
  eq("padding sets height", #lines, 3)
end

do
  local a = text("a", { margin = { 0, 1, 0, 2 } })
  render(row({ a }, { width = 10, padding = { 1, 1, 1, 1 } }), 10)
  eq("margin left offsets x", a._x, 3)
end

do
  local hi = text("hi")
  local lines = render(col({ hi }, { border = "single", padding = { 1, 1, 1, 1 }, width = 10 }), 10)
  eq("border+padding height", #lines, 5)
  eq("border+padding child x", hi._x, 2)
  eq("border+padding child y", hi._y, 2)
  eq("border top row", line_text(lines, 1), "┌────────┐")
  eq("border padding row", line_text(lines, 2), "│        │")
  eq("border content row", line_text(lines, 3), "│ hi     │")
  eq("border bottom row", line_text(lines, 5), "└────────┘")
end

do
  local lines = render(col({ text("x") }, { border = "single", title = "T", width = 10 }), 10)
  eq("border title in top row", line_text(lines, 1), "┌─ T ────┐")
end

do
  local corners = { round = "╭", single = "┌", heavy = "┏", double = "╔", dashed = "┌" }
  for style, c in pairs(corners) do
    local lines = render(col({ text("x") }, { border = style, width = 4 }), 4)
    eq("border style " .. style, (cell(lines, 1, 1)), c)
  end
end

do
  local lines = render(col({ text("x") }, { border = "single", border_color = "accent", width = 4 }), 4)
  local _, grp = cell(lines, 1, 1)
  eq("border_color group", grp, "Accent")
  local plain = render(col({ text("x") }, { border = "single", width = 4 }), 4)
  local _, dflt = cell(plain, 1, 1)
  eq("default border group", dflt, "WinSeparator")
end

do
  local lines = render(row({ text("日本") }, { width = 4 }), 4)
  eq("wide chars take two cells", line_text(lines, 1), "日本")
end

do
  local lines = render(row({ text("aa bb cc", { width = 5 }) }), 5)
  eq("word wrap first line", line_text(lines, 1), "aa bb")
  eq("word wrap second line", line_text(lines, 2), "cc   ")
end

do
  local lines = render(row({ text("abcdefgh", { width = 4, truncate = true }) }), 4)
  eq("truncate ends with ellipsis", line_text(lines, 1), "abc…")
end

do
  local lines = render(row({ text("ab", { width = 6, text_align = "center" }) }), 6)
  eq("text_align center", line_text(lines, 1), "  ab  ")
end

do
  local lines = render(row({ text("x", { width = 3, bg = "#112233" }) }), 3)
  eq("bg fill cell", line_text(lines, 1), "x  ")
  eq("bg group created", hl["CanvasBg__112233"] and hl["CanvasBg__112233"].bg, "#112233")
  local _, grp = cell(lines, 1, 3)
  eq("bg fill group", grp, "CanvasBg__112233")
end

do
  hl.Accent = { fg = "#44aaff" }
  local lines = render(row({ text("x", { width = 3, bg = "accent" }) }), 3)
  local _, grp = cell(lines, 1, 3)
  eq("a tone with no bg fills with its colour", hl[grp] and hl[grp].bg, "#44aaff")
  hl.Accent = nil
end

do
  local lines = render(row({ text("ab", { spans = { { text = "a", tone = "accent" }, { text = "b", tone = "error", bold = true } } }) }), 2)
  local _, g1 = cell(lines, 1, 1)
  local _, g2 = cell(lines, 1, 2)
  eq("span tone group", g1, "Accent")
  ok("bold span group is generated", g2 ~= nil and g2:sub(1, 7) == "Canvas_", g2)
end

do
  local a = text("a", { width = 3 })
  local b = text("b")
  local lines = render(row({ a, b }, { width = 4, padding = { 0, 0, 0, 0 } }), 4)
  eq("sibling text row", line_text(lines, 1), "a  b")
end

do
  local lines = render(stack_root(), 5)
  eq("stack overlays later child", line_text(lines, 1), "baaaa")
end

do
  local lines = render(node("bogus", {}), 40)
  ok("unknown kind renders one error line", line_text(lines, 1):find("unknown node bogus", 1, true) ~= nil, line_text(lines, 1))
end

do
  local lines = render(col({ text("ok"), node("col", { children = 5 }) }, { width = 10 }), 10)
  eq("bad child keeps siblings", line_text(lines, 1):sub(1, 2), "ok")
  ok("bad child renders an error line", line_text(lines, 2):find("canvas:", 1, true) ~= nil, line_text(lines, 2))
end

do
  local lines = render(node("col", { children = 5 }), 10)
  ok("bad root does not crash", type(lines) == "table" and #lines >= 1)
end

do
  local lines = render(row({ text("a", { width = 4 }), text("b", { width = 4 }) }, { width = 8 }), 8)
  eq("line of plain row", line_text(lines, 1), "a   b   ")
end

do
  local lines = render(draw_root({ { shape = "line", x1 = 0, y1 = 0, x2 = 3, y2 = 0 } }, 4, 1), 4)
  eq("straight line in box characters", line_text(lines, 1), "────")
  eq("line group", (select(2, cell(lines, 1, 1))), "Accent")
  lines = render(draw_root({ { shape = "line", x1 = 0, y1 = 0, x2 = 3, y2 = 2 } }, 4, 3), 4)
  ok("a diagonal line stays braille", braille_count(lines) > 0)
end

do
  local lines = render(draw_root({ { shape = "line", x1 = 0, y1 = 0, x2 = 0, y2 = 0.9 } }, 1, 1), 1)
  eq("braille vertical line", line_text(lines, 1), br(71))
end

do
  local lines = render(draw_root({ { shape = "rect", x = 0, y = 0, w = 3, h = 3 } }, 4, 4), 4)
  eq("rect outline centre is blank", (cell(lines, 2, 2)), " ")
  ok("rect outline corner is drawn", cell(lines, 3, 3) ~= " ")
  ok("rect outline stays inside its box", cell(lines, 4, 4) == " ")
  ok("rect outline corner is drawn", (cell(lines, 1, 1)) ~= " ")
  eq("rect outline in box characters", line_text(lines, 1):sub(1, 9), "┌─┐")
  eq("rect outline has no braille", braille_count(lines), 0)
  lines = render(draw_root({
    { shape = "rect", x = 0, y = 0, w = 3, h = 3, radius = 1 },
    { shape = "line", x1 = 3, y1 = 1, x2 = 5, y2 = 1 },
    { shape = "rect", x = 5, y = 0, w = 3, h = 3 },
  }, 8, 3), 8)
  eq("rounded corners and a joined line", line_text(lines, 2), "│ │──┤ │")
  eq("rounded top", line_text(lines, 1), "╭─╮  ┌─┐")
end

do
  local lines = render(draw_root({ { shape = "rect", x = 0, y = 0, w = 2, h = 1, fill = "accent" } }, 2, 1), 2)
  eq("filled rect uses full blocks", line_text(lines, 1), "██")
  eq("filled rect bar", line_text(render(draw_root({ { shape = "rect", x = 0, y = 0.5, w = 1, h = 0.5, fill = "accent" } }, 1, 1), 1), 1), "▄")
  eq("filled rect three-eighths", line_text(render(draw_root({ { shape = "rect", x = 0, y = 0.625, w = 1, h = 0.375, fill = "accent" } }, 1, 1), 1), 1), "▃")
end

do
  local lines = render(draw_root({ { shape = "poly", points = { { 0, 0 }, { 2, 0 }, { 2, 1 }, { 0, 1 } }, fill = "accent" } }, 2, 1), 2)
  eq("filled poly covers dots", line_text(lines, 1), br(255) .. br(255))
end

do
  local lines = render(draw_root({ { shape = "circle", x = 2, y = 1, r = 1 } }, 4, 2), 4)
  ok("circle draws braille", braille_count(lines) > 0)
end

do
  local lines = render(draw_root({ { shape = "arc", x = 2, y = 1, r = 1, from = 0, to = 90 } }, 4, 2), 4)
  ok("arc draws braille", braille_count(lines) > 0)
end

do
  local lines = render(draw_root({ { shape = "text", x = 3, y = 0, text = "hey", align = "center" } }, 6, 1), 6)
  eq("text shape centered", line_text(lines, 1), "  hey ")
end

do
  local a = btn("ab", { width = 4 })
  local b = btn("cd", { width = 4 })
  local ui = {}
  T.render({}, row({ a, b }, { width = 8 }), 8, ui)
  local got
  a.on_click = function(ev) got = ev end
  ok("hit inside first target", T.hit({}, ui, 1, 4) == true)
  eq("hit event x relative to box", got and got.x, 3)
  eq("hit event w", got and got.w, 4)
  eq("hit focuses clicked node", ui.focus_key, "ab")
  local ev2
  b.on_click = function(ev) ev2 = ev end
  ok("hit inside second target", T.hit({}, ui, 1, 5) == true)
  ok("hit event fx", ev2 ~= nil and math.abs(ev2.fx - 0.125) < 1e-9, ev2 and ev2.fx)
  eq("hit event x for second", ev2 and ev2.x, 0)
  eq("hit focuses second", ui.focus_key, "cd")
  ok("hit outside targets is false", T.hit({}, ui, 1, 9) == false)
end

do
  local hits = 0
  local a = btn("ab", { width = 2, height = 2, on_click = function() hits = hits + 1 end })
  local ui = {}
  T.render({}, col({ a }, { width = 5 }), 5, ui)
  ok("hit on first line of two-line box", T.hit({}, ui, 1, 1) == true)
  ok("hit on second line of two-line box", T.hit({}, ui, 2, 1) == true)
  ok("hit below box is false", T.hit({}, ui, 3, 1) == false)
  eq("clicks counted", hits, 2)
end

do
  local changes, submits = {}, {}
  local field = node("input", {
    key = "name", value = "ab", focusable = true,
    on_change = function(v) changes[#changes + 1] = v end,
    on_submit = function(v) submits[#submits + 1] = v end,
  })
  local ui = {}
  T.render({}, col({ field }, { width = 10 }), 10, ui)
  ok("hit input starts editing", T.hit({}, ui, 2, 3) == true)
  eq("editing key after click", T.editing(ui), "name")
  local lines = T.render({}, col({ field }, { width = 10 }), 10, ui)
  ok("editing shows cursor", line_text(lines, 2):find("▏", 1, true) ~= nil, line_text(lines, 2))
end

do
  local changes, submits = {}, {}
  local field = node("input", {
    key = "name", value = "ab", focusable = true,
    on_change = function(v) changes[#changes + 1] = v end,
    on_submit = function(v) submits[#submits + 1] = v end,
  })
  local ui = {}
  T.render({}, col({ field }, { width = 10 }), 10, ui)
  ok("enter starts editing", T.key({}, ui, "enter"))
  eq("editing key", T.editing(ui), "name")
  T.key({}, ui, "c")
  eq("typed value", field.value, "abc")
  eq("on_change receives text", changes[1], "abc")
  T.key({}, ui, "backspace")
  eq("backspace removes char", field.value, "ab")
  T.key({}, ui, "enter")
  eq("enter submits value", submits[1], "ab")
  eq("enter stops editing", T.editing(ui), nil)
end

do
  local changes, submits = {}, {}
  local field = node("input", {
    key = "name", value = "ab", focusable = true,
    on_change = function(v) changes[#changes + 1] = v end,
    on_submit = function(v) submits[#submits + 1] = v end,
  })
  local ui = {}
  T.render({}, col({ field }, { width = 10 }), 10, ui)
  T.key({}, ui, "enter")
  T.key({}, ui, "z")
  T.key({}, ui, "esc")
  eq("esc stops editing", T.editing(ui), nil)
  eq("esc does not submit", #submits, 0)
  eq("esc keeps typed value", field.value, "abz")
end

do
  local ui = {}
  local root = col({ btn("a"), btn("b"), btn("c") }, { width = 5 })
  T.render({}, root, 5, ui)
  eq("initial focus", ui.focus_key, "a")
  ok("tab handled", T.key({}, ui, "tab"))
  eq("tab moves to b", ui.focus_key, "b")
  T.key({}, ui, "down")
  eq("down moves to c", ui.focus_key, "c")
  T.key({}, ui, "j")
  eq("j wraps to a", ui.focus_key, "a")
  T.key({}, ui, "k")
  eq("k wraps back to c", ui.focus_key, "c")
  T.key({}, ui, "up")
  eq("up moves to b", ui.focus_key, "b")
  T.key({}, ui, "shift+tab")
  eq("shift+tab moves to a", ui.focus_key, "a")
  eq("cursor index", ui.cursor, 1)
end

do
  local ui = {}
  T.render({}, col({ btn("a"), btn("b") }, { width = 5 }), 5, ui)
  T.key({}, ui, "tab")
  T.render({}, col({ btn("z"), btn("a"), btn("b") }, { width = 5 }), 5, ui)
  eq("focus key kept across renders", ui.focus_key, "b")
  eq("cursor follows key across renders", ui.cursor, 3)
end

do
  local seen = {}
  local ui = {}
  T.render({}, col({ btn("a", { on_key = { down = function(ev) seen[#seen + 1] = ev.key end } }), btn("b") }, { width = 5 }), 5, ui)
  ok("down handled by on_key", T.key({}, ui, "down"))
  eq("on_key down ran", seen[1], "down")
  eq("on_key keeps focus", ui.focus_key, "a")
end

do
  local seen = {}
  local ui = {}
  T.render({}, col({ btn("a", { on_key = { left = function(ev) seen[#seen + 1] = ev.key end } }) }, { width = 5 }), 5, ui)
  ok("left handled by on_key", T.key({}, ui, "left"))
  eq("left on_key ran", seen[1], "left")
  ok("right without handler is unhandled", T.key({}, ui, "right") == false)
end

do
  local got = {}
  local ui = {}
  T.render({}, col({ btn("a", { on_click = function(ev) got[#got + 1] = ev end }) }, { width = 5 }), 5, ui)
  ok("enter clicks", T.key({}, ui, "enter"))
  ok("space clicks", T.key({}, ui, "space"))
  ok("space char clicks", T.key({}, ui, " "))
  eq("three clicks", #got, 3)
  eq("keyboard click fx is centre", got[1] and got[1].fx, 0.5)
end

do
  local ui = {}
  T.render({}, col({ text("plain", { width = 5, focusable = true, key = "p" }) }, { width = 5 }), 5, ui)
  ok("enter without handler is unhandled", T.key({}, ui, "enter") == false)
end

do
  local ui = {}
  T.render({}, col({ btn("a", { on_click = function() error("boom") end }) }, { width = 5 }), 5, ui)
  ok("erroring handler does not raise", T.key({}, ui, "enter") == true)
  ok("erroring handler is recorded", tostring(ui.error):find("boom", 1, true) ~= nil, ui.error)
end

do
  local lines = render(col({ btn("a", { border = "single" }), btn("b", { border = "single" }) }, { width = 5 }), 5)
  local _, first = cell(lines, 1, 1)
  local _, second = cell(lines, 4, 1)
  eq("focused bordered node is accent", first, "Accent")
  eq("unfocused bordered node is plain", second, "WinSeparator")
end

do
  local root = col({ btn("a", { width = 3, height = 2 }) }, { width = 4, padding = { 0, 0, 0, 1 } })
  local lines = render(root, 4)
  eq("borderless focus marker", (cell(lines, 1, 1)), "▸")
  local _, grp = cell(lines, 1, 1)
  eq("borderless focus marker group", grp, "Accent")
end

do
  local lines = render(row({ btn("ab", { width = 2 }) }, { width = 2 }), 2)
  local _, grp = cell(lines, 1, 1)
  eq("small focused button is reversed", hl[grp] and hl[grp].bg, "#2a2a2a")
end

do
  local rows = {}
  for r = 1, 20 do
    local cells = {}
    for c = 1, 19 do
      cells[c] = text("c" .. r .. "." .. c, { grow = 1, focusable = true, on_click = function() end })
    end
    rows[r] = row(cells, { gap = 1 })
  end
  local root = col(rows, { width = 100 })
  local ui = {}
  local t0 = os.clock()
  T.render({}, root, 100, ui)
  local ms = (os.clock() - t0) * 1000
  ok("400 nodes at width 100 render under 100 ms", ms < 100, ms)
  print(string.format("400-node render: %.2f ms", ms))
end

local R = require("canvas.runtime")
local X = require("canvas.expand")

local function host()
  local h = { globals = {} }
  h.changed = function() end
  h.cwd = function() return "/tmp" end
  h.global_get = function() return h.globals end
  h.global_set = function(k, v) h.globals[k] = v end
  h.send = function() end
  for _, name in ipairs({ "open", "copy", "close", "move", "focus", "emit", "notify" }) do
    h[name] = function() end
  end
  return h
end

local function real(view, width, state, extra)
  local spec = { id = "t", state = state or {}, view = view }
  for k, v in pairs(extra or {}) do spec[k] = v end
  local rt = R.new(spec, host(), { state = state })
  local root = X.tree(rt, { width = width })
  local ui = {}
  local lines = T.render(rt, root, width, ui)
  return lines, ui, rt, root
end

local function group_of(name)
  return hl[name] or {}
end

do
  local lines, ui, rt = real({ col = {
    { text = "Go", on_click = { set = { n = "{= n + 1}" } } },
    { text = "plain" },
    { input = "name" },
  } }, 20, { n = 0, name = "" })
  eq("real tree: only interactive nodes are focusable", #ui.focusables, 2)
  ok("real tree: click handler runs through hit", T.hit(rt, ui, 1, 1))
  eq("real tree: on_click changed state", rt:get("n"), 1)
  ok("real tree: input line has a border", line_text(lines, 3):find("[╭┌]") ~= nil, line_text(lines, 3))
end

do
  local _, ui, rt = real({
    { spans = { { text = "label", link = true } } },
    { spans = { "Read ", { text = "docs", link = "{url}" } } },
    { spans = { { text = "custom", link = "ignored" } }, on_click = { set = { clicked = true } } },
  }, 20, { url = "https://example.invalid/docs" })
  local opened = {}
  rt.host.open = function(url) opened[#opened + 1] = url end
  eq("only actionable spans take focus", #ui.focusables, 2)
  T.key(rt, ui, "enter")
  eq("Enter opens a resolved span link", opened[1], rt:get("url"))
  T.hit(rt, ui, 2, 6)
  eq("click opens a span link", opened[2], rt:get("url"))
  T.hit(rt, ui, 3, 1)
  eq("explicit click wins over link", rt:get("clicked"), true)
  eq("no extra link opened", #opened, 2)
end

do
  local lines = real({ col = { { text = "ab", padding = 1, border = "single" } } }, 12)
  eq("real numeric padding: border top", line_text(lines, 1):sub(1, 3), "┌")
  local plain = real({ col = { { text = "ab", padding = 2 } } }, 12)
  eq("real numeric padding: text offset", line_text(plain, 3):match("^ *"), "  ")
  eq("real numeric padding: top rows", line_text(plain, 1):match("^ *$") ~= nil, true)
  local vh = real({ col = { { text = "ab", padding = { 0, 3 } } } }, 12)
  eq("real [v,h] padding", line_text(vh, 1):sub(1, 5), "   ab")
  local hand = render(col({ text("ab", { padding = 1 }) }, { width = 6 }), 6)
  eq("hand numeric padding", line_text(hand, 2):sub(1, 3), " ab")
  local mg = render(col({ text("ab", { margin = 1 }) }, { width = 6 }), 6)
  eq("hand numeric margin", line_text(mg, 2):sub(1, 3), " ab")
end

do
  local want = {
    round = { "╭", "╮", "╰", "╯" },
    single = { "┌", "┐", "└", "┘" },
    heavy = { "┏", "┓", "┗", "┛" },
    double = { "╔", "╗", "╚", "╝" },
  }
  for style_name, k in pairs(want) do
    local lines = real({ col = { { text = "ab", border = style_name, width = 6 } } }, 10)
    eq(style_name .. " top-left", (cell(lines, 1, 1)), k[1])
    eq(style_name .. " top-right", (cell(lines, 1, 6)), k[2])
    eq(style_name .. " bottom-left", (cell(lines, 3, 1)), k[3])
    eq(style_name .. " bottom-right", (cell(lines, 3, 6)), k[4])
  end
  local dashed = real({ col = { { text = "ab", border = "dashed", width = 6 } } }, 10)
  ok("dashed border draws", cell(dashed, 1, 2) ~= " " and cell(dashed, 1, 2) ~= nil)
  local titled = real({ col = { { text = "ab", border = true, title = "Hi", width = 10, border_color = "#ff0000" } } }, 12)
  ok("title in the top border", line_text(titled, 1):find(" Hi ", 1, true) ~= nil, line_text(titled, 1))
  local _, grp = cell(titled, 1, 1)
  eq("border_color hex yields a combined group fg", group_of(grp).fg, "#ff0000")
  local _, tgrp = cell(titled, 1, 4)
  ok("title is bold", group_of(tgrp).bold == true)
end

do
  local lines = real({ col = { { text = "ab", bg = "#102030", tone = "#ffffff", width = 6 } } }, 8)
  local _, g1 = cell(lines, 1, 1)
  local _, g2 = cell(lines, 1, 5)
  eq("bg+fg combined on text", group_of(g1).bg, "#102030")
  eq("bg+fg combined fg", group_of(g1).fg, "#ffffff")
  eq("bg fills past the text", group_of(g2).bg, "#102030")
end

do
  local lines = real({ col = {
    { spans = { "a", { text = "b", bold = true }, { text = "c", italic = true }, { text = "d", underline = true }, { text = "e", strike = true } } },
    { text = "Title", size = "title" },
    { text = "abcdefghijkl", truncate = true, width = 6 },
    { text = "hi", text_align = "right", width = 6 },
    { text = "x", tone = "error" },
  } }, 10)
  eq("spans text", line_text(lines, 1):sub(1, 5), "abcde")
  ok("span bold", group_of(select(2, cell(lines, 1, 2))).bold == true)
  ok("span italic", group_of(select(2, cell(lines, 1, 3))).italic == true)
  ok("span underline", group_of(select(2, cell(lines, 1, 4))).underline == true)
  ok("span strike", group_of(select(2, cell(lines, 1, 5))).strikethrough == true)
  ok("size title is bold", group_of(select(2, cell(lines, 2, 1))).bold == true)
  eq("truncate ends in ellipsis", line_text(lines, 3):sub(1, 8), "abcde…")
  eq("text_align right", line_text(lines, 4):sub(1, 6), "    hi")
  ok("tone error group", select(2, cell(lines, 5, 1)) ~= "Normal")
end

do
  local lines = real({ col = {
    { code = "local x = 1\nreturn x", lang = "lua" },
    { image = "/tmp/a.png", alt = "pic" },
    { error = "boom" },
    { markdown = "**hi** there" },
  } }, 30)
  eq("code first line", line_text(lines, 1):sub(1, 11), "local x = 1")
  eq("code group", (select(2, cell(lines, 1, 1))), "MdCodeBlock")
  eq("code second line", line_text(lines, 2):sub(1, 8), "return x")
  ok("image shows its alt", line_text(lines, 3):find("pic", 1, true) ~= nil, line_text(lines, 3))
  ok("error shows message", line_text(lines, 4):find("boom", 1, true) ~= nil, line_text(lines, 4))
  ok("markdown falls back to plain text", line_text(lines, 5):find("hi", 1, true) ~= nil, line_text(lines, 5))
  bone.ui.markdown = function(src, width)
    return { { { "MD:", "MdBold" }, { src, "Normal" } } }
  end
  local md = real({ col = { { markdown = "hello" } } }, 20)
  bone.ui.markdown = nil
  eq("markdown uses bone.ui.markdown", line_text(md, 1):sub(1, 8), "MD:hello")
  eq("markdown group is kept", (select(2, cell(md, 1, 1))), "MdBold")
end

do
  local lines = real({ col = {
    { input = "empty", placeholder = "type here", width = 14 },
    { input = "pw", password = true, width = 14 },
  } }, 20, { empty = "", pw = "secret" })
  ok("placeholder shown", line_text(lines, 2):find("type here", 1, true) ~= nil, line_text(lines, 2))
  eq("placeholder is dim", (select(2, cell(lines, 2, 3))), "Dim")
  ok("password masked", line_text(lines, 5):find("••••••", 1, true) ~= nil and not line_text(lines, 5):find("secret", 1, true), line_text(lines, 5))
end

do
  local lines, ui, rt = real({ col = {
    { input = "name", width = 14, on_change = { set = { seen = "{= name}" } }, on_submit = { set = { done = true } } },
  } }, 20, { name = "ab", seen = "", done = false })
  ok("enter starts editing", T.key(rt, ui, "enter"))
  eq("editing key", T.editing(ui), ui.focusables[1].key)
  local lines2 = T.render(rt, X.tree(rt, { width = 20 }), 20, ui)
  ok("cursor drawn while editing", line_text(lines2, 2):find("▏", 1, true) ~= nil, line_text(lines2, 2))
  ok("typing is handled", T.key(rt, ui, "c"))
  eq("typing updates bound state", rt:get("name"), "abc")
  eq("on_change ran", rt:get("seen"), "abc")
  T.key(rt, ui, "backspace")
  eq("backspace", rt:get("name"), "ab")
  T.key(rt, ui, "enter")
  eq("enter submits", rt:get("done"), true)
  eq("enter leaves editing", T.editing(ui), nil)
  T.key(rt, ui, "enter")
  T.key(rt, ui, "esc")
  eq("esc leaves editing", T.editing(ui), nil)
end

do
  local lines = real({ col = { { input = "email", required = true, format = "email", width = 20 } } }, 24, { email = "bad" })
  eq("input without checking has no problem line", #lines <= 3, true)
  local rt = R.new({ id = "p", view = { col = { { input = "email", required = true, format = "email", width = 20 } } } }, host(), { state = { email = "bad" } })
  rt.checking = true
  local ui = {}
  local l2 = T.render(rt, X.tree(rt, { width = 24 }), 24, ui)
  ok("problem line shown under the field", line_text(l2, 4):find("!", 1, true) ~= nil, line_text(l2, 4))
end

do
  local lines = real({ col = { { draw = {
    { line = true, x1 = 0, y1 = 0, x2 = 5, y2 = 0 },
    { circle = true, x = 10, y = 2, r = 1.5, fill = "accent" },
    { poly = { { 14, 0 }, { 18, 0 }, { 16, 3 } }, closed = true, color = "success" },
    { arc = true, x = 24, y = 2, r = 2, from = 0, to = 180 },
    { rect = true, x = 0, y = 2, w = 3, h = 2, fill = "warning" },
    { text = "hi", x = 6, y = 3, color = "error" },
  }, width = 30, height = 4 } } }, 30)
  ok("real draw: line rasterised", braille_count({ lines[1] }) > 0)
  ok("real draw: poly rasterised (points field)", cell(lines, 1, 16) ~= " " and cell(lines, 1, 17) ~= " ", line_text(lines, 1))
  eq("real draw: text shape", cell(lines, 4, 7) .. cell(lines, 4, 8), "hi")
  eq("real draw: filled rect block", (cell(lines, 3, 1)), "█")
  ok("real draw: arc drawn", line_text(lines, 1):sub(23, 27) ~= "     " or line_text(lines, 2):sub(23, 27) ~= "     ")
end

do
  local lines, ui, rt = real({ col = { { draw = {
    { rect = true, x = 1, y = 0, w = 4, h = 1, fill = "accent", tooltip = "tip!", on_click = { set = { c = "{= c + 1}" } } },
  }, width = 10, height = 2 } } }, 12, { c = 0 })
  ok("shape click handled", T.hit(rt, ui, 1, 3))
  eq("shape on_click ran", rt:get("c"), 1)
  eq("shape tooltip recorded", ui.tooltip and ui.tooltip.text, "tip!")
  local l2 = T.render(rt, X.tree(rt, { width = 12 }), 12, ui)
  ok("tooltip shown under the drawing", line_text(l2, 3):find("tip!", 1, true) ~= nil, line_text(l2, 3))
  T.hit(rt, ui, 1, 9)
  eq("click outside the shape does not run it", rt:get("c"), 1)
  eq("click outside clears the tooltip", ui.tooltip, nil)
end

do
  local items = {}
  for i = 1, 8 do items[i] = { text = "row" .. i } end
  local lines, ui, rt = real({ col = items, scroll = true, max_height = 3, width = 10 }, 12)
  eq("scroll container shows only its height", line_text(lines, 1):sub(1, 4), "row1")
  ok("scroll container hides later rows", not line_text(lines, 4):find("row4", 1, true), line_text(lines, 4))
  ok("scrollbar drawn", line_text(lines, 1):find("[│┃]") ~= nil, line_text(lines, 1))
  ok("page down scrolls", T.key(rt, ui, "pagedown"))
  local l2 = T.render(rt, X.tree(rt, { width = 12 }), 12, ui)
  ok("scrolled content changed", line_text(l2, 1):sub(1, 4) ~= "row1", line_text(l2, 1))
end

do
  local log = {}
  local lines, ui, rt = real({ col = {
    { text = "A", on_click = { set = { which = "A" } } },
    { text = "B", on_click = { set = { which = "B" } } },
    { text = "C", on_key = { x = { set = { which = "keyed" } } } },
  } }, 10, { which = "" })
  eq("three focusables", #ui.focusables, 3)
  ok("enter activates first", T.key(rt, ui, "enter"))
  eq("first activated", rt:get("which"), "A")
  T.key(rt, ui, "tab")
  T.key(rt, ui, "space")
  eq("tab then space activates second", rt:get("which"), "B")
  T.key(rt, ui, "j")
  T.key(rt, ui, "x")
  eq("on_key map handled first", rt:get("which"), "keyed")
  T.key(rt, ui, "k")
  eq("k moves back", ui.cursor, 2)
  T.key(rt, ui, "shift+tab")
  eq("shift+tab moves back", ui.cursor, 1)
  T.key(rt, ui, "shift+tab")
  eq("shift+tab wraps", ui.cursor, 3)
  T.key(rt, ui, "up")
  eq("up moves back", ui.cursor, 2)
  T.key(rt, ui, "down")
  T.key(rt, ui, "down")
  eq("down wraps", ui.cursor, 1)
  ok("unmapped key is not handled", not T.key(rt, ui, "z"))
end

do
  local lines = real({ col = { { text = "Bars", bold = true, tone = "#c8dcf5", bg = "#2a2a2a" } } }, 8)
  local g = group_of(select(2, cell(lines, 1, 1)))
  eq("a missing group is created with its fg", g.fg, "#c8dcf5")
  eq("a missing group is created with its bg", g.bg, "#2a2a2a")
  eq("a missing group is created bold", g.bold, true)
  local set, sets = bone.hl.set, 0
  bone.hl.set = function(...) sets = sets + 1; return set(...) end
  real({ col = { { text = "Bars", bold = true, tone = "#c8dcf5", bg = "#2a2a2a" } } }, 8)
  bone.hl.set = set
  eq("an existing group is not set again", sets, 0)
end

do
  local root = row({ btn("ab", { width = 2 }) }, { width = 2 })
  local lines, ui = render(root, 2, { focused = false })
  eq("an unfocused canvas marks no item", group_of(select(2, cell(lines, 1, 1))).bg, nil)
  eq("an unfocused canvas remembers its item", ui.focus_key, "ab")
  ui.focused = true
  lines = render(root, 2, ui)
  eq("a focused canvas marks its item", group_of(select(2, cell(lines, 1, 1))).bg, "#2a2a2a")
end

do
  local lines = render(draw_root({
    { shape = "rect", x = 0, y = 0, w = 1.5, h = 1, fill = "#ff0000" },
    { shape = "rect", x = 1.5, y = 0, w = 1.5, h = 1, fill = "#0000ff" },
  }, 3, 1), 3)
  eq("side by side bars leave no gap", line_text(lines, 1), "█▌█")
  local g = group_of(select(2, cell(lines, 1, 2)))
  eq("a shared cell keeps the left bar's color", g.fg, "#ff0000")
  eq("a shared cell is filled with the right bar's color", g.bg, "#0000ff")
  lines = render(draw_root({
    { shape = "rect", x = 0, y = 0.5, w = 1, h = 0.5, fill = "#ff0000" },
    { shape = "rect", x = 0, y = 0, w = 1, h = 0.5, fill = "#0000ff" },
  }, 1, 1), 1)
  eq("stacked columns leave no gap", line_text(lines, 1), "▄")
  g = group_of(select(2, cell(lines, 1, 1)))
  eq("a shared cell keeps the lower bar's color", g.fg, "#ff0000")
  eq("a shared cell is filled with the upper bar's color", g.bg, "#0000ff")
end

do
  local C = require("canvas")
  local lines = C.lines({ view = { text = "{= n} cats" }, state = { n = 3 } }, 20)
  ok("lines renders a view with state", lines and lines[1][1][1]:find("3 cats", 1, true))
  lines = C.lines({ { text = "a" }, { text = "b" } }, 10)
  eq("lines takes a list of nodes", #lines, 2)
  local none, err = C.lines({ view = { text = "{= (}" } }, 10)
  ok("a bad spec gives an error", none == nil and type(err) == "string")
  lines = C.lines({ view = { flow = true, nodes = { { id = "a", label = "canvas" }, { id = "b", label = "ask" } },
    edges = { { from = "a", to = "b", label = "lines/node" } } } }, 40)
  local all = {}
  for r = 1, #lines do all[r] = line_text(lines, r) end
  all = table.concat(all, "\n")
  ok("a flow edge label is not cut", all:find("lines/node", 1, true) ~= nil)
  ok("a flow draws in box characters", all:find("╭", 1, true) ~= nil and braille_count(lines) == 0)
end

print(string.format("canvas tui: %d checks, %d failed", checks, fails))
if fails > 0 then os.exit(1) end
