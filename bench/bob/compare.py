"""Measure each CLI from process startup through GLB export on Apple Silicon.
Official Bob v1.3.1 macOS ARM64. .pipe inputs are from Bndrwe/bob bench/tasks, revision e12b6816b0ad36e447f79085de490c4e2308f094.
See BOB_LICENSE for the original MIT license. Triangle budgets differ between engines.
"""

import argparse
import hashlib
import json
import os
import platform
import shutil
import statistics
import struct
import subprocess
import time
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--bob", required=True, type=Path, help="Official Bob v1.3.1 macOS ARM64 binary")
parser.add_argument("--out-dir", type=Path, default=ROOT / "out/bob-comparison")
parser.add_argument(
    "--baseline", type=Path, help="Optional earlier solv3d release binary for a matched comparison"
)
parser.add_argument("--runs", type=int, default=21, help="Processes per engine and model, minimum 3")
args = parser.parse_args()
if args.runs < 3:
    parser.error("--runs must be at least 3")
baseline = args.baseline.resolve() if args.baseline else None
BOB = args.bob.resolve()
SOLV = ROOT / ".build/release/solv3d"
if (
    hashlib.sha256(BOB.read_bytes()).hexdigest()
    != "f054ea4d2e56578a40b0bf4747e82b73b8aa465f97d69c9d79936ca6441e358e"
):
    raise SystemExit("Expected official Bob v1.3.1 macOS ARM64")
HERE = args.out_dir.resolve()
HERE.mkdir(parents=True, exist_ok=True)
parts = ["gear_blank", "pipe_tee", "pegboard"]
for part in parts:
    for suffix in [".pipe", ".s3d"]:
        shutil.copyfile(Path(__file__).with_name(part + suffix), HERE / (part + suffix))
os.chdir(HERE)
env = {"HOME": str(HERE), "PATH": "/usr/bin:/bin"}


def timing(part, engine):
    if engine == "bob":
        cmd = [str(BOB), "eval", "--json", "--out", part + ".bob.glb", part + ".pipe"]
    else:
        binary = baseline if engine == "baseline" else SOLV
        cmd = [str(binary), "eval", "--json", "--export", f"{part}.{engine}.glb", part + ".s3d"]
    f = Path(part + "." + engine + ".glb")
    if f.exists():
        f.unlink()
    t0 = time.perf_counter_ns()
    p = subprocess.run(cmd, capture_output=True, env=env)
    elapsed = time.perf_counter_ns() - t0
    assert p.returncode == 0 and json.loads(p.stdout)["ok"] and f.read_bytes()[:4] == b"glTF", p.stderr
    return round(elapsed * 1e-6, 4)


def inspect_glb(path):
    b = path.read_bytes()
    jl = struct.unpack_from("<I", b, 12)[0]
    doc = json.loads(b[20 : 20 + jl])
    assert len(doc["meshes"]) == len(doc["meshes"][0]["primitives"]) == 1
    prim = doc["meshes"][0]["primitives"][0]

    def read(index):
        a = doc["accessors"][index]
        v = doc["bufferViews"][a["bufferView"]]
        offset = 28 + jl + v.get("byteOffset", 0) + a.get("byteOffset", 0)
        dtype = {5126: "<f4", 5125: "<u4", 5123: "<u2"}[a["componentType"]]
        k = {"SCALAR": 1, "VEC3": 3}[a["type"]]
        assert "byteStride" not in v
        return np.frombuffer(b, dtype=dtype, count=a["count"] * k, offset=offset).reshape(-1, k)

    xyz = read(prim["attributes"]["POSITION"]).astype(float)
    ids = read(prim["indices"]).reshape(-1, 3)
    tri = xyz[ids]
    pts, inv = np.unique(tri.reshape(-1, 3), return_inverse=True, axis=0)
    ids = inv.reshape(-1, 3)
    oriented = np.vstack([ids[:, [0, 1]], ids[:, [1, 2]], ids[:, [2, 0]]])
    edges, mult = np.unique(np.sort(oriented, axis=1), axis=0, return_counts=True)
    dupe = len(oriented) - len(np.unique(oriented, axis=0))
    vol = abs(np.einsum("ij,ij->", tri[:, 0], np.cross(tri[:, 1], tri[:, 2]))) / 6
    parents = list(range(len(pts)))

    def root(i):
        while parents[i] != i:
            parents[i] = parents[parents[i]]
            i = parents[i]
        return i

    for a, c in edges:
        parents[root(a)] = root(c)
    pieces = len({root(i) for i in range(len(pts))})
    return dict(
        bytes=len(b),
        triangles=len(ids),
        extent=np.round(np.ptp(pts, axis=0), 5).tolist(),
        volume=round(float(vol), 6),
        components=pieces,
        boundary=int(np.sum(mult == 1)),
        nonmanifold=int(np.sum(mult > 2)),
        repeated_directed_edges=dupe,
        genus_if_closed=pieces - (len(pts) - len(edges) + len(ids)) / 2,
    )


results = {
    "working_tree": bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT)),
    "solv3d_binary_sha256": hashlib.sha256(SOLV.read_bytes()).hexdigest(),
    "bob": "v1.3.1",
    "solv3d": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True, cwd=ROOT).strip(),
    "macos": platform.mac_ver()[0],
    "processor": subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
    "scope": f"fresh process eval --json through GLB file and exit, default settings, caches warm, no rendered image, 3 warmups per model and engine, {args.runs} runs per model and engine rotating order, milliseconds",
    "tasks": {},
}
engines = ["bob", "solv3d"]
if baseline:
    engines.append("baseline")
    results["baseline_binary_sha256"] = hashlib.sha256(baseline.read_bytes()).hexdigest()
raw = {p: {e: [] for e in engines} for p in parts}
for i in range(-3, args.runs):
    for j, part in enumerate(parts):
        offset = (i + j) % len(engines)
        for e in engines[offset:] + engines[:offset]:
            ms = timing(part, e)
            if i >= 0:
                raw[part][e].append(ms)
for part in parts:
    result = {}
    for e in engines:
        times = raw[part][e]
        q = statistics.quantiles(times, n=4, method="inclusive")
        result[e] = dict(
            median_ms=q[1],
            p25_ms=q[0],
            p75_ms=q[2],
            output=inspect_glb(Path(part + "." + e + ".glb")),
            times_ms=times,
        )
        print(part, e, q, result[e]["output"])
    result["solv3d_ms_over_bob_ms"] = round(result["solv3d"]["median_ms"] / result["bob"]["median_ms"], 2)
    if baseline:
        result["speedup_over_baseline"] = round(
            result["baseline"]["median_ms"] / result["solv3d"]["median_ms"], 2
        )
    results["tasks"][part] = result
Path("comparison.json").write_text(json.dumps(results, indent=2) + "\n")
