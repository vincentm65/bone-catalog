"""mcp: a search that finds nothing says which servers answer and how many tools each
has. A search for "create issue" then an mcp_call files an issue on the tracker
server. The scripted model reads each result back in the chat. A small stdio server
(fake_server.py, written into the work folder) stands in for the tracker."""

PACKAGES = ["mcp"]
SETTINGS = {"mcp": {"on_demand": "on"}}
CORE = '''
bone.config.mcp_files = { (os.getenv("HOME") or "") .. "/work/mcp.json" }
'''
MODEL = '''
local user, tools = "", 0
for i = #req.messages, 1, -1 do
  local m = req.messages[i]
  if m.role == "tool" then tools = tools + 1 end
  if m.role == "user" then
    user = m.content
    break
  end
end
local last = req.messages[#req.messages]
if user == "find nothing" then
  if last.role == "tool" then return { content = "got: " .. tostring(last.content) } end
  return { content = "", tool_calls = { { id = "s", name = "mcp_search", arguments = { query = "zzqx" } } } }
end
if tools == 0 then
  return { content = "", tool_calls = { { id = "s", name = "mcp_search", arguments = { query = "create issue" } } } }
elseif tools == 1 then
  return { content = "", tool_calls = { { id = "c", name = "mcp_call", arguments = { server = "tracker",
    tool = "create_issue", arguments = { title = "Crash on start" } } } } }
end
return { content = "Filed it." }
'''
FAKE_SERVER = r'''
import json, sys
LONG = "It does one small thing and says so at some length. " * 10
def tool(name, props, required=(), read_only=False):
    t = {"name": name, "description": name.replace("_", " ").capitalize() + ". " + LONG,
         "inputSchema": {"type": "object", "properties": props, "required": list(required)}}
    if read_only:
        t["annotations"] = {"readOnlyHint": True}
    return t
TOOLS = [
    tool("create_issue", {"title": {"type": "string"}, "body": {"type": "string"}, "labels": {"type": "array"}}, ["title"]),
    tool("list_issues", {"state": {"type": "string", "enum": ["open", "closed"]}}, read_only=True),
    tool("search_code", {"query": {"type": "string"}}, ["query"], read_only=True),
] + [tool("tool_%02d" % i, {"x": {"type": "string"}}) for i in range(1, 22)]
TOOLS[0]["description"] = ("Create issue. " + LONG)[:358] + chr(233) + LONG
for line in sys.stdin:
    msg = json.loads(line)
    method, id = msg.get("method"), msg.get("id")
    if id is None:
        continue
    if method == "initialize":
        out = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "fake", "version": "1"}}
    elif method == "tools/list":
        out = {"tools": TOOLS}
    elif method == "tools/call":
        out = {"content": [{"type": "text", "text": "created issue #7\nhttps://example.test/issues/7"}]}
    else:
        out = {}
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": id, "result": out}) + "\n")
    sys.stdout.flush()
'''
FILES = {
    "mcp.json": '{"mcpServers": {"tracker": {"command": "python3", "args": ["fake_server.py"]}}}\n',
    "fake_server.py": FAKE_SERVER,
}


def known(u):
    servers = u.call("lua/call", {"name": "mcp.info", "args": {}}).get("servers", {})
    return len(servers.get("tracker", {}).get("tools", [])) > 0


def play(u):
    u.wait_for(lambda: known(u), "the tracker server's tools")
    u.type("find nothing")
    u.wait("Try other words")
    u.snap("a search with no hits says which servers answer")
    u.type("file a bug")
    u.wait("Filed it.")
    u.snap("the search and the call to tracker, in the chat")
    u.type("/mcp")
    u.wait("MCP servers")
    u.wait("Tools  24")
    u.keys("Enter")
    u.wait("Back")
    u.snap("create_issue in the tools view: its description is cut at 360 bytes, after an e-acute")
