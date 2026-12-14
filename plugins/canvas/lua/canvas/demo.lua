local live = [[LC_ALL=C; export LC_ALL; if [ -r /proc/loadavg ] && [ -r /proc/meminfo ]; then read a b c d e < /proc/loadavg; m=$(awk '/MemTotal/{t=$2}/MemAvailable/{v=$2}END{printf "%.1f", t>0?(t-v)/t*100:0}' /proc/meminfo); else a=$(uptime 2>/dev/null | awk -F'load averages?: ' '{print $2}' | awk -F'[, ]+' '{print $1}'); a=${a:-0.5}; m=42.0; d="n/a"; fi; r=$(awk 'BEGIN{srand(); printf "[%d,%d,%d,%d,%d,%d]", rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10}'); printf '{"load":%s,"mem":%s,"tasks":"%s","bars":%s}' "$a" "$m" "$d" "$r"]]

local heat = {}
local day = os.time() - 7 * 26 * 86400
for i = 1, 7 * 26 do
  local v = (i * 37 + (i % 7) * 11) % 13
  if i % 7 == 6 or i % 7 == 0 then v = math.floor(v / 4) end
  heat[os.date("%Y-%m-%d", day + i * 86400)] = v
end

local people = {}
local names = { "Ada", "Bo", "Cy", "Di", "Ed", "Flo", "Gus", "Hal", "Ivy", "Jo", "Kai", "Lu", "Mo", "Ned" }
for i, n in ipairs(names) do
  people[i] = { n, (i * 7) % 12 + 1, (i * 53) % 900 + 100, i % 4 == 0 and { text = "away", tone = "warning" } or "here" }
end

return {
  id = "demo",
  title = "Canvas demo",
  place = "popup",
  refresh = { command = live, every = 2, ["for"] = 300 },
  state = {
    tab = 1, name = "", email = "", notify = true, size = "M", tags = { "fast" }, budget = 40, count = 0,
    seats = 2, ship = os.date("%Y-%m-%d", os.time() + 7 * 86400), picked = false, stage = "test",
    load = 0, mem = 0, tasks = "", bars = { 10, 20, 30, 40, 50, 60 },
  },
  blocks = {
    {
      type = "tabs", key = "tab",
      tabs = {
        {
          label = "Overview",
          blocks = {
            { type = "stats", items = {
              { label = "Revenue", value = 48210, prefix = "$", delta = "12%", trend = { 31, 33, 32, 38, 41, 40, 45, 48 } },
              { label = "Orders", value = 1284, delta = -3.5, trend = { 14, 13, 15, 12, 13, 12, 12.8 } },
              { label = "Refunds", value = 37, delta = -8, good = "down" },
              { label = "Uptime", value = "99.98%", tone = "success" },
            } },
            { type = "chart", chart = "column", title = "Orders per day (stacked)", height = 6, stacked = true,
              labels = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" },
              series = { { name = "this week", values = { 120, 180, 150, 210, 260, 190, 174 } },
                { name = "last week", values = { 110, 150, 160, 170, 220, 200, 150 } } } },
            { type = "chart", chart = "line", title = "Latency (ms)", height = 6, unit = "ms",
              labels = { "00:00", "04:00", "08:00", "12:00", "16:00", "20:00", "24:00" },
              series = { { name = "p95", values = { 180, 160, 210, 340, 290, 230, 190 } } } },
            { type = "chart", chart = "area", title = "Traffic by source", height = 6, stacked = true,
              labels = { "W1", "W2", "W3", "W4", "W5", "W6" },
              series = { { name = "search", values = { 40, 44, 52, 50, 61, 66 } },
                { name = "direct", values = { 20, 22, 21, 27, 25, 30 } },
                { name = "social", values = { 8, 12, 9, 15, 18, 14 } } } },
            { type = "chart", chart = "bar", title = "Profit by team", unit = "k", items = {
              { label = "Sales", value = 42 }, { label = "Support", value = -12 },
              { label = "R&D", value = -30 }, { label = "Ops", value = 18 } } },
            { type = "chart", chart = "spark", series = {
              { name = "cpu", values = { 3, 5, 4, 8, 12, 9, 7, 11, 15, 13, 9, 6, 8, 10 } },
              { name = "disk", values = { 40, 41, 41, 42, 44, 45, 45, 47, 48, 48, 49, 50, 52, 53 } },
            } },
          },
        },
        {
          label = "Live",
          blocks = {
            { type = "text", text = "Updated every 2 seconds by a shell command. Load {load}, tasks {tasks}.", tone = "dim" },
            { type = "stats", items = {
              { label = "Load (1 min)", bind = "load" },
              { label = "Memory used", bind = "mem", unit = "%" },
            } },
            { type = "progress", label = "Memory", bind = "mem", max = 100 },
            { type = "progress", label = "Load (of 4)", bind = "load", max = 4, tone = "warning" },
            { type = "chart", chart = "column", title = "Random", bind = "bars", height = 5,
              labels = { "a", "b", "c", "d", "e", "f" }, max = 100 },
          },
        },
        {
          label = "Breakdown",
          blocks = {
            { type = "row", blocks = {
              { type = "chart", chart = "pie", title = "Spend", items = {
                { label = "Rent", value = 1450 }, { label = "Food", value = 620 },
                { label = "Travel", value = 310 }, { label = "Other", value = 240 } } },
              { type = "chart", chart = "bar", title = "Top files", unit = " loc", items = {
                { label = "app.lua", value = 412 }, { label = "nodes.lua", value = 655 },
                { label = "lines.lua", value = 844 }, { label = "model.lua", value = 400 } } },
            } },
            { type = "table", columns = { "Service", "Status", "Latency", "Errors" }, rows = {
              { "api", { text = "healthy", tone = "success" }, 182, 0 },
              { "worker", { text = "degraded", tone = "warning" }, 940, { value = 12, tone = "error" } },
              { "billing", { text = "healthy", tone = "success" }, 210, 1 },
              { "search", { text = "healthy", tone = "success" }, 95, 0 },
            } },
            { type = "list", items = { "Worker latency is up since 14:00", { text = "12 failed jobs", tone = "error" } } },
            { type = "table", columns = { "Name", "Team", "Score", "Status" }, rows = people, page = 5, select = "picked" },
            { type = "text", text = "Picked: {picked}", when = "picked", tone = "accent" },
          },
        },
        {
          label = "More",
          blocks = {
            { type = "row", blocks = {
              { type = "gauge", label = "Disk", value = 72, unit = "%", tone = "warning" },
              { type = "kv", items = {
                { label = "Host", value = "web-01" }, { label = "Region", value = "us-west" },
                { label = "Uptime", value = "41 days", tone = "success" }, { label = "Kernel", value = "7.1.3" } } },
            } },
            { type = "tags", items = { "lua", "plugin", { text = "stable", tone = "success" },
              { text = "beta", tone = "warning" }, { text = "breaking", tone = "error" } } },
            { type = "timeline", items = {
              { time = "09:12", title = "Deploy started", text = "v2.4.0 to production" },
              { time = "09:20", title = "Health check failed", text = "worker-3 timed out", tone = "error" },
              { time = "09:24", title = "Rolled back", tone = "warning" },
              { time = "10:02", title = "Fixed and redeployed", tone = "success" } } },
            { type = "heatmap", values = heat, weeks = 26 },
            { type = "heatmap", rows = { "Mon", "Tue", "Wed" }, columns = { "6h", "12h", "18h", "24h" },
              values = { { 1, 4, 9, 2 }, { 0, 6, 12, 3 }, { 2, 3, 7, 8 } } },
          },
        },
        {
          label = "Form",
          blocks = {
            { type = "input", key = "name", label = "Name", placeholder = "your name", required = true },
            { type = "input", key = "email", label = "Email", placeholder = "you@example.com", format = "email" },
            { type = "text", text = "Hello, {name}!", when = "name", tone = "accent" },
            { type = "toggle", key = "notify", label = "Email me when it ships" },
            { type = "choice", key = "size", label = "Size", options = { "S", "M", "L", "XL" } },
            { type = "choice", key = "tags", label = "Tags", multiple = true, options = { "fast", "cheap", "good" } },
            { type = "slider", key = "budget", label = "Budget", min = 0, max = 100, step = 5, unit = "k" },
            { type = "number", key = "seats", label = "Seats", min = 1, max = 10 },
            { type = "date", key = "ship", label = "Ship on", min = os.date("%Y-%m-%d") },
            { type = "row", blocks = {
              { type = "button", label = "−", action = { add = { count = -1 } } },
              { type = "button", label = "+", action = { add = { count = 1 } } },
              { type = "button", label = "Reset", action = { set = { count = 0, name = "" } } },
              { type = "button", label = "Copy name", action = { copy = "{name}" } },
              { type = "button", label = "Open docs", tone = "accent", action = { open = "https://www.lua.org/manual/5.1/" } },
            } },
            { type = "text", text = "Count: {count}" },
            { type = "button", label = "Submit", primary = true, action = { send = "submitted the form" } },
          },
        },
        {
          label = "Flow",
          blocks = {
            { type = "flow", key = "stage",
              nodes = {
                { id = "plan", label = "Plan", tone = "success", action = { set = { stage = "plan" } } },
                { id = "build", label = "Build", tone = "success", action = { set = { stage = "build" } } },
                { id = "test", label = "Tests pass?", action = { set = { stage = "test" } } },
                { id = "fix", label = "Fix", tone = "warning", action = { set = { stage = "fix" } } },
                { id = "ship", label = "Ship", tone = "dim", action = { set = { stage = "ship" } } },
              },
              edges = {
                { from = "plan", to = "build" },
                { from = "build", to = "test" },
                { from = "test", to = "ship", label = "yes" },
                { from = "test", to = "fix", label = "no" },
                { from = "fix", to = "build", label = "retry" },
              } },
            { type = "text", text = "Stage: {stage}. Click a step to move there.", tone = "dim" },
          },
        },
      },
    },
  },
}
