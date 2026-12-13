local tmp = io.popen("mktemp -d"):read("*l")
local real_getenv = os.getenv

do
  local registered
  bone = {
    api_info = function() return { os = "linux" } end,
    tool = { register = function(spec) registered = spec end },
  }
  dofile("plugins/computer-windows/core.lua")
  assert(registered == nil, "must register nothing off Windows")
end

local W, H = 640, 320
local screen = {}
local function fill(v) for i = 1, W * H do screen[i] = v end end
fill("\0\0\0")

local clock = 100
local cursor = { x = 0, y = 0 }
local events, typed, encodes, starts = {}, {}, {}, {}
local token, down = "tok1", false
local replies, n = {}, 0

local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local OPS = {
  ping = function() return true end,
  time = function() clock = clock + 0.05; return clock end,
  monitors = function() return { { name = "DISPLAY1", x = 0, y = 0, w = W, h = H, scale = 1, focused = true } } end,
  grab = function(r)
    assert(r.w == W and r.h == H, "grab of the whole screen")
    write(r.path, string.format("P6\n%d %d\n255\n", W, H) .. table.concat(screen))
    clock = clock + 0.05
    return clock
  end,
  encode = function(r) encodes[#encodes + 1] = r; write(r.dst, "PNG"); return true end,
  active = function() return { class = "notepad.exe", title = "Untitled" } end,
  window_at = function() return { class = "regedit.exe", title = "Registry", admin = true } end,
  move = function(r) cursor.x, cursor.y = r.x, r.y; return true end,
  cursor = function() return { x = cursor.x, y = cursor.y } end,
  click = function()
    for y = cursor.y, cursor.y + 3 do
      for x = cursor.x, cursor.x + 3 do screen[y * W + x + 1] = "\255\255\255" end
    end
    return true
  end,
  keys = function(r) for _, e in ipairs(r.events) do events[#events + 1] = e end; return true end,
  type = function(r) typed[#typed + 1] = r.text; return true end,
  warm = function() return true end,
  windows = function()
    return { { id = "0x10", class = "regedit.exe", title = "Registry", focused = true, screen = "DISPLAY1",
      minimized = false, maximized = true, admin = true, x = 0, y = 0, w = 320, h = 160 } }
  end,
  dispatch = function(r) return "focus notepad.exe — " .. r.command end,
  status = function() return { pillow = "11.0.0", python = "3.12.1", rapidocr = false } end,
}

local function reply(v)
  n = n + 1
  local key = "J" .. n
  replies[key] = v
  return key
end

local python = tmp .. "/pythonw.exe"
write(python, "")
local settings = { ["computer-windows.windows_python"] = python }
os.getenv = function(k)
  if k == "LOCALAPPDATA" then return tmp end
  if k == "PATH" or k == "APPDATA" then return nil end
  return real_getenv(k)
end

local registered, health
local state_path = tmp .. "\\bone-computer\\helper.json"
bone = {
  api_info = function() return { os = "windows" } end,
  settings = { get = function(k) return settings[k] end },
  plugin = { current = function() return { dir = tmp .. "\\plugin" } end },
  fs = { mkdir = function() return true end },
  sleep = function() end,
  json = {
    null = setmetatable({}, { __tostring = function() return "null" end }),
    decode = function(s)
      local v = replies[s]
      if v == nil then error("bad json " .. tostring(s)) end
      return v
    end,
  },
  system = function(cmd)
    starts[#starts + 1] = cmd
    down = false
    token = "tok" .. #starts
    write(state_path, reply({ port = 4000 + #starts, token = token }))
    return { code = 0, stdout = "", stderr = "" }
  end,
  http = function(req)
    if down then error("connection refused") end
    assert(req.url == "http://127.0.0.1:" .. (4000 + #starts) .. "/", req.url)
    if req.body.token ~= token then return { status = 403, body = reply({ error = "bad token" }) } end
    local fn = OPS[req.body.op]
    assert(fn, "unknown op " .. tostring(req.body.op))
    return { status = 200, body = reply({ result = fn(req.body) }) }
  end,
  tool = { register = function(spec) registered = spec end },
  health = function(name, fn) assert(name == "computer-windows"); health = fn end,
}

dofile("plugins/computer-windows/core.lua")
assert(registered and registered.name == "windows_computer", "registers windows_computer")
for _, a in ipairs(registered.parameters.properties.action.enum) do
  assert(not a:match("^tree_"), "no tree actions without agent-desktop")
end

local ctx = { session_id = "chat/1" }

local text, err, images
local ok, e = pcall(registered.run, { action = "click", coordinate = { 1, 1 } }, ctx)
assert(not ok and tostring(e):find("screenshot first", 1, true), tostring(e))
assert(#starts == 1, "the first call starts the helper")
assert(starts[1]:find("Start-Process -WindowStyle Hidden -FilePath '" .. python .. "'", 1, true), starts[1])
assert(starts[1]:find('--state "' .. state_path .. '"', 1, true), starts[1])

text, err, images = registered.run({ action = "screenshot" }, ctx)
assert(text:find("Screen DISPLAY1, 640x320 image. Focused window: notepad.exe — Untitled.", 1, true), text)
assert(images and images[1]:find("chat_1-screen.png", 1, true), "screenshot image")
assert(encodes[#encodes].w == 640 and encodes[#encodes].crop == nil, "full frame")

text, err, images = registered.run({ action = "click", coordinate = { 100, 50 } }, ctx)
assert(cursor.x == 100 and cursor.y == 50, "pointer at the image pixel")
assert(text:find("left-clicked at (100, 50). Under the pointer: regedit.exe — Registry.", 1, true), text)
assert(text:find("runs as administrator", 1, true), text)
assert(text:find("Only the part that changed is shown: region [0, 0, 240, 120]", 1, true), text)
local crop = encodes[#encodes].crop
assert(crop[1] == 0 and crop[2] == 0 and crop[3] == 240 and crop[4] == 120, "changed-region crop")
assert(images and images[1]:find("change.png", 1, true), "change image")

text = registered.run({ action = "key", keys = "ctrl+shift+t" }, ctx)
assert(text:find("Pressed ctrl+shift+t.\nNo visible change on DISPLAY1", 1, true), text)
local want = { { 0xA2, true }, { 0xA0, true }, { 0x54, true }, { 0x54, false }, { 0xA0, false }, { 0xA2, false } }
assert(#events == #want, "six key events")
for i, w in ipairs(want) do assert(events[i][1] == w[1] and events[i][2] == w[2], "key event " .. i) end

ok, e = pcall(registered.run, { action = "key", keys = "ctrl+nope" }, ctx)
assert(not ok and tostring(e):find("unknown key nope", 1, true), tostring(e))

down = true
text = registered.run({ action = "type", text = "héllo\n", screenshot = false }, ctx)
assert(text == "Typed 7 characters.", text)
assert(#starts == 2 and typed[1] == "héllo\n", "a dead helper is started again and the call retried")

token = "rotated"
text = registered.run({ action = "wait", seconds = 0, screenshot = false }, ctx)
text = registered.run({ action = "windows" }, ctx)
assert(#starts == 3, "a helper that refuses the token is replaced")
assert(text:find('* 0x10  regedit.exe  "Registry"  DISPLAY1, maximized, administrator  box [0, 0, 320, 160]', 1, true), text)

text = registered.run({ action = "batch", steps = { { action = "move", coordinate = { 5, 6 } }, { action = "dispatch", dispatcher = "focus notepad" } }, screenshot = false }, ctx)
assert(text:find("1. Moved the pointer to (5, 6).", 1, true) and text:find("2. focus notepad.exe — focus notepad.", 1, true), text)

local status, msg = health()
assert(status == "warn" and msg:find("Python 3.12.1, Pillow 11.0.0", 1, true) and msg:find("RapidOCR", 1, true), msg)

os.getenv = real_getenv
os.execute("rm -rf '" .. tmp .. "'")
print("computer_windows_test ok")
