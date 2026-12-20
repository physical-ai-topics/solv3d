#!/usr/bin/env python3
"""
solv3d-mcp.py — Zero-dependency MCP server over stdio for solv3d.
Exposes: spec, eval, diagnose (6-view sheet), render, variants, export.
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_BIN = os.path.join(PROJECT_ROOT, ".build", "release", "solv3d")


def find_bin():
    env_bin = os.environ.get("SOLV3D")
    if env_bin and os.path.isfile(env_bin):
        return env_bin
    if os.path.isfile(DEFAULT_BIN):
        return DEFAULT_BIN
    found = shutil.which("solv3d")
    if found:
        return found
    return DEFAULT_BIN


def run_solv3d(args, stdin_text=None, timeout=120):
    cmd = [find_bin()] + args
    proc = subprocess.run(
        cmd,
        input=stdin_text.encode("utf-8") if stdin_text is not None else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
    )
    out = proc.stdout.decode("utf-8", errors="replace")
    err = proc.stderr.decode("utf-8", errors="replace")
    return proc.returncode, out, err


TOOLS = [
    {
        "name": "spec",
        "description": "Return the compact solv3d DSL specification (~950 tokens): primitives, constraints, solve() optimizer, ensures{} contracts, materials.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "eval",
        "description": "Evaluate a solv3d script, solve parameters, verify ensures{} contracts, and return geometry/physics/manufacturing diagnostics JSON.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string", "description": "solv3d (.s3d) script source"},
                "exports": {"type": "array", "items": {"type": "string"}, "description": "Optional output file paths (.glb, .stl, .obj)"},
                "res": {"type": "integer", "description": "Mesh export voxel resolution (default 72)"},
            },
            "required": ["script"],
        },
    },
    {
        "name": "diagnose",
        "description": "Render the 6-View AI Agent Diagnostic Contact Sheet (Perspective, Front, Right, Top+COM, Cross-Section, 45° Overhang Heatmap) on Metal GPU and return both JSON diagnostics and the image.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string", "description": "solv3d (.s3d) script source"},
                "out": {"type": "string", "description": "Optional output PNG path"},
            },
            "required": ["script"],
        },
    },
    {
        "name": "render",
        "description": "Render a high-quality Metal GPU studio PBR image and optionally export GLB/STL/OBJ.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string"},
                "out": {"type": "string", "description": "Output PNG path"},
                "size": {"type": "string", "description": "WxH e.g. 1280x720"},
                "spp": {"type": "integer", "description": "Samples per pixel (1, 2, or 4)"},
                "exports": {"type": "array", "items": {"type": "string"}},
            },
            "required": ["script"],
        },
    },
    {
        "name": "variants",
        "description": "Render a parallel parameter sweep grid (4-9 design variants in one image) on Metal GPU in a single turn.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string"},
                "params": {"type": "array", "items": {"type": "string"}, "description": "Sweep ranges like ['r=32mm:55mm', 'h=75mm:120mm']"},
                "out": {"type": "string"},
                "count": {"type": "integer"},
            },
            "required": ["script", "params"],
        },
    },
]


def handle_call(name, arguments):
    out_dir = os.environ.get("SOLV3D_OUT_DIR", tempfile.gettempdir())
    os.makedirs(out_dir, exist_ok=True)

    if name == "spec":
        rc, out, err = run_solv3d(["spec"])
        return {"content": [{"type": "text", "text": out if rc == 0 else err}], "isError": rc != 0}

    if name == "eval":
        cli = ["eval", "--json"]
        for p in arguments.get("exports", []):
            cli += ["--export", p]
        if "res" in arguments:
            cli += ["--res", str(arguments["res"])]
        cli.append("-")
        rc, out, err = run_solv3d(cli, stdin_text=arguments["script"])
        return {"content": [{"type": "text", "text": out if rc == 0 else (err or out)}], "isError": rc != 0}

    if name == "diagnose":
        out_path = arguments.get("out") or os.path.join(out_dir, "solv3d_diagnose.png")
        rc, out, err = run_solv3d(["diagnose", "--json", "--out", out_path, "-"], stdin_text=arguments["script"])
        if rc != 0:
            return {"content": [{"type": "text", "text": err or out}], "isError": True}
        content = [{"type": "text", "text": out}]
        if os.path.isfile(out_path):
            with open(out_path, "rb") as f:
                b64 = base64.b64encode(f.read()).decode("ascii")
            content.append({"type": "image", "data": b64, "mimeType": "image/png"})
        return {"content": content, "isError": False}

    if name == "render":
        out_path = arguments.get("out") or os.path.join(out_dir, "solv3d_render.png")
        cli = ["render", "--json", "--out", out_path]
        if "size" in arguments:
            cli += ["--size", str(arguments["size"])]
        if "spp" in arguments:
            cli += ["--spp", str(arguments["spp"])]
        for p in arguments.get("exports", []):
            cli += ["--export", p]
        cli.append("-")
        rc, out, err = run_solv3d(cli, stdin_text=arguments["script"])
        if rc != 0:
            return {"content": [{"type": "text", "text": err or out}], "isError": True}
        content = [{"type": "text", "text": out}]
        if os.path.isfile(out_path):
            with open(out_path, "rb") as f:
                b64 = base64.b64encode(f.read()).decode("ascii")
            content.append({"type": "image", "data": b64, "mimeType": "image/png"})
        return {"content": content, "isError": False}

    if name == "variants":
        out_path = arguments.get("out") or os.path.join(out_dir, "solv3d_variants.png")
        with tempfile.NamedTemporaryFile("w", suffix=".s3d", delete=False) as tf:
            tf.write(arguments["script"])
            tmp_script = tf.name
        try:
            cli = ["variants", "--out", out_path]
            for p in arguments.get("params", []):
                cli += ["--param", p]
            if "count" in arguments:
                cli += ["--count", str(arguments["count"])]
            cli.append(tmp_script)
            rc, out, err = run_solv3d(cli)
            if rc != 0:
                return {"content": [{"type": "text", "text": err or out}], "isError": True}
            content = [{"type": "text", "text": out}]
            if os.path.isfile(out_path):
                with open(out_path, "rb") as f:
                    b64 = base64.b64encode(f.read()).decode("ascii")
                content.append({"type": "image", "data": b64, "mimeType": "image/png"})
            return {"content": content, "isError": False}
        finally:
            try:
                os.remove(tmp_script)
            except OSError:
                pass

    return {"content": [{"type": "text", "text": f"Unknown tool: {name}"}], "isError": True}


def main():
    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            req = json.loads(raw)
        except json.JSONDecodeError:
            continue
        req_id = req.get("id")
        method = req.get("method", "")
        params = req.get("params") or {}

        if method == "initialize":
            resp = {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "solv3d", "version": "0.1.0"},
                },
            }
        elif method == "notifications/initialized":
            continue
        elif method == "ping":
            resp = {"jsonrpc": "2.0", "id": req_id, "result": {}}
        elif method == "tools/list":
            resp = {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}
        elif method == "tools/call":
            result = handle_call(params.get("name", ""), params.get("arguments") or {})
            resp = {"jsonrpc": "2.0", "id": req_id, "result": result}
        else:
            if req_id is None:
                continue
            resp = {
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            }
        sys.stdout.write(json.dumps(resp) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
