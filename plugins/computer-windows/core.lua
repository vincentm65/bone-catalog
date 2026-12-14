if not (bone.api_info and bone.api_info().os == "windows") then return end

local function setting(key, default)
  local v = bone.settings.get("computer-windows." .. key)
  if v == nil or v == "" then return default end
  return v
end

local function half(n) return math.floor(n / 2) end

local PLUGIN_DIR = bone.plugin.current().dir
local LOCAL = os.getenv("LOCALAPPDATA") or ((os.getenv("USERPROFILE") or "C:") .. "\\AppData\\Local")
local WORK = LOCAL .. "\\bone-computer"
local STATE = WORK .. "\\helper.json"
local HELPER = PLUGIN_DIR .. "\\win_helper.py"

local function python()
  return setting("windows_python", WORK .. "\\venv\\Scripts\\pythonw.exe")
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() end
  return f ~= nil
end

local function ps_quote(s)
  return "'" .. (tostring(s):gsub("'", "''")) .. "'"
end

local function move_file(src, dst)
  os.remove(dst)
  os.rename(src, dst)
end

local conn

local function read_state()
  local f = io.open(STATE, "rb")
  if not f then return nil end
  local raw = f:read("*a")
  f:close()
  local ok, s = pcall(bone.json.decode, raw)
  if ok and type(s) == "table" and tonumber(s.port) and type(s.token) == "string" then return s end
end

local function request(s, body, timeout)
  body.token = s.token
  local ok, r = pcall(bone.http, { url = "http://127.0.0.1:" .. math.floor(tonumber(s.port)) .. "/", method = "POST",
    body = body, timeout = timeout })
  if not ok then return nil, tostring(r) end
  if r == nil then error("cancelled", 0) end
  if r.status == 403 then return nil, "bad token" end
  local okd, d = pcall(bone.json.decode, r.body or "")
  if not okd or type(d) ~= "table" then return nil, "bad reply (HTTP " .. tostring(r.status) .. ")" end
  return d
end

local function ping(s)
  local d = request(s, { op = "ping" }, 2000)
  return d ~= nil and d.result == true
end

local function start_helper()
  local s = read_state()
  if s and ping(s) then return s end
  local py = python()
  if not exists(py) then
    error("no Python at " .. py .. "; set up the helper's Python as the computer-windows README says, "
      .. "or set computer-windows.windows_python", 0)
  end
  pcall(bone.fs.mkdir, WORK)
  os.remove(STATE)
  local args = '-I "' .. HELPER .. '" --state "' .. STATE .. '"'
  local r = bone.system("Start-Process -WindowStyle Hidden -FilePath " .. ps_quote(py) .. " -ArgumentList "
    .. ps_quote(args), { timeout = 15000 })
  if not r then error("cancelled", 0) end
  if r.timed_out or r.code ~= 0 then
    error("cannot start the helper: " .. (r.timed_out and "timed out" or tostring(r.stderr)), 0)
  end
  for _ = 1, 100 do
    bone.sleep(100)
    s = read_state()
    if s and ping(s) then return s end
  end
  error("the helper did not start; see " .. WORK .. "\\helper.log", 0)
end

local function call(op, req, timeout)
  local body = { op = op }
  for k, v in pairs(req or {}) do body[k] = v end
  timeout = timeout or 30000
  local s = conn or read_state()
  local d, why
  if s then d, why = request(s, body, timeout) end
  if not d then
    if s and ping(s) then error("the helper did not answer " .. op .. ": " .. tostring(why), 0) end
    conn = nil
    s = start_helper()
    d, why = request(s, body, timeout)
    if not d then error("the helper is not answering (" .. tostring(why) .. "); see " .. WORK .. "\\helper.log", 0) end
  end
  conn = s
  if d.error ~= nil and d.error ~= bone.json.null then error(tostring(d.error), 0) end
  if d.result == bone.json.null then return nil end
  return d.result
end

local function find_agent_desktop()
  local set = setting("agent_desktop_binary", nil)
  if set then return set end
  local dirs = {}
  for d in (os.getenv("PATH") or ""):gmatch("[^;]+") do dirs[#dirs + 1] = d end
  if os.getenv("APPDATA") then dirs[#dirs + 1] = os.getenv("APPDATA") .. "\\npm" end
  for _, d in ipairs(dirs) do
    local dir = d:gsub('"', ""):gsub("[\\/]+$", "")
    for _, ext in ipairs({ ".exe", ".cmd", ".bat" }) do
      local p = dir .. "\\agent-desktop" .. ext
      if exists(p) then return p end
    end
  end
end

local ad_binary = find_agent_desktop()
local tree_ok = ad_binary ~= nil

local function agent_desktop(argv, timeout)
  if not ad_binary then error("accessibility actions need agent-desktop (npm install -g agent-desktop)", 0) end
  local full = { ad_binary }
  for _, arg in ipairs(argv) do full[#full + 1] = arg end
  timeout = timeout or 30000
  local r = call("run", { argv = full, timeout = timeout }, timeout + 5000)
  if type(r) ~= "table" then error("agent-desktop did not run", 0) end
  if r.timed_out then error("agent-desktop timed out", 0) end
  local raw = r.stdout or ""
  local ok, result = pcall(bone.json.decode, raw)
  if not ok or type(result) ~= "table" then
    local detail = tostring(r.stderr or ""):gsub("%s+$", "")
    if detail == "" then detail = raw:gsub("%s+$", "") end
    error("agent-desktop returned invalid JSON" .. (detail ~= "" and (": " .. detail) or ""), 0)
  end
  return result
end

local function flags(out, args, list)
  for _, f in ipairs(list) do
    local v = args[f[2]]
    if f[3] then
      if v then out[#out + 1] = f[1] end
    elseif v ~= nil and v ~= "" then
      out[#out + 1] = f[1]; out[#out + 1] = tostring(v)
    end
  end
  return out
end

local function tree_args(args, command)
  return flags({ command }, args, {
    { "--app", "app" }, { "--window-id", "window_id" }, { "--session", "tree_session" }, { "--agent-id", "agent_id" },
  })
end

local function tree_timeout(ms, default)
  return tonumber(ms) and tonumber(ms) + 5000 or default
end

local function tree_ref(args, command, extra)
  if not args.ref or args.ref == "" then error("ref is required", 0) end
  local out = tree_args(args, command)
  out[#out + 1] = args.ref
  for _, value in ipairs(extra or {}) do out[#out + 1] = tostring(value) end
  return agent_desktop(out, 30000)
end

local function monitors()
  local list = call("monitors")
  if type(list) ~= "table" or #list == 0 then error("no screens found", 0) end
  return list
end

local function focused_monitor()
  for _, m in ipairs(monitors()) do
    if m.focused then return m.name end
  end
end

local frames = {}
local marks = {}

local function session_file(ctx, kind)
  return WORK .. "\\" .. tostring(ctx.session_id):gsub("[^%w%-_]", "_") .. "-" .. kind
end

local function pick_screen(mons, screen)
  if screen == "all" then
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for _, m in ipairs(mons) do
      x1, y1 = math.min(x1, m.x), math.min(y1, m.y)
      x2, y2 = math.max(x2, m.x + m.w), math.max(y2, m.y + m.h)
    end
    return { name = "all", x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
  end
  for _, m in ipairs(mons) do
    if (screen and m.name == screen) or (not screen and m.focused) then return m end
  end
  if screen then
    local names = {}
    for _, m in ipairs(mons) do names[#names + 1] = m.name end
    error("no screen " .. screen .. "; screens: " .. table.concat(names, ", ") .. ", all", 0)
  end
  return mons[1]
end

local function ppm_size(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local head = f:read(64) or ""
  f:close()
  local w, h = head:match("^P6%s+(%d+)%s+(%d+)")
  return tonumber(w), tonumber(h)
end

local function show_cursor() return setting("show_cursor", true) ~= false end

local function grab(rect, path, cursor)
  return call("grab", { x = rect.x, y = rect.y, w = rect.w, h = rect.h, path = path, cursor = cursor })
end

local function image_size(rect)
  local k = math.min((tonumber(setting("max_width", 1280)) or 1280) / rect.w, 1)
  return math.floor(rect.w * k + 0.5), math.floor(rect.h * k + 0.5)
end

local function active_title()
  local w = call("active")
  if type(w) == "table" then return string.format("%s — %s", w.class, w.title or "") end
  return "none"
end

local function frame_rect(ctx, screen)
  local mons = monitors()
  local frame = frames[ctx.session_id]
  local rect = pick_screen(mons, screen or (frame and frame.screen ~= "all" and frame.screen) or nil)
  return rect, mons
end

local function set_frame(ctx, rect, src, mons)
  local iw, ih = image_size(rect)
  local png = session_file(ctx, "screen.png")
  call("encode", { src = src, dst = png, w = iw, h = ih })
  local ref = session_file(ctx, "frame.ppm")
  move_file(src, ref)
  frames[ctx.session_id] = { screen = rect.name, x = rect.x, y = rect.y, w = rect.w, h = rect.h,
    iw = iw, ih = ih, ref = ref }
  marks[ctx.session_id] = nil
  local others = {}
  for _, m in ipairs(mons) do
    if m.name ~= rect.name then others[#others + 1] = m.name end
  end
  local text = string.format("Screen %s, %dx%d image. Focused window: %s.", rect.name, iw, ih, active_title())
  if #others > 0 and rect.name ~= "all" then
    text = text .. " Other screens: " .. table.concat(others, ", ") .. " (screenshot with screen=NAME or \"all\")."
  end
  return text, png
end

local ocr_warmed = false
local function warm_ocr()
  if ocr_warmed then return end
  ocr_warmed = true
  pcall(call, "warm")
end

local function screenshot(ctx, screen)
  local rect, mons = frame_rect(ctx, screen)
  warm_ocr()
  local src = session_file(ctx, "grab.ppm")
  grab(rect, src, show_cursor())
  return set_frame(ctx, rect, src, mons)
end

local function frame_of(ctx)
  local f = frames[ctx.session_id]
  if not f then error("take a screenshot first; coordinates are pixels of the latest screenshot", 0) end
  return f
end

local function to_global(ctx, xy, what)
  if type(xy) ~= "table" or tonumber(xy[1]) == nil or tonumber(xy[2]) == nil then
    error((what or "coordinate") .. " must be [x, y]", 0)
  end
  local f = frame_of(ctx)
  local x, y = tonumber(xy[1]), tonumber(xy[2])
  if x < 0 or y < 0 or x >= f.iw or y >= f.ih then
    error(string.format("(%d, %d) is outside the %dx%d screenshot", x, y, f.iw, f.ih), 0)
  end
  return math.floor(f.x + (x + 0.5) * f.w / f.iw), math.floor(f.y + (y + 0.5) * f.h / f.ih)
end

local function to_image(ctx, gx, gy)
  local f = frame_of(ctx)
  return math.floor((gx - f.x) * f.iw / f.w), math.floor((gy - f.y) * f.ih / f.h)
end

local function target(args, ctx, key)
  key = key or "coordinate"
  local mark = (key == "coordinate" and args.mark) or (key == "start" and args.start_mark) or nil
  if mark ~= nil then
    local list = marks[ctx.session_id]
    if not list then error("no marks; call marks first (they last until the next image)", 0) end
    local m = list[tonumber(mark)]
    if not m then error("no mark " .. tostring(mark) .. "; marks are 1-" .. #list, 0) end
    return m.gx, m.gy, string.format("mark %d %q", tonumber(mark), m.text)
  end
  if args[key] == nil then return nil end
  local gx, gy = to_global(ctx, args[key], key)
  return gx, gy, string.format("(%d, %d)", args[key][1], args[key][2])
end

local function move_to(gx, gy) call("move", { x = gx, y = gy }) end

local function cursor()
  local p = call("cursor")
  return p.x, p.y
end

local ADMIN_NOTE = " It runs as administrator, so Windows drops input to it unless bone runs as administrator too."

local function hit_note(gx, gy)
  local c = call("window_at", { x = gx, y = gy })
  if type(c) ~= "table" then return " Under the pointer: the desktop (no window)." end
  return string.format(" Under the pointer: %s — %s.%s", c.class, c.title or "", c.admin == true and ADMIN_NOTE or "")
end

local KEYS = {
  ["return"] = 0x0D, enter = 0x0D, escape = 0x1B, esc = 0x1B, tab = 0x09, backspace = 0x08,
  delete = 0x2E, del = 0x2E, insert = 0x2D, home = 0x24, ["end"] = 0x23,
  page_up = 0x21, pageup = 0x21, prior = 0x21, page_down = 0x22, pagedown = 0x22, next = 0x22,
  left = 0x25, up = 0x26, right = 0x27, down = 0x28, space = 0x20,
  ctrl = 0xA2, control = 0xA2, ctrl_l = 0xA2, control_l = 0xA2, ctrl_r = 0xA3, control_r = 0xA3,
  shift = 0xA0, shift_l = 0xA0, shift_r = 0xA1,
  alt = 0xA4, alt_l = 0xA4, alt_r = 0xA5, altgr = 0xA5,
  super = 0x5B, super_l = 0x5B, win = 0x5B, windows = 0x5B, meta = 0x5B, cmd = 0x5B, super_r = 0x5C,
  menu = 0x5D, caps_lock = 0x14, capslock = 0x14, num_lock = 0x90, scroll_lock = 0x91,
  print = 0x2C, printscreen = 0x2C, pause = 0x13,
  kp_multiply = 0x6A, kp_add = 0x6B, kp_subtract = 0x6D, kp_decimal = 0x6E, kp_divide = 0x6F, kp_enter = 0x10D,
  semicolon = 0xBA, [";"] = 0xBA, equal = 0xBB, ["="] = 0xBB, plus = 0xBB, comma = 0xBC, [","] = 0xBC,
  minus = 0xBD, ["-"] = 0xBD, period = 0xBE, ["."] = 0xBE, slash = 0xBF, ["/"] = 0xBF,
  grave = 0xC0, ["`"] = 0xC0, bracketleft = 0xDB, ["["] = 0xDB, backslash = 0xDC, ["\\"] = 0xDC,
  bracketright = 0xDD, ["]"] = 0xDD, apostrophe = 0xDE, ["'"] = 0xDE,
  volume_mute = 0xAD, volume_down = 0xAE, volume_up = 0xAF,
  media_next = 0xB0, media_prev = 0xB1, media_stop = 0xB2, media_play_pause = 0xB3,
  xf86audiomute = 0xAD, xf86audiolowervolume = 0xAE, xf86audioraisevolume = 0xAF,
  xf86audionext = 0xB0, xf86audioprev = 0xB1, xf86audioplay = 0xB3,
}
for i = 0, 25 do KEYS[string.char(97 + i)] = 0x41 + i end
for i = 0, 9 do
  KEYS[tostring(i)] = 0x30 + i
  KEYS["kp_" .. i] = 0x60 + i
end
for i = 1, 24 do KEYS["f" .. i] = 0x6F + i end

local function keycodes(chord)
  local codes = {}
  for name in tostring(chord):gmatch("[^+%s]+") do
    local code = KEYS[name:lower()]
    if not code then error("unknown key " .. name .. " in " .. chord, 0) end
    codes[#codes + 1] = code
  end
  if #codes == 0 then error("empty key", 0) end
  return codes
end

local function send_keys(seq, delay)
  call("keys", { events = seq, delay = delay or 0 }, 30000 + #seq * 250)
end

local function chord_events(codes, seq)
  for _, c in ipairs(codes) do seq[#seq + 1] = { c, true } end
  for i = #codes, 1, -1 do seq[#seq + 1] = { codes[i], false } end
end

local function with_modifiers(modifiers, fn)
  if not modifiers or modifiers == "" then return fn() end
  local codes = keycodes(modifiers)
  local down = {}
  for _, c in ipairs(codes) do down[#down + 1] = { c, true } end
  send_keys(down)
  local ok, err = pcall(fn)
  local up = {}
  for i = #codes, 1, -1 do up[#up + 1] = { codes[i], false } end
  send_keys(up)
  if not ok then error(err, 0) end
end

local ocr_cache = {}

local function same_file(a, b)
  local fa, fb = io.open(a, "rb"), io.open(b, "rb")
  local da, db = fa and fa:read("*a"), fb and fb:read("*a")
  if fa then fa:close() end
  if fb then fb:close() end
  return da ~= nil and da == db
end

local function ocr(ctx, rect)
  local path = session_file(ctx, "ocr.ppm")
  grab(rect, path, false)
  local key = string.format("%d,%d,%d,%d", rect.x, rect.y, rect.w, rect.h)
  local cached = ocr_cache[ctx.session_id]
  if cached and cached.key == key and same_file(path, cached.path) then
    return cached.phrases
  end
  local res = call("ocr", { path = path, key = tostring(ctx.session_id) .. ":" .. key }, 180000)
  if type(res) ~= "table" then error("OCR returned nothing", 0) end
  if res.error then error("OCR: " .. tostring(res.error), 0) end
  local k = rect.w / (ppm_size(path) or rect.w)
  local phrases = {}
  for _, p in ipairs(res.phrases or {}) do
    phrases[#phrases + 1] = { text = p.text, gx1 = rect.x + p.box[1] * k, gy1 = rect.y + p.box[2] * k,
      gx2 = rect.x + p.box[3] * k, gy2 = rect.y + p.box[4] * k }
  end
  local keep = session_file(ctx, "ocr-ref.ppm")
  move_file(path, keep)
  ocr_cache[ctx.session_id] = { key = key, path = keep, phrases = phrases }
  return phrases
end

local function region_rect(ctx, r)
  if r == nil then
    local f = frame_of(ctx)
    return { x = f.x, y = f.y, w = f.w, h = f.h }
  end
  if type(r) ~= "table" or #r ~= 4 then error("region must be [x1, y1, x2, y2]", 0) end
  local x1, y1 = to_global(ctx, { r[1], r[2] }, "region")
  local x2, y2 = to_global(ctx, { math.max(r[3] - 1, r[1]), math.max(r[4] - 1, r[2]) }, "region")
  return { x = x1, y = y1, w = math.max(x2 - x1, 1), h = math.max(y2 - y1, 1) }
end

local function image_box(ctx, p)
  local x1, y1 = to_image(ctx, p.gx1, p.gy1)
  local x2, y2 = to_image(ctx, p.gx2, p.gy2)
  return x1, y1, x2, y2
end

local function find_text(ctx, query, region)
  if not query or query:match("^%s*$") then error("text must be non-empty", 0) end
  local f = frame_of(ctx)
  local phrases = ocr(ctx, region_rect(ctx, region))
  local q = query:lower():gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  local qpat = "%f[%w]" .. q:gsub("%p", "%%%0") .. "%f[%W]"
  local ranked, best = {}, 0
  for _, p in ipairs(phrases) do
    local t = p.text:lower():gsub("%s+", " ")
    local rank = (t == q and 3) or (t:find(qpat) and 2) or (t:find(q, 1, true) and 1) or 0
    if rank > 0 then
      ranked[#ranked + 1] = { p = p, rank = rank }
      if rank > best then best = rank end
    end
  end
  local hits = {}
  for _, r in ipairs(ranked) do
    if r.rank == best and #hits < 20 then
      local x1, y1, x2, y2 = image_box(ctx, r.p)
      hits[#hits + 1] = string.format("[%d, %d]  box [%d, %d, %d, %d]  %q",
        half(x1 + x2), half(y1 + y2), x1, y1, x2, y2, r.p.text)
    end
  end
  if #hits == 0 then
    return string.format("%q not found on %s (OCR; try a shorter phrase, or zoom to read small text).", query, f.screen)
  end
  return string.format("%d match%s for %q on %s (center, then box x1,y1,x2,y2, in screenshot pixels; then the text):\n%s",
    #hits, #hits == 1 and "" or "es", query, f.screen, table.concat(hits, "\n"))
end

local function read_ppm(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  local w, h, off = data:match("^P6%s+(%d+)%s+(%d+)%s+%d+%s()")
  if not w then return nil end
  return { data = data, w = tonumber(w), h = tonumber(h), off = off }
end

local function diff_box(a, b)
  if not a or not b or a.w ~= b.w or a.h ~= b.h then return 0, 0, (b and b.w or 1), (b and b.h or 1) end
  local stride = a.w * 3
  local ad, bd = a.data, b.data
  local y1, y2
  local rows = {}
  for y = 0, a.h - 1 do
    local s = a.off + y * stride
    if ad:sub(s, s + stride - 1) ~= bd:sub(s, s + stride - 1) then
      y1 = y1 or y
      y2 = y
      rows[#rows + 1] = s
    end
  end
  if not y1 then return nil end
  local block, last = 16, math.floor((a.w - 1) / 16) * 16
  local x1, x2 = a.w, 0
  for _, s in ipairs(rows) do
    for bx = 0, math.min(x1, a.w) - 1, block do
      local p = s + bx * 3
      local n = math.min(block, a.w - bx) * 3
      if ad:sub(p, p + n - 1) ~= bd:sub(p, p + n - 1) then x1 = bx; break end
    end
    for bx = last, x2, -block do
      local p = s + bx * 3
      local n = math.min(block, a.w - bx) * 3
      if ad:sub(p, p + n - 1) ~= bd:sub(p, p + n - 1) then x2 = math.min(bx + block, a.w); break end
    end
  end
  return x1, y1, math.max(x2, x1 + 1), y2 + 1
end

local function settle(ctx, rect, before)
  local quiet = (tonumber(setting("settle_ms", 250)) or 250) / 1000
  local start = call("time")
  local last_change = start
  local paths = { session_file(ctx, "s1.ppm"), session_file(ctx, "s2.ppm") }
  local i, prev, streak = 0, before, 0
  while true do
    bone.sleep(25)
    i = i + 1
    local cur = paths[(i % 2) + 1]
    local t = grab(rect, cur, show_cursor())
    if same_file(prev, cur) then
      streak = 0
      if t - last_change >= quiet then return cur end
    else
      last_change, streak = t, streak + 1
      if streak >= 5 then return cur end
    end
    if t - start > 3 then return cur end
    prev = cur
  end
end

local function after_action(ctx, rect, mons, before, want_full)
  local src = settle(ctx, rect, before)
  local f = frames[ctx.session_id]
  local function full()
    local final = session_file(ctx, "grab.ppm")
    move_file(src, final)
    return set_frame(ctx, rect, final, mons)
  end
  if want_full or not f or f.screen ~= rect.name or f.w ~= rect.w or f.h ~= rect.h
    or setting("changed_region_only", true) == false then
    return full()
  end
  local x1, y1, x2, y2 = diff_box(read_ppm(f.ref), read_ppm(src))
  if not x1 then
    return string.format("No visible change on %s since the last image. Focused window: %s.",
      rect.name, active_title()), nil
  end
  local sw = ppm_size(src)
  local k = f.iw / sw
  local pad = 12
  local ix1, iy1 = math.max(0, math.floor(x1 * k) - pad), math.max(0, math.floor(y1 * k) - pad)
  local ix2, iy2 = math.min(f.iw, math.ceil(x2 * k) + pad), math.min(f.ih, math.ceil(y2 * k) + pad)
  local minw, minh = math.min(f.iw, 240), math.min(f.ih, 120)
  if ix2 - ix1 < minw then
    local c = half(ix1 + ix2)
    ix1 = math.max(0, math.min(c - half(minw), f.iw - minw)); ix2 = ix1 + minw
  end
  if iy2 - iy1 < minh then
    local c = half(iy1 + iy2)
    iy1 = math.max(0, math.min(c - half(minh), f.ih - minh)); iy2 = iy1 + minh
  end
  if (ix2 - ix1) * (iy2 - iy1) > 0.5 * f.iw * f.ih then return full() end
  local png = session_file(ctx, "change.png")
  call("encode", { src = src, dst = png, w = f.iw, h = f.ih, crop = { ix1, iy1, ix2, iy2 } })
  move_file(src, f.ref)
  marks[ctx.session_id] = nil
  return string.format("Only the part that changed is shown: region [%d, %d, %d, %d] of the %dx%d screenshot of %s, "
    .. "at the same scale (image pixel (x, y) is screenshot pixel (x + %d, y + %d)); the rest is unchanged. "
    .. "Focused window: %s.", ix1, iy1, ix2, iy2, f.iw, f.ih, rect.name, ix1, iy1, active_title()), png
end

local function draw_marks(src_png, dst_png, list, ctx)
  if #list == 0 then return src_png end
  local items = {}
  for i, m in ipairs(list) do
    local x1, y1, x2, y2 = image_box(ctx, m)
    local label = tostring(i)
    local lw = 6 * #label + 3
    local lx, ly = x1 - 3 - lw, half(y1 + y2) - 5
    if lx < 0 then lx, ly = math.max(0, x1 - 2), math.max(0, y1 - 12) end
    items[i] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2, lx = lx, ly = ly, lw = lw, label = label }
  end
  local ok = pcall(call, "marks", { src = src_png, dst = dst_png, items = items })
  return ok and dst_png or src_png
end

local function make_marks(args, ctx)
  local shot_text, png = screenshot(ctx, args.screen)
  local list = ocr(ctx, region_rect(ctx, nil))
  table.sort(list, function(a, b)
    if math.abs(a.gy1 - b.gy1) > 6 then return a.gy1 < b.gy1 end
    return a.gx1 < b.gx1
  end)
  local rows = {}
  for i, p in ipairs(list) do
    p.gx, p.gy = math.floor((p.gx1 + p.gx2) / 2), math.floor((p.gy1 + p.gy2) / 2)
    local x1, y1, x2, y2 = image_box(ctx, p)
    rows[#rows + 1] = string.format("%d  %q  [%d, %d]", i, p.text, half(x1 + x2), half(y1 + y2))
  end
  marks[ctx.session_id] = list
  local out = draw_marks(png, session_file(ctx, "marks.png"), list, ctx)
  return shot_text .. string.format("\n%d text marks (number, text, center in screenshot pixels). "
    .. "Act on one with mark=N instead of a coordinate, e.g. click {mark: 3}; marks last until the next image.\n%s",
    #list, table.concat(rows, "\n")), out
end

local function windows(ctx)
  local list = call("windows") or {}
  local f = frames[ctx.session_id]
  local rows = {}
  for _, c in ipairs(list) do
    local where = ""
    if f and tonumber(c.x) then
      local x1, y1 = to_image(ctx, c.x, c.y)
      local x2, y2 = to_image(ctx, c.x + c.w, c.y + c.h)
      if x2 > 0 and y2 > 0 and x1 < f.iw and y1 < f.ih then
        where = string.format("  box [%d, %d, %d, %d]", x1, y1, x2, y2)
      end
    end
    local info = tostring(c.screen)
    if c.minimized == true then info = info .. ", minimized" end
    if c.maximized == true then info = info .. ", maximized" end
    if c.admin == true then info = info .. ", administrator" end
    rows[#rows + 1] = string.format("%s%s  %s  %q  %s%s", c.focused == true and "* " or "  ", c.id, c.class,
      c.title or "", info, where)
  end
  return "Windows (* is focused; id, program, title, screen and state, box in screenshot pixels):\n"
    .. table.concat(rows, "\n")
    .. "\nInput to an administrator window is dropped unless bone runs as administrator too."
end

local BUTTONS = { left = true, right = true, middle = true }

local ACTIONS = {
  tree_status = function() return agent_desktop({ "status" }) end,
  tree_apps = function(args) return agent_desktop(tree_args(args, "list-apps")) end,
  tree_windows = function(args) return agent_desktop(tree_args(args, "list-windows")) end,

  tree_snapshot = function(args)
    local out = flags(tree_args(args, "snapshot"), args, {
      { "--root", "root" }, { "--surface", "surface" }, { "--max-depth", "max_depth" }, { "--timeout-ms", "timeout_ms" },
      { "--skeleton", "skeleton", true }, { "--interactive-only", "interactive", true },
      { "--compact", "compact", true }, { "--include-bounds", "include_bounds", true },
    })
    return agent_desktop(out, tree_timeout(args.timeout_ms, 30000))
  end,

  tree_find = function(args)
    local out = flags(tree_args(args, "find"), args, {
      { "--root", "root" }, { "--role", "role" }, { "--name", "name" }, { "--text", "text" }, { "--value", "value" },
      { "--description", "description" }, { "--limit", "limit" }, { "--nth", "nth" }, { "--timeout-ms", "timeout_ms" },
      { "--exact", "exact", true }, { "--first", "first", true }, { "--last", "last", true },
    })
    return agent_desktop(out, tree_timeout(args.timeout_ms, 30000))
  end,

  tree_get = function(args)
    return tree_ref(args, "get", args.property and { "--property", args.property } or {})
  end,
  tree_click = function(args) return tree_ref(args, "click") end,
  tree_type = function(args)
    if args.text == nil then error("text is required", 0) end
    return tree_ref(args, "type", { args.text })
  end,
  tree_set_value = function(args)
    if args.value == nil then error("value is required", 0) end
    return tree_ref(args, "set-value", { args.value })
  end,
  tree_wait = function(args)
    local out = flags(tree_args(args, "wait"), args, {
      { "--element", "ref" }, { "--window", "window" }, { "--text", "text" }, { "--timeout", "wait_timeout" },
      { "--predicate", "predicate" }, { "--value", "expected_value" },
    })
    return agent_desktop(out, tree_timeout(args.wait_timeout, 35000))
  end,

  screenshot = function(args, ctx) return screenshot(ctx, args.screen) end,

  marks = function(args, ctx) return make_marks(args, ctx) end,

  zoom = function(args, ctx)
    local r = args.region
    if type(r) ~= "table" or #r ~= 4 then error("region must be [x1, y1, x2, y2]", 0) end
    local rect = region_rect(ctx, r)
    local iw, ih = image_size(rect)
    local path = session_file(ctx, "zoom.png")
    call("zoom", { x = rect.x, y = rect.y, w = rect.w, h = rect.h, path = path, iw = iw, ih = ih })
    return string.format("Zoomed view of [%d, %d, %d, %d], %dx%d image. Coordinates still refer to the last screenshot.",
      r[1], r[2], r[3], r[4], iw, ih), path
  end,

  click = function(args, ctx)
    local button = args.button or "left"
    if not BUTTONS[button] then error("button must be left, right or middle", 0) end
    local count = math.max(1, math.min(3, tonumber(args.count) or 1))
    local gx, gy, where = target(args, ctx)
    if gx then move_to(gx, gy) end
    with_modifiers(args.modifiers, function() call("click", { button = button, count = count }) end)
    if not gx then gx, gy = cursor() end
    return string.format("%s-clicked%s%s.%s", button, count > 1 and (" x" .. count) or "",
      where and (" at " .. where) or "", hit_note(gx, gy))
  end,

  move = function(args, ctx)
    local gx, gy, where = target(args, ctx)
    if not gx then error("coordinate or mark is required", 0) end
    move_to(gx, gy)
    return "Moved the pointer to " .. where .. "." .. hit_note(gx, gy)
  end,

  drag = function(args, ctx)
    local sx, sy, from = target(args, ctx, "start")
    local ex, ey, to = target(args, ctx)
    if not sx or not ex then error("drag needs start (or start_mark) and coordinate (or mark)", 0) end
    move_to(sx, sy)
    with_modifiers(args.modifiers, function()
      call("button", { button = "left", down = true })
      local ok, err = pcall(function()
        local steps = 12
        for i = 1, steps do
          bone.sleep(15)
          move_to(math.floor(sx + (ex - sx) * i / steps), math.floor(sy + (ey - sy) * i / steps))
        end
        bone.sleep(30)
      end)
      call("button", { button = "left", down = false })
      if not ok then error(err, 0) end
    end)
    return string.format("Dragged from %s to %s.", from, to)
  end,

  scroll = function(args, ctx)
    local amount = math.max(1, math.min(30, tonumber(args.amount) or 3))
    local dir = args.direction or "down"
    local dx, dy = 0, 0
    if dir == "down" then dy = -amount elseif dir == "up" then dy = amount
    elseif dir == "right" then dx = amount elseif dir == "left" then dx = -amount
    else error("direction must be up, down, left or right", 0) end
    local gx, gy = target(args, ctx)
    if gx then move_to(gx, gy) end
    with_modifiers(args.modifiers, function() call("scroll", { dx = dx, dy = dy }) end)
    return string.format("Scrolled %s %d.", dir, amount)
  end,

  type = function(args)
    local text = tostring(args.text or "")
    if text == "" then error("text must be non-empty", 0) end
    local paste_min = tonumber(setting("paste_min_chars", 0)) or 0
    local n = select(2, text:gsub("[^\128-\191]", ""))
    if paste_min > 0 and n >= paste_min and not text:find("\n", 1, true) then
      call("clipboard", { text = text })
      local seq = {}
      chord_events(keycodes("ctrl+v"), seq)
      send_keys(seq, 12)
      return string.format("Pasted %d characters (ctrl+v).", n)
    end
    call("type", { text = text }, 30000 + n * 40)
    return string.format("Typed %d characters.", n)
  end,

  key = function(args)
    local keys = args.keys
    if type(keys) == "string" then keys = { keys } end
    if type(keys) ~= "table" or #keys == 0 then error("keys must be a chord like \"ctrl+s\" or a list of them", 0) end
    local times = math.max(1, math.min(50, tonumber(args["repeat"]) or 1))
    local chords = {}
    for _, k in ipairs(keys) do chords[#chords + 1] = keycodes(k) end
    local seq = {}
    for _ = 1, times do
      for _, codes in ipairs(chords) do chord_events(codes, seq) end
    end
    send_keys(seq, 12)
    return "Pressed " .. table.concat(keys, ", ") .. (times > 1 and (" x" .. times) or "") .. "."
  end,

  cursor_position = function(_, ctx)
    local px, py = cursor()
    local f = frame_of(ctx)
    local x, y = to_image(ctx, px, py)
    if x < 0 or y < 0 or x >= f.iw or y >= f.ih then
      return "The pointer is off the screenshot's screen (" .. f.screen .. ")."
    end
    return string.format("The pointer is at (%d, %d).%s", x, y, hit_note(px, py))
  end,

  wait = function(args)
    local ms = math.max(0, math.min(30000, (tonumber(args.seconds) or 1) * 1000))
    bone.sleep(ms)
    return string.format("Waited %.1f s.", ms / 1000)
  end,

  windows = function(_, ctx) return windows(ctx) end,

  dispatch = function(args)
    local d = tostring(args.dispatcher or "")
    if d:match("^%s*$") then error("dispatcher must be non-empty", 0) end
    return tostring(call("dispatch", { command = d })) .. "."
  end,

  find_text = function(args, ctx) return find_text(ctx, args.text, args.region) end,
}

local BATCHABLE = { click = true, move = true, drag = true, scroll = true, type = true, key = true,
  wait = true, dispatch = true }

ACTIONS.batch = function(args, ctx)
  local steps = args.steps
  if type(steps) ~= "table" or #steps == 0 then error("steps must be a non-empty list of actions", 0) end
  if #steps > 20 then error("at most 20 steps", 0) end
  local done = {}
  for i, step in ipairs(steps) do
    local fn = type(step) == "table" and BATCHABLE[step.action] and ACTIONS[step.action]
    if not fn then
      error(string.format("step %d: %s cannot be batched (only click, move, drag, scroll, type, key, wait, dispatch)",
        i, tostring(type(step) == "table" and step.action)), 0)
    end
    local ok, text = pcall(fn, step, ctx)
    if not ok then
      done[#done + 1] = string.format("%d. failed: %s (later steps not run)", i, tostring(text))
      return table.concat(done, "\n")
    end
    done[#done + 1] = string.format("%d. %s", i, text)
  end
  return table.concat(done, "\n")
end

local LOOKS = { screenshot = true, marks = true, zoom = true, find_text = true, windows = true,
  cursor_position = true }

local MAY_MOVE_FOCUS = { key = true, dispatch = true, batch = true }

local ACTION_NAMES = { "screenshot", "marks", "click", "move", "drag", "scroll", "type", "key", "batch", "zoom",
  "find_text", "windows", "dispatch", "cursor_position", "wait" }
if tree_ok then
  for _, a in ipairs({ "tree_status", "tree_apps", "tree_windows", "tree_snapshot", "tree_find", "tree_get",
    "tree_click", "tree_type", "tree_set_value", "tree_wait" }) do ACTION_NAMES[#ACTION_NAMES + 1] = a end
end

local DESCRIPTION = [[
Use this Windows desktop like a person: see the screen and drive the mouse, keyboard and windows of any app.

Coordinates are [x, y] pixels of the latest screenshot (top-left [0, 0]); the pointer is drawn in it. After an action you get the settled screen: the whole screenshot, only the region that changed (with its offset), or "No visible change". screenshot=false skips it.

Actions:
- screenshot {screen?}: the focused screen; screen = a monitor name (DISPLAY1, ...) or "all".
- marks {screen?}: a screenshot with every piece of text boxed and numbered, and the list. Then click {mark: N} (or move, scroll, drag) hits its center: more reliable than estimating pixels, especially for small targets.
- click {coordinate | mark, button?: left|right|middle, count?: 1-3, modifiers?: "ctrl+shift"}; with no target, clicks where the pointer is. Reports the window under the pointer.
- move {coordinate | mark}; drag {start | start_mark, coordinate | mark, modifiers?}
- scroll {coordinate? | mark?, direction: up|down|left|right, amount?: notches, default 3}
- type {text}: any Unicode into the focused window ("\n" presses Enter).
- key {keys: "ctrl+l" | ["ctrl+a", "Delete"], repeat?}: names like Return, Escape, Tab, BackSpace, Delete, Home, End, Page_Up, Up, F1-F24, space, win (super), alt, ctrl, shift, letters, digits, punctuation (US layout).
- batch {steps: [{action: "click", mark: 3}, {action: "type", text: "hi"}, {action: "key", keys: "Return"}]}: up to 20 click/move/drag/scroll/type/key/wait/dispatch steps, one screenshot at the end. Use it when you already know the next steps.
- zoom {region: [x1, y1, x2, y2]}: a sharper view of part of the screenshot, to read small text; coordinates stay those of the screenshot.
- find_text {text, region?}: OCR; where the text is, as click coordinates.
- windows: the top-level windows (id, program, title, screen, box) and which is focused.
- dispatch {dispatcher}: "focus TARGET", "close TARGET", "minimize TARGET", "maximize TARGET", "restore TARGET", where TARGET is an id from windows (0x...) or part of a title or program name (none: the focused window); "exec PROGRAM | FILE | URL [ARGS]" starts it as the Run box would, e.g. "exec notepad", "exec ms-settings:".
- cursor_position; wait {seconds?}

Prefer keyboard shortcuts, and windows + dispatch to switch apps (exec to launch them). Use marks or find_text to hit labelled targets. Check the result after each step. The lock screen and UAC prompts can't be seen or used.]]

if tree_ok then
  DESCRIPTION = DESCRIPTION .. [[


Accessibility tree (semantic, no pointer; refs last for one snapshot, STALE_REF needs a fresh one):
- tree_status; tree_apps; tree_windows
- tree_snapshot {app?, window_id?, root?, skeleton?, interactive?, compact?, max_depth?}
- tree_find {app?, window_id?, role?, name?, text?, value?, exact?, root?}: an element's ref.
- tree_get {ref, property?}; tree_click {ref}; tree_type {ref, text}; tree_set_value {ref, value}
- tree_wait {app?, ref?, text?, window?, wait_timeout?}
Prefer tree actions for semantic controls when the app exposes them; screenshots otherwise.]]
end

local point = { type = "array", items = { type = "integer" }, minItems = 2, maxItems = 2 }
local properties = {
  action = { type = "string", enum = ACTION_NAMES },
  coordinate = point,
  start = point,
  mark = { type = "integer", minimum = 1, description = "A number from the last marks call, instead of coordinate." },
  start_mark = { type = "integer", minimum = 1, description = "A number from the last marks call, instead of start." },
  region = { type = "array", items = { type = "integer" }, minItems = 4, maxItems = 4 },
  button = { type = "string", enum = { "left", "right", "middle" } },
  count = { type = "integer", minimum = 1, maximum = 3 },
  modifiers = { type = "string", description = "Keys held during a click, drag or scroll, e.g. \"ctrl\" or \"ctrl+shift\"." },
  direction = { type = "string", enum = { "up", "down", "left", "right" } },
  amount = { type = "integer", minimum = 1, maximum = 30 },
  text = { type = "string" },
  keys = { anyOf = { { type = "string" }, { type = "array", items = { type = "string" } } } },
  ["repeat"] = { type = "integer", minimum = 1, maximum = 50 },
  screen = { type = "string" },
  dispatcher = { type = "string" },
  seconds = { type = "number", minimum = 0, maximum = 30 },
  steps = { type = "array", items = { type = "object" }, description = "For batch: actions, each with its own arguments." },
  screenshot = { type = "boolean", description = "Return the screen after this action (default true for actions that change it); true forces the whole screenshot." },
}
if tree_ok then
  local tree_props = {
    app = { type = "string", description = "Accessibility application name from tree_apps." },
    window_id = { type = "string", description = "Accessibility window id from tree_windows." },
    ref = { type = "string", description = "Qualified accessibility ref from a tree snapshot or tree_find." },
    root = { type = "string", description = "Accessibility ref at which to start a scoped snapshot/search." },
    surface = { type = "string" },
    role = { type = "string" },
    name = { type = "string" },
    value = { type = "string" },
    description = { type = "string" },
    property = { type = "string", enum = { "text", "value", "title", "bounds", "role", "states" } },
    max_depth = { type = "integer", minimum = 0, maximum = 50 },
    timeout_ms = { type = "integer", minimum = 0, maximum = 120000 },
    wait_timeout = { type = "integer", minimum = 0, maximum = 120000 },
    expected_value = { type = "string" },
    predicate = { type = "string", enum = { "exists", "enabled", "visible", "actionable", "value" } },
    limit = { type = "integer", minimum = 0, maximum = 1000 },
    nth = { type = "integer", minimum = 0, maximum = 1000 },
    exact = { type = "boolean" },
    first = { type = "boolean" },
    last = { type = "boolean" },
    skeleton = { type = "boolean" },
    interactive = { type = "boolean" },
    compact = { type = "boolean" },
    include_bounds = { type = "boolean" },
    tree_session = { type = "string" },
    agent_id = { type = "string" },
  }
  for k, v in pairs(tree_props) do properties[k] = v end
end

bone.tool.register({
  name = "windows_computer",
  description = DESCRIPTION,
  parameters = { type = "object", properties = properties, required = { "action" } },
  needs_approval = true,
  run = function(args, ctx)
    local fn = ACTIONS[args.action]
    if not fn then return nil, "unknown action " .. tostring(args.action) end
    local acts = not LOOKS[args.action] and not tostring(args.action):match("^tree_")
    local want = args.screenshot
    if want == nil then want = setting("screenshot_after", true) end
    local before, rect, mons, focus_before
    if acts and want then
      rect, mons = frame_rect(ctx)
      before = session_file(ctx, "before.ppm")
      grab(rect, before, show_cursor())
      if MAY_MOVE_FOCUS[args.action] then focus_before = focused_monitor() end
    end
    local text, image = fn(args, ctx)
    if image then return text, nil, { image } end
    if type(text) == "table" then return text end
    if not (acts and want) then return text end
    if focus_before then
      local f = frames[ctx.session_id]
      local focus_now = focused_monitor()
      if focus_now and focus_now ~= focus_before and not (f and f.screen == "all") then
        local shot_text, path = screenshot(ctx, focus_now)
        return text .. "\nFocus moved to screen " .. focus_now .. ".\n" .. shot_text, nil, { path }
      end
    end
    local shot_text, path = after_action(ctx, rect, mons, before, args.screenshot == true)
    if path then return text .. "\n" .. shot_text, nil, { path } end
    return text .. "\n" .. shot_text
  end,
})

bone.health("computer-windows", function()
  local ok, st = pcall(call, "status", nil, 15000)
  if not ok then return "error", tostring(st) end
  if type(st) ~= "table" then return "error", "the helper gave no status" end
  if type(st.pillow) ~= "string" then
    return "error", "the helper's Python (" .. python() .. ") has no Pillow: uv pip install --python PYTHON pillow"
  end
  local works = "helper on Python " .. tostring(st.python) .. ", Pillow " .. st.pillow
  local notes = {}
  if st.rapidocr ~= true then
    notes[#notes + 1] = "find_text and marks need RapidOCR: uv pip install --python PYTHON rapidocr onnxruntime"
  end
  if not tree_ok then
    notes[#notes + 1] = "accessibility tree actions need agent-desktop (npm install -g agent-desktop)"
  end
  if #notes > 0 then return "warn", works .. "; " .. table.concat(notes, "; ") end
  return "ok", works .. (st.rapidocr == true and ", RapidOCR" or "") .. ", agent-desktop"
end)
