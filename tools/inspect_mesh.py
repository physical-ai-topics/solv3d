"""Inspect a local mesh in metres (Z-up), optionally writing equivalent triangle geometry."""

import argparse
import os
import sys
import io
import json
from pathlib import Path

import numpy as np
import trimesh

FORMATS = {".stl", ".obj", ".glb", ".ply", ".off", ".3mf", ".gltf"}
SOLIDS={".step",".stp",".brep",".iges",".igs"}
OUTPUT=FORMATS|{".x3d",".wrl",".dae",".amf",".usda",".usdz"}
Y_TO_Z = np.array([[1.0, 0.0, 0.0, 0.0], [0.0, 0.0, -1.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]])


def inspect(path, output=None, scale=1.0):
    ext = path.suffix.lower()
    if ext not in FORMATS|SOLIDS or (output and output.suffix.lower() not in OUTPUT|SOLIDS):
        raise ValueError("Unknown input or output format")
    if not np.isfinite(scale) or scale <= 0:
        raise ValueError("--scale must be a positive conversion factor to metres")
    if output and output.resolve() == path.resolve():
        raise ValueError("Use a separate path for the converted file")
    if ext in SOLIDS:
        if scale != 1:
            raise ValueError("CAD input carries explicit units")
        if __package__:
            from .cad_solid import convert
        else:
            from cad_solid import convert
        return convert(path,output)
    if output and output.suffix.lower() in SOLIDS:
        raise ValueError("Export a solid from its .s3d model. Cannot recover analytic surfaces from triangles.")
    # Self-contained geometry only. Keep all scene-node transforms, including GLB instances.
    scene = trimesh.load_scene(
        io.BytesIO(path.read_bytes()),
        file_type=ext[1:],
        allow_remote=False,
        skip_materials=True,
        process=False,
    )
    if any(not isinstance(g, trimesh.Trimesh) for g in scene.geometry.values()):
        raise ValueError("Only triangle meshes are supported")
    if sum(len(scene.geometry[scene.graph[n][1]].faces) for n in scene.graph.nodes_geometry) > 2_000_000:
        raise ValueError("Expanded mesh exceeds two million triangles, inspect individual parts")
    if ext == ".3mf":
        scale *= trimesh.units.unit_conversion(scene.metadata.get("units","millimeters"), "meters")
    mesh = scene.to_mesh()
    if mesh.is_empty or not np.isfinite(mesh.vertices).all():
        raise ValueError("Expected finite triangle geometry")
    if ext in (".glb",".gltf"):
        mesh.apply_transform(Y_TO_Z)
    mesh.apply_scale(scale)
    # STL and textured assets can have multiple indices at the same position.
    points, ids = np.unique(mesh.vertices, axis=0, return_inverse=True)
    tri = ids.ravel()[mesh.faces]
    corners = points[tri]
    area = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
    degenerate = int((np.linalg.norm(area, axis=1) == 0).sum())
    directed = np.vstack([tri[:, (0, 1)], tri[:, (1, 2)], tri[:, (2, 0)]])
    _, counts = np.unique(np.sort(directed, axis=1), axis=0, return_counts=True)
    repeated = len(directed) - len(np.unique(directed, axis=0))
    closed = bool(np.all(counts == 2) and repeated == 0 and degenerate == 0)
    stats = dict(
        ok=closed,
        triangles=len(tri),
        vertices=len(points),
        size_mm=(mesh.extents * 1000).tolist(),
        instances=len(scene.graph.nodes_geometry),
        boundary_edges=int((counts == 1).sum()),
        nonmanifold_edges=int((counts > 2).sum()),
        repeated_directed_edges=repeated,
        degenerate_faces=degenerate,
        signed_volume_ml=float(mesh.volume) * 1e6 if closed else None,
    )
    if output and closed:
        output.parent.mkdir(parents=True, exist_ok=True)
        if output.suffix.lower() in (".glb",".gltf"):
            mesh.apply_transform(Y_TO_Z.T)
        if __package__:
            from .mesh_formats import write_geometry
        else:
            from mesh_formats import write_geometry
        write_geometry(mesh,output)
        stats["export"] = str(output)
    return stats


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mesh", type=Path)
    parser.add_argument("--export", type=Path)
    parser.add_argument(
        "--scale", type=float, default=1.0, help="Multiply input coordinates by this number to get metres"
    )
    args = parser.parse_args()
    try:
        # Keep native Open CASCADE progress messages off the JSON channel.
        out = os.dup(1)
        try:
            with open(os.devnull, "w") as null:
                os.dup2(null.fileno(),1)
                result = inspect(args.mesh, args.export, args.scale)
                sys.stdout.flush()
        finally:
            os.dup2(out,1)
            os.close(out)
        print(json.dumps(result, allow_nan=False))
        raise SystemExit(0 if result["ok"] else 2)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        raise SystemExit(1)
