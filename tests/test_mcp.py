#!/usr/bin/env python3
"""End-to-end verification test for solv3d-mcp.py over stdio JSON-RPC."""
import json
import importlib.util
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MCP = os.path.join(ROOT, "mcp", "solv3d-mcp.py")

proc = subprocess.Popen(
    [sys.executable, MCP],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)


def rpc(method, params=None, req_id=1):
    msg = {"jsonrpc": "2.0", "id": req_id, "method": method}
    if params is not None:
        msg["params"] = params
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()
    line = proc.stdout.readline()
    return json.loads(line)


try:
    r0 = rpc("initialize", {}, 1)
    assert r0["result"]["serverInfo"]["name"] == "solv3d", r0

    r1 = rpc("tools/list", {}, 2)
    tool_names = [t["name"] for t in r1["result"]["tools"]]
    assert set(tool_names) >= {"inspect", "grasp", "verify_motion", "spec", "eval", "diagnose", "render", "variants"}, tool_names

    r2 = rpc("tools/call", {"name": "spec", "arguments": {}}, 3)
    assert not r2["result"]["isError"]
    assert "Constraint-First" in r2["result"]["content"][0]["text"]

    script = """
    base = box(80mm, 80mm, 12mm, round=2mm) | z0(0) | mat("aluminum")
    pin  = cyl(r=12mm, h=40mm, round=2mm) | center_on(base) | mat("brass")
    ensures {
      watertight(base)
      watertight(pin)
      stands_upright(base)
      no_intersection(base, pin)
    }
    """
    r3 = rpc("tools/call", {"name": "eval", "arguments": {"script": script}}, 4)
    assert not r3["result"]["isError"], r3
    payload = json.loads(r3["result"]["content"][0]["text"])
    assert payload["ok"] is True
    assert payload["diagnostics"]["all_contracts_passed"] is True

    r4 = rpc("tools/call", {"name": "diagnose", "arguments": {"script": script}}, 5)
    assert not r4["result"]["isError"], r4
    assert len(r4["result"]["content"]) == 2
    assert r4["result"]["content"][1]["type"] == "image"

    trace = rpc("tools/call", {"name": "render", "arguments": {
        "script": script, "engine": "trace", "transparent": True, "size": "96x72", "spp": 2,
    }}, 15)["result"]
    assert not trace["isError"], trace["content"][0]["text"][:200]
    assert json.loads(trace["content"][0]["text"])["gpu"] == "solv3d CPU trace"
    assert trace["content"][1]["data"].startswith("iVBORw0KGgo")

    for i, args in enumerate([{"budget": 101}, {"shape": "sphere"}, {"out_dir": "/"}], 6):
        bad = rpc("tools/call", {"name": "grasp", "arguments": args}, i)
        assert bad["result"]["isError"], bad
    bad = rpc("tools/call", {"name": "eval", "arguments": {"script":
              "a = box(1,1,1)\nb = box(1,1,1)\nensures { no_intersection(a,b) }"}}, 10)
    assert bad["result"]["isError"] and not json.loads(bad["result"]["content"][0]["text"])["ok"]

    motion = rpc("tools/call", {"name": "verify_motion", "arguments": {
        "param": "t=0:1", "frames": 4,
        "script": "param t = 0 in [0,1]\na = box(1,1,1)\nb = box(1,1,1) | at(2-t*1.1,0,0)"
    }}, 11)["result"]
    assert motion["isError"]
    assert json.loads(motion["content"][0]["text"])["frames"][-1]["overlapping_pairs"] == [["a", "b"]]

    with tempfile.TemporaryDirectory() as folder:
        clip = os.path.join(folder, "motion.glb")
        exported = rpc("tools/call", {"name": "verify_motion", "arguments": {
            "param": "t=0:1", "frames": 5, "clip": clip,
            "script": "param t=0 in [0,1]\na=box(1,1,1)\nb=box(1,1,1) | at(2+t,0,0)"
        }}, 16)["result"]
        assert not exported["isError"] and os.path.getsize(clip) > 400, exported
        bird = os.path.join(folder, "bird.glb")
        source = 'param t=0 in [0,1]\na=box(1,1,1)\nrig("bird",motion="flap",phase=t)'
        flight = rpc("tools/call", {"name": "export_clip", "arguments": {
            "param": "t=0:1", "frames": 5, "clip": bird, "script": source, "motions": ["flap","idle"]
        }}, 17)["result"]
        assert not flight["isError"] and os.path.getsize(bird) > 400, flight
        assert not json.loads(flight["content"][0]["text"])["summary"]["verified"]
        step = os.path.join(folder, "plate.step")
        picture = rpc("tools/call", {"name": "render", "arguments": {
            "script": "param t=0 in [0,1]\na=box(1,1,1) | at(t,0,0)",
            "out": os.path.join(folder,"blur.png"), "size": "64x64", "spp": 1,
            "shutter": "t=0:1", "steps": 3, "native_exchange": True, "exports": [step]
        }}, 18)["result"]
        assert not picture["isError"] and os.path.getsize(step)>400, picture
    bad_scale = rpc("tools/call", {"name": "inspect", "arguments": {"path": "invalid.glb", "scale": 0}}, 12)
    assert bad_scale["result"]["isError"]
    if importlib.util.find_spec("OCP"):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "model.step")
            written = rpc("tools/call", {"name": "eval", "arguments": {
                "script": "part=box(20mm,10mm,3mm)", "exports": [path]}}, 13)["result"]
            assert not written["isError"], written
            read = rpc("tools/call", {"name": "inspect", "arguments": {"path": path}}, 14)["result"]
            assert not read["isError"] and json.loads(read["content"][0]["text"])["solids"] == 1, read
    print("MCP end-to-end test PASSED")
finally:
    proc.terminate()
    proc.wait(timeout=5)
