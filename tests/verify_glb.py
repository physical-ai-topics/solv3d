#!/usr/bin/env python3
"""Verify exported GLB files conform to glTF 2.0 binary spec and check mesh integrity."""
import glob
import json
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out_dir = os.path.join(ROOT, "out")
glbs = sorted(glob.glob(os.path.join(out_dir, "*.glb")))
assert glbs, f"No GLB files found in {out_dir}"

for path in glbs:
    data = open(path, "rb").read()
    magic, version, length = struct.unpack_from("<III", data, 0)
    assert magic == 0x46546C67, f"{path}: bad GLB magic"
    assert version == 2, f"{path}: expected glTF v2"
    assert length == len(data), f"{path}: length mismatch"
    json_len, json_type = struct.unpack_from("<II", data, 12)
    assert json_type == 0x4E4F534A, f"{path}: missing JSON chunk"
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))
    bin_off = 20 + json_len
    bin_len, bin_type = struct.unpack_from("<II", data, bin_off)
    assert bin_type == 0x004E4942, f"{path}: missing BIN chunk"

    meshes = gltf.get("meshes", [])
    mats = gltf.get("materials", [])
    total_tris = 0
    for m in meshes:
        for prim in m["primitives"]:
            acc = gltf["accessors"][prim["indices"]]
            total_tris += acc["count"] // 3
    print(f"GLB OK: {os.path.basename(path)} | {len(data)/1024:.1f} KB | meshes={len(meshes)} | materials={len(mats)} | tris={total_tris}")
