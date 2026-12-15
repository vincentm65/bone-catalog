#!/usr/bin/env python3
"""skills.remove through real Bone 3 RPC: a folder's skill moves to
skills-backup and leaves the list; a skill registered in Lua and an unknown
name are refused.

Run: BONE_BIN=/path/to/bone3 python3 tests/skill_runtime_test.py
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BINARY = os.environ.get("BONE_BIN") or shutil.which("bone3") or shutil.which("bone")
if not BINARY:
    raise SystemExit("set BONE_BIN to a Bone 3 executable")

CONFIG = '''
bone.skill.register { name = "inline", description = "by hand", content = "hi" }
'''


def run(config: Path, calls: list[tuple[str, dict]]) -> list[dict]:
    lines = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocol_version": 0, "client_name": "skill-test"}}]
    for i, (method, params) in enumerate(calls, 1):
        lines.append({"jsonrpc": "2.0", "id": i, "method": method, "params": params})
    lines.append({"jsonrpc": "2.0", "id": len(calls) + 1, "method": "shutdown"})
    out = subprocess.run([BINARY, "--headless"], input="\n".join(json.dumps(l) for l in lines) + "\n",
                         capture_output=True, text=True, timeout=60,
                         env=dict(os.environ, BONE_CONFIG_DIR=str(config)))
    replies = {}
    for line in out.stdout.splitlines():
        msg = json.loads(line)
        if "id" in msg:
            replies[msg["id"]] = msg
    return [replies[i] for i in range(1, len(calls) + 1)]


def lua(name, args=None):
    return ("lua/call", {"name": name, "args": args or {}})


with tempfile.TemporaryDirectory(prefix="bone-skill-test-") as raw:
    config = Path(raw)
    shutil.copytree(ROOT / "plugins" / "skill", config / "plugins" / "skill")
    (config / "core.lua").write_text(CONFIG)
    for name in ("keep", "drop"):
        (config / "skills" / name).mkdir(parents=True)
        (config / "skills" / name / "SKILL.md").write_text(f"---\nname: {name}\ndescription: d\n---\nbody\n")

    removed, inline, unknown = run(config, [
        lua("skills.remove", {"name": "drop"}),
        lua("skills.remove", {"name": "inline"}),
        lua("skills.remove", {"name": "nope"}),
    ])
    after, = run(config, [lua("skills.list")])

    backup = Path(removed["result"]["backup"])
    assert backup.parent == config / "skills-backup", backup
    assert (backup / "SKILL.md").exists(), backup
    assert not (config / "skills" / "drop").exists()
    assert "registered in Lua" in inline["error"]["message"], inline
    assert "no skill named nope" in unknown["error"]["message"], unknown
    names = [s["name"] for s in after["result"]["skills"]]
    assert names == ["inline", "keep"], names

print("ok")
