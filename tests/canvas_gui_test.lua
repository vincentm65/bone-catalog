package.path = "plugins/canvas/lua/?.lua;plugins/canvas/lua/?/init.lua;" .. package.path

local HL = {
  Normal = { fg = "#dddddd", bg = "#0a0a0a" },
  Dim = { link = "Comment" },
  Comment = { fg = "#888888" },
  Accent = { fg = "#44aaff" },
  MdLink = { fg = "#6699ff" },
  ErrorMsg = { fg = "#ff5555" },
  CodeBlock = { fg = "#101010" },
  InputBackground = { fg = "#111111" },
  PromptBorder = { fg = "#333333" },
  WinSeparator = { fg = "#222222" },
}
local now = 1000
local rects, invalidated, defers = {}, {}, {}

local function encode(v)
  if type(v) ~= "table" then
    return type(v) == "string" and string.format("%q", v) or tostring(v)
  end
  local parts = {}
  for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. encode(x) end
  table.sort(parts)
  return "{" .. table.concat(parts, ",") .. "}"
end

local function tag(kind)
  return function(t)
    t.kind = kind
    return t
  end
end

bone = {
  now = function() return now end,
  json = { null = {}, encode = encode },
  defer = function(ms, fn) defers[#defers + 1] = { ms = ms, fn = fn } end,
  notify = function() end,
  hl = { get = function(name) return HL[name] end, set = function() end },
  gui = {
    draw = {
      rect = tag("rect"), line = tag("line"), circle = tag("circle"),
      polyline = tag("polyline"), text = tag("text"),
    },
    rect = function(id) return rects[id] end,
    invalidate = function(ms) invalidated[#invalidated + 1] = ms or "now" end,
  },
}

local G = require("canvas.gui")
local RT = { key = "k", errors = {} }

local function eq(a, b, why)
  if a ~= b then
    error((why or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end

local function near(a, b, why)
  if type(a) ~= "number" or math.abs(a - b) > 0.01 then
    error((why or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end

local function render(root, ui)
  return G.render(RT, root, 400, ui or {})
end

local col = render({ kind = "col", key = "root", gap = 2, padding = { 1, 2, 3, 4 }, children = {
  { kind = "text", key = "t", spans = { { text = "Hi", tone = "accent", bold = true } }, size = "lead" },
} })
eq(col.direction, "column", "col direction")
eq(col.gap, 12, "col gap is 6px per row")
eq(col[1].spans[1].text, "Hi")
eq(col[1].spans[1].color, "Accent", "tone to group")
eq(col[1].spans[1].bold, true)
eq(col[1].size, 15, "size name to px")

local row = render({ kind = "row", key = "r", gap = 2, wrap = true, children = {} })
eq(row.direction, "row")
eq(row.gap, 16, "row gap is 8px per cell")
eq(row.flex_wrap, true)

local st = render({ kind = "stack", key = "s", children = {
  { kind = "text", key = "a", spans = { { text = "1" } } },
  { kind = "text", key = "b", spans = { { text = "2" } } },
  { kind = "text", key = "c", spans = { { text = "3" } } },
} })
eq(st[1].position, nil, "first stack child in flow")
eq(st[2].position, "absolute")
eq(st[2].top, 0)
eq(st[2].right, 0)
eq(st[3].position, "absolute")
eq(st[3].z, 3, "later children on top")

local tr = render({ kind = "text", key = "x", truncate = true, text_align = "center", spans = {
  { text = "long", underline = true, code = true },
} })
eq(tr.wrap, false)
eq(tr.text_overflow, "ellipsis")
eq(tr.text_align, "center")
eq(tr.spans[1].link, true)
eq(tr.spans[1].code, true)

local sz = render({ kind = "col", key = "sz", width = 10, height = 2, min_width = 1, max_height = "50%",
  padding = { 1, 2, 3, 4 }, margin = { 0, 1, 0, 0 } })
eq(sz.width, 80, "width cells to px")
eq(sz.height, 36, "height 18px per row")
eq(sz.min_width, 8)
eq(sz.max_height, "50%", "percent kept")
eq(sz.padding[1], 6, "vertical padding 6px per cell")
eq(sz.padding[2], 16, "horizontal padding 8px per cell")
eq(sz.padding[3], 18)
eq(sz.padding[4], 32)
eq(sz.margin[2], 8)

local round = render({ kind = "col", key = "b1", border = "round", border_color = "Accent", bg = "Normal", title = "Stats", children = {
  { kind = "text", key = "t", spans = { { text = "x" } } },
} })
eq(round.border, 1)
eq(round.radius, 8)
eq(round.border_color, "Accent")
eq(round[1].text, "Stats", "title is the first row")
eq(round[2].spans[1].text, "x")
eq(render({ kind = "col", key = "b2", border = "heavy" }).border, 2)
eq(render({ kind = "col", key = "b3", border = true }).radius, 2)
eq(render({ kind = "col", key = "b4", border = "dashed" }).border_style, "dashed")
eq(render({ kind = "col", key = "b5", bg = "Normal" }).radius, 8, "a bg box is rounded")

local hv = render({ kind = "text", key = "h", spans = { { text = "x" } }, hover = { bg = "Normal", tone = "accent" },
  tooltip = "tip", cursor = "text", opacity = 0.5 })
eq(hv.hover.bg, "#0a0a0a", "a group bg fills with its bg")
eq(render({ kind = "col", key = "bga", bg = "accent" }).bg, "#44aaff", "a tone with no bg fills with its colour")
eq(render({ kind = "col", key = "bgh", bg = "#123456" }).bg, "#123456")
eq(hv.hover.color, "Accent")
eq(hv.tooltip, "tip")
eq(hv.cursor, "text")
eq(hv.opacity, 0.5)

local anim = render({ kind = "text", key = "an", spans = { { text = "x" } }, animate = 150 })
eq(anim.transition, 150)
eq(anim.id, "canvas:k:an")

local scr = render({ kind = "col", key = "sc", scroll = true, max_height = 3 })
eq(scr.overflow, "scroll")
eq(scr.id, "canvas:k:sc")
eq(scr.max_height, 54)

local nofocus = render({ kind = "row", key = "f", focusable = false, on_click = function() end })
eq(nofocus.focusable, false, "focusable = false is passed on a clickable node")
eq(render({ kind = "row", key = "f2", focusable = true, on_click = function() end }).focusable, nil, "the default is left alone")
eq(render({ kind = "row", key = "f3", focusable = true }).focusable, true, "an explicit focusable is passed")

local typed
local field = render({ kind = "input", key = "name", value = "Ann", placeholder = "Your name",
  on_change = function(t) typed = t end, on_submit = function() end })
eq(field.id, "canvas:k:name")
eq(field.text_input.value, "Ann")
eq(field.text_input.placeholder, "Your name")
eq(field.focus.border_color, "Accent")
field.text_input.on_change("Bob")
eq(typed, "Bob", "on_change gets the text")
local bad = render({ kind = "input", key = "mail", problem = "must be an email address" })
eq(bad[1].id, "canvas:k:mail")
eq(bad[1].border_color, "ErrorMsg")
eq(bad[2].text, "must be an email address")
local sized_bad = render({ kind = "input", key = "mail2", problem = "x", width = 10, grow = 1 })
eq(sized_bad.width, 80, "a problem keeps the layout on the outer box")
eq(sized_bad.grow, 1)
eq(sized_bad[1].width, nil)

local im = render({ kind = "image", key = "i", src = "/tmp/x.png", alt = "logo", width = 10, height = 4 })
eq(im.image.path, "/tmp/x.png")
eq(im.width, 80)
eq(im.height, 72)
eq(im.tooltip, "logo")

package.loaded["bone.desktop.markdown"] = { nodes = function(text, group, opts)
  return { { spans = { { text = text } } }, { spans = { { text = group .. ":" .. opts.width } } } }
end }
local md = render({ kind = "markdown", key = "m", text = "# T" })
eq(md[2].spans[1].text, "Normal:400", "markdown helper gets the width")
package.loaded["bone.desktop.markdown"] = nil
local plain = render({ kind = "markdown", key = "m2", text = "a\n\nb" })
eq(#plain, 2, "without the helper, one node per paragraph")
eq(plain[2].spans[1].text, "b")

local code = render({ kind = "code", key = "c", text = "x = 1" })
eq(code.bg, "CodeBlock")
eq(code.overflow, "hidden")
eq(code[1].text, "x = 1")
eq(code[1].font, "mono")

local sp = render({ kind = "row", key = "sr", children = {
  { kind = "space", key = "a", space = 3 },
  { kind = "space", key = "b", space = true },
} })
eq(sp[1].width, 24, "space in a row is wide")
eq(sp[2].grow, 1)
local sc2 = render({ kind = "col", key = "sc2", children = { { kind = "space", key = "c", space = 2 } } })
eq(sc2[1].height, 36, "space in a column is tall")

local er = render({ kind = "error", key = "e", text = "boom" })
eq(er.spans[1].color, "ErrorMsg")
eq(er.spans[1].text, "boom")

local unk = render({ kind = "weird", key = "w" })
near(#unk.spans[1].text, #"canvas: unknown kind weird", "unknown kinds show a one-line error")

local throws = render({ kind = "draw", key = "bad", width = 2, height = 2, shapes = { { shape = "rect", on_click = function() end } } })
eq(throws.spans[1].text:sub(1, 8), "canvas: ", "a bad node is an error line")

local rd = render({ kind = "draw", key = "d", width = 4, height = 2, shapes = {
  { shape = "rect", x = 1, y = 0, w = 2, h = 1, fill = "Accent", radius = 1 },
  { shape = "line", x1 = 0, y1 = 0, x2 = 4, y2 = 2, color = "#ff0000", width = 2 },
  { shape = "circle", x = 2, y = 1, r = 1, fill = "Dim" },
  { shape = "poly", points = { { 0, 0 }, { 1, 0 }, { 1, 1 } }, color = "Normal", closed = true, fill = "#00ff00" },
  { shape = "text", x = 0, y = 1, text = "hi", color = "Dim", align = "left" },
  { shape = "arc", x = 2, y = 1, r = 1, from = 0, to = 90, color = "Accent", width = 2 },
} })
local out = rd.canvas.draw({ width = 64, height = 36 })
eq(out[1].kind, "rect")
near(out[1].x, 16)
near(out[1].w, 32)
near(out[1].h, 18)
near(out[1].radius, 16)
eq(out[1].fill, "#44aaff", "tone resolved to hex")
eq(out[2].kind, "line")
near(out[2].x2, 64)
near(out[2].y2, 36)
eq(out[2].color, "#ff0000")
eq(out[3].kind, "circle")
near(out[3].x, 32)
near(out[3].r, 16)
eq(out[3].fill, "#888888", "a dim group resolves through its link")
eq(out[4].kind, "polyline")
near(out[4].points[2][1], 16)
near(out[4].points[3][2], 18)
eq(out[4].closed, true)
eq(out[5].kind, "text")
eq(out[5].text, "hi")
near(out[5].y, 27, "text sits in its cell row")
eq(out[5].color, "#888888")
near(out[6].points[1][1], 32)
near(out[6].points[1][2], 2)
near(out[6].points[#out[6].points][1], 48)
near(out[6].points[#out[6].points][2], 18)
eq(rd[1] and true or rd.canvas ~= nil, true, "a draw without overlays keeps its canvas")

local clicks = {}
local ov = render({ kind = "draw", key = "o", width = 4, height = 2, shapes = {
  { shape = "rect", x = 1, y = 0, w = 2, h = 1, fill = "Accent", tooltip = "Bar",
    on_click = function(e) clicks[#clicks + 1] = e end },
} })
local bar = ov[2]
eq(bar.left, "25.000%", "shape overlay sits at its place in the drawing")
eq(bar.top, "0.000%")
eq(bar.width, "50.000%")
eq(bar.height, "50.000%")
eq(bar.tooltip, "Bar")
eq(bar.cursor, "pointer")
rects["canvas:k:o:1"] = { x = 0, y = 0, w = 16, h = 18 }
bar.on_click({ x = 8, y = 9 })
near(clicks[1].fx, 0.5, "shape click fraction")
near(clicks[1].w, 2, "shape event size in cells")

local btnClicks = {}
rects["canvas:k:btn"] = { x = 100, y = 50, w = 80, h = 36 }
local btn = render({ kind = "col", key = "btn", width = 10, height = 2,
  on_click = function(e) btnClicks.click = e end,
  on_drag = function(e) btnClicks.drag = e end })
btn.on_click({ x = 40, y = 18 })
local e = btnClicks.click
near(e.x, 5)
near(e.y, 1)
near(e.w, 10)
near(e.h, 2)
near(e.fx, 0.5, "click fraction across the node")
near(e.fy, 0.5)
eq(btn.cursor, "pointer")
btn.on_drag({ x = 140, y = 68 })
near(btnClicks.drag.fx, 0.5, "drag pointer is made relative to the node")
near(btnClicks.drag.fy, 0.5)

local seen
local keyed = render({ kind = "row", key = "kb", on_key = { enter = function(ev) seen = ev.key end } })
eq(keyed.on_key("enter"), true, "a handled key is taken")
eq(seen, "enter")
eq(keyed.on_key("tab"), nil, "an unhandled key is not taken")

local hovered
local hv2 = render({ kind = "row", key = "hv", on_hover = function(h) hovered = h end })
hv2.on_hover(true)
eq(hovered, true, "on_hover gets a boolean")

RT.errors = {}
local failing = render({ kind = "col", key = "bad2", on_click = function() error("nope") end })
local before = #invalidated
failing.on_click({ x = 0, y = 0 })
assert(RT.errors.gui and RT.errors.gui:find("nope", 1, true), "handler errors are recorded")
eq(#invalidated, before + 1, "a failing handler redraws")

local ui = {}
now = 1000
local an1 = render({ kind = "draw", key = "an", width = 4, height = 2, animate = 100,
  shapes = { { shape = "circle", x = 0, y = 1, r = 1, fill = "Accent" } } }, ui)
eq(an1.canvas.fps, 0, "first show does not animate")
now = 1000
local an2 = render({ kind = "draw", key = "an", width = 4, height = 2, animate = 100,
  shapes = { { shape = "circle", x = 10, y = 1, r = 1, fill = "Accent" } } }, ui)
eq(an2.canvas.fps, 60, "a change animates at 60 fps")
eq(invalidated[#invalidated], 100, "a rebuild is due when it ends")
now = 1050
local mid = an2.canvas.draw({ width = 32, height = 36 })
near(mid[1].x, 70, "ease-out cubic at half time: 0.875 of the way")
now = 1100
local done = an2.canvas.draw({ width = 32, height = 36 })
near(done[1].x, 80, "the end value")
now = 1200
local an3 = render({ kind = "draw", key = "an", width = 4, height = 2, animate = 100,
  shapes = { { shape = "circle", x = 10, y = 1, r = 1, fill = "Accent" } } }, ui)
eq(an3.canvas.fps, 0, "after the animation the canvas stops")

local R = require("canvas.runtime")
local X = require("canvas.expand")
local opened
local stub = {
  cwd = function() return "/tmp" end,
  global_get = function() return {} end,
  global_set = function() end,
  changed = function() end,
  open = function(p) opened = p end,
}
for _, name in ipairs({ "send", "submit", "copy", "close", "move", "focus", "emit", "notify" }) do
  stub[name] = function() end
end
local rt = R.new({ id = "real", state = { name = "Ann", v = 0, over = false }, view = {
  { spans = { { text = "Hi {name}", tone = "accent", bold = true }, { text = "docs", link = "https://x.y" } }, key = "sp" },
  { input = "name", key = "name", placeholder = "Name" },
  { draw = {
    { poly = { { 0, 0 }, { 2, 0 }, { 2, 1 } }, color = "accent", fill = "#00ff00", closed = true },
    { circle = true, x = 2, y = 1, r = 1, fill = "accent" },
  }, width = 4, height = 2, key = "dr" },
  { col = { { text = "x" } }, key = "slider", width = 10, height = 2,
    on_drag = { set = { v = "{= event.fx}" } }, on_hover = { set = { over = "{= event.hover}" } } },
} }, stub, { key = "rk" })
local real = G.render(rt, X.tree(rt, { width = 50 }), 400, {})
eq(#real, 4, "every resolved child is rendered")
eq(real[1].spans[1].text, "Hi Ann", "a spans node renders as text")
eq(real[1].spans[1].color, "Accent")
eq(real[1].spans[2].link, true)
real[1].on_click({ x = 0, y = 0 })
eq(opened, "https://x.y", "a link span opens through the host")
eq(real[2].id, "canvas:rk:name")
real[2].text_input.on_change("Bob")
eq(rt:get("name"), "Bob", "typing writes the bound state")
local rdraw = real[3].canvas.draw({ width = 32, height = 36 })
eq(rdraw[1].kind, "polyline", "a real poly shape is drawn")
eq(#rdraw[1].points, 3)
eq(rdraw[1].fill, "#00ff00")
eq(rdraw[2].fill, "#44aaff")
rects["canvas:rk:slider"] = { x = 100, y = 50, w = 80, h = 36 }
real[4].on_drag({ x = 140, y = 68 })
near(rt:get("v"), 0.5, "a drag sets the fraction through the real handler")
real[4].on_press({ x = 80, y = 100 })
near(rt:get("v"), 1, "a press applies the drag and the fraction is clamped")
real[4].on_hover(true)
eq(rt:get("over"), true, "the real on_hover receives the boolean")

local cell = render({ kind = "text", key = "cell", width = 3, spans = { { text = "45" } } })
eq(cell.width, nil, "text that fits its cells may grow past them")
eq(cell.min_width, 24, "and keeps its cells as the least width")
eq(cell.wrap, false, "and stays on one line")
local para = render({ kind = "text", key = "para", width = 3, spans = { { text = "long words" } } })
eq(para.width, 24, "longer text keeps its width and wraps")
local rule = render({ kind = "text", key = "rule", truncate = true, wrap = false, spans = { { text = "───" } } })
eq(rule.text_overflow, "clip", "truncate with wrap false clips")
eq(render({ kind = "text", key = "cut", truncate = true, spans = { { text = "x" } } }).text_overflow, "ellipsis")

local srt = R.new({ id = "sub", state = { q = "", got = "" }, view = {
  { input = "q", key = "q", on_submit = { set = { got = "{= q}" } } },
} }, stub, { key = "sk" })
local sfield = G.render(srt, X.tree(srt, { width = 50 }), 400, {})[1]
sfield.text_input.on_change("milk")
eq(sfield.on_key("enter"), true, "enter in an input with on_submit is taken by the input")
eq(srt:get("got"), "milk", "so it submits in popups and panels too")
eq(sfield.on_key("x"), nil, "other keys pass")

local notes = R.new({ id = "notes", view = {
  { input = "draft", multiline = true, on_submit = { set = { saved = "{= event.value}" } } },
} }, stub, { key = "notes" })
local field = G.render(notes, X.tree(notes, { width = 50 }), 400, {})[1]
for _, key in ipairs({ "ctrl+enter", "ctrl+s" }) do
  local text = "first\n" .. key
  field.text_input.on_change(text)
  eq(field.on_key("enter"), nil, "plain Enter stays with the multiline editor")
  eq(field.on_key(key), true, "multiline takes " .. key)
  eq(notes:get("saved"), text, "multiline submits the latest text")
end

local shown = require("canvas").node({ text = "hello" }, 320)
eq(shown and shown.direction, "column", "node renders a view for embedding")
eq(require("canvas").node("x", 320), nil, "node needs a view")

print("canvas gui: ok")
