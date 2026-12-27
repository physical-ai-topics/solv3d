"""Inspect a local mesh in metres (Z-up), optionally writing equivalent triangle geometry."""

import argparse
import io
import json
import os
from pathlib import Path

import numpy as np
import trimesh

FORMATS = {".stl", ".obj", ".glb", ".ply", ".off", ".3mf", ".gltf"}
SOLIDS = {".step", ".stp", ".brep", ".iges", ".igs"}
OUTPUT = FORMATS | {".x3d", ".wrl", ".dae", ".amf", ".usda", ".usdz"}
Y_TO_Z = np.array([[1.0, 0.0, 0.0, 0.0], [0.0, 0.0, -1.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]])


def component_count(edges, count):
    # Link larger roots to smaller ones and compress all paths in batches.
    parents = np.arange(count)
    while True:
        a, b = parents[edges.T]
        different = a != b
        if not different.any():
            return int(np.count_nonzero(parents == np.arange(count)))
        a, b = a[different], b[different]
        np.minimum.at(parents, np.maximum(a, b), np.minimum(a, b))
        while not np.array_equal(parents[parents], parents):
            parents = parents[parents]


def inspect(path, output=None, scale=1.0):
    ext = path.suffix.lower()
    if ext not in FORMATS | SOLIDS or (output and output.suffix.lower() not in OUTPUT | SOLIDS):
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
        return convert(path, output)
    if output and output.suffix.lower() in SOLIDS:
        raise ValueError(
            "Export a solid from its .s3d model. Cannot recover analytic surfaces from triangles."
        )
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
        scale *= trimesh.units.unit_conversion(scene.metadata.get("units", "millimeters"), "meters")
    mesh = scene.to_mesh()
    if mesh.is_empty or not np.isfinite(mesh.vertices).all():
        raise ValueError("Expected finite triangle geometry")
    if ext in (".glb", ".gltf"):
        mesh.apply_transform(Y_TO_Z)
    mesh.apply_scale(scale)
    # STL and textured assets can have multiple indices at the same position.
    points, ids = np.unique(mesh.vertices, axis=0, return_inverse=True)
    tri = ids.ravel()[mesh.faces]
    used, inverse = np.unique(tri, return_inverse=True)
    points, tri = points[used], inverse.reshape(tri.shape)
    corners = points[tri]
    area = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
    degenerate = int((np.linalg.norm(area, axis=1) == 0).sum())
    directed = np.vstack([tri[:, (0, 1)], tri[:, (1, 2)], tri[:, (2, 0)]])
    edges, counts = np.unique(np.sort(directed, axis=1), axis=0, return_counts=True)
    oriented, multiplicity = np.unique(directed, axis=0, return_counts=True)
    repeated = len(directed) - len(oriented)
    components = component_count(edges, len(points))
    chi = len(points) - len(edges) + len(tri)
    genus = components - chi / 2

    def samples(pairs):
        return (points[pairs[:8]] * 1000).tolist()

    closed = bool(np.all(counts == 2) and repeated == 0 and degenerate == 0)
    stats = {
        "ok": closed,
        "components": components,
        "genus_if_manifold": int(genus) if closed and genus >= 0 and genus.is_integer() else None,
        "surface_area_mm2": float(mesh.area) * 1e6,
        "boundary_samples_mm": samples(edges[counts == 1]),
        "nonmanifold_samples_mm": samples(edges[counts > 2]),
        "repeated_directed_samples_mm": samples(oriented[multiplicity > 1]),
        "triangles": len(tri),
        "vertices": len(points),
        "size_mm": (mesh.extents * 1000).tolist(),
        "instances": len(scene.graph.nodes_geometry),
        "boundary_edges": int((counts == 1).sum()),
        "nonmanifold_edges": int((counts > 2).sum()),
        "repeated_directed_edges": repeated,
        "degenerate_faces": degenerate,
        "signed_volume_ml": float(mesh.volume) * 1e6 if closed else None,
    }
    if output and closed:
        output.parent.mkdir(parents=True, exist_ok=True)
        if output.suffix.lower() in (".glb", ".gltf"):
            mesh.apply_transform(Y_TO_Z.T)
        if __package__:
            from .mesh_formats import write_geometry
        else:
            from mesh_formats import write_geometry
        write_geometry(mesh, output)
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
    # Some native CAD readers flush progress during process teardown.
    # Keep stdout redirected for the lifetime of this CLI and write only
    # the final JSON document through a private copy of the original pipe.
    with os.fdopen(os.dup(1), "w", encoding="utf-8") as channel:
        with open(os.devnull, "w") as null:
            os.dup2(null.fileno(), 1)
        try:
            result = inspect(args.mesh, args.export, args.scale)
            print(json.dumps(result, allow_nan=False), file=channel)
            raise SystemExit(0 if result["ok"] else 2)
        except Exception as exc:  # noqa: BLE001 - report native library errors at the CLI boundary
            print(json.dumps({"ok": False, "error": str(exc)}), file=channel)
            raise SystemExit(1)
