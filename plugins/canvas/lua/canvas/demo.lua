local live = [[read a b c d e < /proc/loadavg; m=$(awk '/MemTotal/{t=$2}/MemAvailable/{v=$2}END{printf "%.1f", (t-v)/t*100}' /proc/meminfo); r=$(awk 'BEGIN{srand(); printf "[%d,%d,%d,%d,%d,%d]", rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10, rand()*90+10}'); printf '{"load":%s,"mem":%s,"tasks":"%s","bars":%s}' "$a" "$m" "$d" "$r"]]

return {
  id = "demo",
  title = "Canvas demo",
  place = "popup",
  refresh = { command = live, every = 2, ["for"] = 300 },
  state = {
    tab = 1, name = "", notify = true, size = "M", tags = { "fast" }, budget = 40, count = 0,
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
              { label = "Revenue", value = 48210, unit = " $", delta = "12%" },
              { label = "Orders", value = 1284, delta = -3.5 },
              { label = "Refunds", value = 37, delta = -8, good = "down" },
              { label = "Uptime", value = "99.98%", tone = "success" },
            } },
            { type = "chart", chart = "column", title = "Orders per day", height = 6,
              labels = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" },
              series = { { name = "this week", values = { 120, 180, 150, 210, 260, 190, 174 } },
                { name = "last week", values = { 110, 150, 160, 170, 220, 200, 150 } } } },
            { type = "chart", chart = "line", title = "Latency (ms)", height = 6, unit = "ms",
              labels = { "00:00", "04:00", "08:00", "12:00", "16:00", "20:00", "24:00" },
              series = { { name = "p95", values = { 180, 160, 210, 340, 290, 230, 190 } } } },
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
              { "api", "healthy", 182, 0 }, { "worker", "degraded", 940, 12 },
              { "billing", "healthy", 210, 1 }, { "search", "healthy", 95, 0 },
            } },
            { type = "list", items = { "Worker latency is up since 14:00", { text = "12 failed jobs", tone = "error" } } },
          },
        },
        {
          label = "Form",
          blocks = {
            { type = "input", key = "name", label = "Name", placeholder = "your name" },
            { type = "text", text = "Hello, {name}!", when = "name", tone = "accent" },
            { type = "toggle", key = "notify", label = "Email me when it ships" },
            { type = "choice", key = "size", label = "Size", options = { "S", "M", "L", "XL" } },
            { type = "choice", key = "tags", label = "Tags", multiple = true, options = { "fast", "cheap", "good" } },
            { type = "slider", key = "budget", label = "Budget", min = 0, max = 100, step = 5, unit = "k" },
            { type = "row", blocks = {
              { type = "button", label = "−", action = { add = { count = -1 } } },
              { type = "button", label = "+", action = { add = { count = 1 } } },
              { type = "button", label = "Reset", action = { set = { count = 0, name = "" } } },
            } },
            { type = "text", text = "Count: {count}" },
            { type = "button", label = "Submit", primary = true, action = { send = "submitted the form" } },
          },
        },
      },
    },
  },
}
