#!/usr/bin/env python3
"""
solv3d-mcp.py — Zero-dependency MCP server over stdio for solv3d.
Exposes: spec, eval, diagnose (6-view sheet), render, variants, inspect, verify_motion, export_clip, grasp.
"""
import base64
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_BIN = os.path.join(PROJECT_ROOT, ".build", "release", "solv3d.exe" if os.name == "nt" else "solv3d")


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


GRASP = {
    "exhaustive": {"type": "boolean"},
    "shape": {"type": "string", "enum": ["bottle", "box"]},
    "mass_g": {"type": "number", "exclusiveMinimum": 0, "maximum": 2000},
    "width_mm": {"type": "number", "minimum": 14, "maximum": 34, "description": "Neck diameter or box width"},
    "friction": {"type": "number", "minimum": 0.05, "maximum": 2},
    "force_cap": {"type": "number", "exclusiveMinimum": 0, "maximum": 150},
    "budget": {"type": "integer", "minimum": 1, "maximum": 100},
}

NATIVE_EXCHANGE = {
    "type": "boolean",
    "description": "Write mesh-based STEP and binary FBX in the CLI. Curved surfaces are tessellated.",
}

CLIP_FIELDS = {
    "script": {"type": "string"},
    "param": {"type": "string", "description": "Parameter and numeric interval, e.g. phase=0:1"},
    "frames": {"type": "integer", "minimum": 4, "maximum": 360},
    "clip": {"type": "string", "description": "GLB or glTF output path"},
    "fps": {"type": "integer", "minimum": 6, "maximum": 60},
}

TOOLS = [
    {
        "name": "export_clip",
        "description": "Write an animated GLB/glTF or rigged FBX, including rig() skins. No pose verification is performed.",
        "inputSchema": {
            "type": "object",
            "properties": {
                **CLIP_FIELDS,
                "clip": {"type": "string", "description": "GLB, glTF or skinned FBX output path"},
                "motions": {"type": "array", "items": {"type": "string"}, "minItems": 1, "maxItems": 7,
                            "description": "Template motion names to include in the same clip file"},
            },
            "required": ["script", "param", "clip"],
            "additionalProperties": False,
        },
    },
    {
        "name": "inspect",
        "description": "Inspect a local mesh or STEP/IGES/BREP solid, optionally converting its geometry. Requires the Python exchange environment.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {"type": "string", "minLength": 1},
                "export": {"type": "string", "minLength": 1},
                "scale": {"type": "number", "exclusiveMinimum": 0, "description": "Unitless mesh to metres"},
            },
            "required": ["path"],
            "additionalProperties": False,
        },
    },
    {
        "name": "verify_motion",
        "description": "Check sampled poses of an animated script, including both endpoints. Returns per-frame failures. No renderer or FFmpeg needed.",
        "inputSchema": {
            "type": "object",
            "properties": {
                **CLIP_FIELDS,
                "all_pairs": {"type": "boolean", "default": True},
            },
            "required": ["script", "param"],
            "additionalProperties": False,
        },
    },
    {
        "name": "grasp",
        "description": "Search pad dimensions and commanded closure for the example six-axis arm using MuJoCo. Returns trial metrics and local MJCF/URDF paths. Simulation only.",
        "inputSchema": {"type": "object", "properties": GRASP, "additionalProperties": False},
    },
    {
        "name": "spec",
        "description": "Return the compact solv3d DSL specification: primitives, constraints, solve() optimizer, ensures{} contracts, materials.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "eval",
        "description": "Evaluate a solv3d script, solve parameters, verify ensures{} contracts, and return geometry/physics/manufacturing diagnostics JSON.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string", "description": "solv3d (.s3d) script source"},
                "native_exchange": NATIVE_EXCHANGE,
                "exports": {"type": "array", "items": {"type": "string"}, "description": "GLB, STL, OBJ, MJCF XML and URDF. Built in glTF, 3MF, PLY, OFF, AMF, X3D and WRL. Optional exchange tools add STEP, IGES, BREP and USDZ. Blender adds FBX and BLEND."},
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
        "description": "Render with native path tracing, Metal, CPU preview or optional Blender Cycles. Transparent PNG uses native path tracing.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "script": {"type": "string"},
                "out": {"type": "string", "description": "Output PNG path"},
                "size": {"type": "string", "description": "WxH e.g. 1280x720"},
                "shutter": {"type": "string", "description": "Parameter exposure interval such as t=0:1"},
                "steps": {"type": "integer", "minimum": 2, "maximum": 32},
                "transparent": {"type": "boolean"},
                "spp": {"type": "integer", "description": "Samples per pixel"},
                "engine": {"type": "string", "enum": ["native", "trace", "cycles"], "description": "Cycles requires Blender."},
                "native_exchange": NATIVE_EXCHANGE,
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

    if name == "inspect":
        scale = arguments.get("scale", 1)
        if type(scale) not in (int, float) or not math.isfinite(scale) or scale <= 0:
            raise ValueError("Expected a positive scale")
        cli = ["inspect", os.path.abspath(arguments["path"]), "--scale", str(scale)]
        if "export" in arguments:
            cli += ["--export", os.path.abspath(arguments["export"])]
        rc, out, err = run_solv3d(cli)
        return {"content": [{"type": "text", "text": out or err}], "isError": rc != 0}

    if name in ("verify_motion", "export_clip"):
        verify = name == "verify_motion"
        if not verify and (not arguments.get("clip") or "all_pairs" in arguments):
            raise ValueError("export_clip requires a clip path and cannot verify poses")
        frames = arguments.get("frames", 48)
        all_pairs = arguments.get("all_pairs", verify)
        if type(frames) is not int or not (4 <= frames <= 360) or type(all_pairs) is not bool:
            raise ValueError("Expected 4..360 frames and a boolean all_pairs")
        with tempfile.TemporaryDirectory(dir=out_dir) as temp:
            report = os.path.join(temp, "motion.json")
            cli = ["animate", "--param", arguments["param"], "--frames", str(frames), "--report", report]
            if "motions" in arguments:
                motions = arguments["motions"]
                if verify or not isinstance(motions, list) or not all(isinstance(m, str) and m.isalpha() for m in motions):
                    raise ValueError("Expected a list of template motions for export_clip")
                cli += ["--motions", ",".join(motions)]
            clip = arguments.get("clip")
            if clip is not None:
                fps = arguments.get("fps", 24)
                formats = (".glb", ".gltf") if verify else (".glb", ".gltf", ".fbx")
                if type(fps) is not int or not (6 <= fps <= 60) or not clip.lower().endswith(formats):
                    raise ValueError(f"Expected a path ending in {formats} and 6..60 fps")
                if verify:
                    cli.append("--verify")
                cli += ["--out", os.path.abspath(clip), "--fps", str(fps)]
            else:
                cli.append("--check-only")
            if all_pairs:
                cli.append("--all-pairs")
            rc, out, err = run_solv3d(cli + ["-"], stdin_text=arguments["script"], timeout=300)
            if os.path.isfile(report):
                with open(report, encoding="utf-8") as f:
                    out = f.read()
            return {"content": [{"type": "text", "text": out or err}], "isError": rc != 0}

    if name == "grasp":
        cli = ["grasp"]
        for key, value in arguments.items():
            if key == "exhaustive" and type(value) is bool:
                if value:
                    cli.append("--exhaustive")
                continue
            spec = GRASP.get(key)
            if key == "exhaustive":
                raise ValueError("exhaustive must be boolean")
            if not spec or ("enum" in spec and value not in spec["enum"]) or (
                "enum" not in spec and (
                    type(value) not in (int, float) or (spec["type"] == "integer" and type(value) is not int)
                    or value > spec["maximum"] or value < spec.get("minimum", 0)
                    or value <= spec.get("exclusiveMinimum", -1) or not math.isfinite(value)
                )
            ):
                raise ValueError(f"Invalid grasp argument: {key}")
            cli += ["--" + key.replace("_", "-"), str(value)]
        folder = tempfile.mkdtemp(prefix="grasp-", dir=os.path.abspath(out_dir))
        rc, out, err = run_solv3d(cli + ["--out-dir", folder], timeout=600)
        payload = json.loads(out) if out.strip() else {"ok": False, "error": err}
        payload["out_dir"] = folder
        return {"content": [{"type": "text", "text": json.dumps(payload)}], "isError": rc != 0}

    if name == "spec":
        rc, out, err = run_solv3d(["spec"])
        return {"content": [{"type": "text", "text": out if rc == 0 else err}], "isError": rc != 0}

    if name == "eval":
        cli = ["eval", "--json"]
        if arguments.get("native_exchange"):
            cli.append("--native-exchange")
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
        if "shutter" in arguments:
            cli += ["--shutter", arguments["shutter"], "--steps", str(arguments.get("steps", 8))]
        elif "steps" in arguments:
            raise ValueError("steps needs a shutter interval")
        if arguments.get("transparent"):
            cli.append("--transparent")
        if "engine" in arguments:
            cli += ["--engine", arguments["engine"]]
        if "size" in arguments:
            cli += ["--size", str(arguments["size"])]
        if "spp" in arguments:
            cli += ["--spp", str(arguments["spp"])]
        if arguments.get("native_exchange"):
            cli.append("--native-exchange")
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
            try:
                arguments = params.get("arguments") or {}
                if not isinstance(arguments, dict):
                    raise ValueError("Expected named arguments")
                result = handle_call(params.get("name", ""), arguments)
            except (KeyError, OSError, ValueError, TypeError, subprocess.TimeoutExpired) as exc:
                result = {"content": [{"type": "text", "text": str(exc)}], "isError": True}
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
