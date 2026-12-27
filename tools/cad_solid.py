"""Open CASCADE bridge. The Swift evaluator resolves variables and placement first."""

import argparse
import json
import math
import sys
import tempfile
from pathlib import Path

from OCP.Bnd import Bnd_Box
from OCP.BRep import BRep_Builder
from OCP.BRepAlgoAPI import BRepAlgoAPI_Common, BRepAlgoAPI_Cut, BRepAlgoAPI_Fuse
from OCP.BRepBndLib import BRepBndLib
from OCP.BRepBuilderAPI import (
    BRepBuilderAPI_MakeFace,
    BRepBuilderAPI_MakePolygon,
    BRepBuilderAPI_Transform,
)
from OCP.BRepCheck import BRepCheck_Analyzer
from OCP.BRepFilletAPI import BRepFilletAPI_MakeFillet
from OCP.BRepGProp import BRepGProp
from OCP.BRepMesh import BRepMesh_IncrementalMesh
from OCP.BRepOffsetAPI import BRepOffsetAPI_ThruSections
from OCP.BRepPrimAPI import (
    BRepPrimAPI_MakeBox,
    BRepPrimAPI_MakeCone,
    BRepPrimAPI_MakeCylinder,
    BRepPrimAPI_MakePrism,
    BRepPrimAPI_MakeRevol,
    BRepPrimAPI_MakeSphere,
    BRepPrimAPI_MakeTorus,
)
from OCP.BRepTools import BRepTools
from OCP.gp import gp_Ax1, gp_Ax2, gp_Dir, gp_Pnt, gp_Trsf, gp_Vec
from OCP.GProp import GProp_GProps
from OCP.IFSelect import IFSelect_RetDone
from OCP.IGESControl import IGESControl_Reader, IGESControl_Writer
from OCP.STEPControl import STEPControl_AsIs, STEPControl_Reader, STEPControl_Writer
from OCP.StlAPI import StlAPI_Writer
from OCP.TopAbs import TopAbs_EDGE, TopAbs_SOLID
from OCP.TopExp import TopExp_Explorer
from OCP.TopoDS import TopoDS, TopoDS_Compound, TopoDS_Shape

MM = 1000.0
Z = gp_Dir(0, 0, 1)
FORMATS = {".step", ".stp", ".iges", ".igs", ".brep"}


def children(shape, kind):
    items = TopExp_Explorer(shape, kind)
    while items.More():
        yield items.Current()
        items.Next()


def compound(items):
    builder, result = BRep_Builder(), TopoDS_Compound()
    builder.MakeCompound(result)
    for item in items:
        builder.Add(result, item)
    return result


def fillet(shape, radius):
    if not radius:
        return shape
    maker = BRepFilletAPI_MakeFillet(shape)
    for edge in children(shape, TopAbs_EDGE):
        maker.Add(radius, TopoDS.Edge(edge))
    maker.Build()
    if not maker.IsDone():
        raise ValueError("Could not fillet solid")
    return maker.Shape()


def wire(points):
    polygon = BRepBuilderAPI_MakePolygon()
    for p in points:
        polygon.Add(gp_Pnt(*p))
    polygon.Close()
    return polygon.Wire()


def boolean(op, a, b):
    operation = {"union": BRepAlgoAPI_Fuse, "subtract": BRepAlgoAPI_Cut, "intersect": BRepAlgoAPI_Common}[op](
        a, b
    )
    if not operation.IsDone():
        raise ValueError(f"{op} failed")
    operation.SimplifyResult()
    return operation.Shape()


def bounds_mm(shape):
    box = Bnd_Box()
    BRepBndLib.AddOptimal_s(shape, box, False, False)
    return box.CornerMin().Coord(), box.CornerMax().Coord()


def mirror_positive(shape, mask):
    # The evaluator folds coordinates with abs(). Clip the negative side
    # before reflection, including for inputs crossing a symmetry plane.
    for i in range(3):
        if not mask & (1 << i):
            continue
        low, high = bounds_mm(shape)
        if high[i] <= 0:
            raise ValueError("Mirror has no geometry on the positive side")
        if low[i] < 0:
            corner = [x - 1 for x in low]
            corner[i] = 0
            clip = BRepPrimAPI_MakeBox(gp_Pnt(*corner), gp_Pnt(*(x + 1 for x in high))).Shape()
            shape = boolean("intersect", shape, clip)
        tr = gp_Trsf()
        normal = gp_Dir(*(int(j == i) for j in range(3)))
        tr.SetMirror(gp_Ax2(gp_Pnt(), normal))
        shape = boolean("union", shape, BRepBuilderAPI_Transform(shape, tr, True).Shape())
    return shape


def build(node):
    op, *args = node
    if op == "box":
        half, rd = args
        dims = [(v + rd) * MM for v in half]
        return fillet(BRepPrimAPI_MakeBox(gp_Pnt(*[-v for v in dims]), gp_Pnt(*dims)).Shape(), rd * MM)
    if op == "cylinder":
        r, h, rd = [x * MM for x in args]
        axis = gp_Ax2(gp_Pnt(0, 0, -h - rd), Z)
        return fillet(BRepPrimAPI_MakeCylinder(axis, r + rd, 2 * (h + rd)).Shape(), rd)
    if op == "cone":
        r, t, h = [x * MM for x in args]
        axis = gp_Ax2(gp_Pnt(0, 0, -h), Z)
        if r == t:
            return BRepPrimAPI_MakeCylinder(axis, r, 2 * h).Shape()
        return BRepPrimAPI_MakeCone(axis, r, t, 2 * h).Shape()
    if op == "sphere":
        return BRepPrimAPI_MakeSphere(args[0] * MM).Shape()
    if op == "torus":
        return BRepPrimAPI_MakeTorus(args[0] * MM, args[1] * MM).Shape()
    if op == "capsule":
        a, b, r = args
        start, end = [gp_Pnt(*[x * MM for x in point]) for point in (a, b)]
        core = BRepPrimAPI_MakeCylinder(
            gp_Ax2(start, gp_Dir(gp_Vec(start, end))), r * MM, start.Distance(end)
        ).Shape()
        for center in (start, end):
            core = boolean("union", core, BRepPrimAPI_MakeSphere(center, r * MM).Shape())
        return core
    if op == "loft":
        profiles, heights = args
        loft = BRepOffsetAPI_ThruSections(True, True)
        loft.CheckCompatibility(False)
        for profile, z in zip(profiles, heights):
            loft.AddWire(wire([(x * MM, y * MM, z * MM) for x, y in profile]))
        loft.Build()
        if not loft.IsDone():
            raise ValueError("Invalid loft sections")
        return loft.Shape()
    if op == "hex":
        r, h = args
        radius = r / math.cos(math.pi / 6)
        args = [
            [(radius * math.cos(i * math.pi / 3), radius * math.sin(i * math.pi / 3)) for i in range(6)],
            h,
        ]
        op = "extrude"
    if op == "contours":
        paths, h = args

        def area(loop):
            return sum(x * y2 - y * x2 for (x, y), (x2, y2) in zip(loop, loop[1:] + loop[:1]))

        def contains(loop, q):
            u, v = q
            return (
                sum(
                    (y > v) != (b > v) and u < x + (v - y) * (a - x) / (b - y)
                    for (x, y), (a, b) in zip(loop, loop[1:] + loop[:1])
                )
                % 2
            )

        def outline(loop):
            return wire([(x * MM, y * MM, -h * MM) for x, y in loop])

        # Attach each counter to its smallest enclosing exterior.
        positive = [loop for loop in paths if area(loop) > 0]
        faces = [BRepBuilderAPI_MakeFace(outline(loop)) for loop in positive]
        for hole in paths:
            if area(hole) < 0:
                parents = [i for i, loop in enumerate(positive) if contains(loop, hole[0])]
                parent = min(parents, key=lambda i: area(positive[i]))
                faces[parent].Add(outline(hole))
        return compound(
            [BRepPrimAPI_MakePrism(face.Face(), gp_Vec(0, 0, 2 * h * MM)).Shape() for face in faces]
        )
    if op in ("revolve", "extrude"):
        points, h = args
        outline = wire(
            [(x * MM, y * MM, -h * MM) if op == "extrude" else (x * MM, 0, y * MM) for x, y in points]
        )
        face = BRepBuilderAPI_MakeFace(outline).Face()
        if op == "extrude":
            return BRepPrimAPI_MakePrism(face, gp_Vec(0, 0, 2 * h * MM)).Shape()
        return BRepPrimAPI_MakeRevol(face, gp_Ax1(gp_Pnt(), Z)).Shape()
    if op in ("union", "subtract", "intersect"):
        return boolean(op, build(args[0]), build(args[1]))
    if op == "transform":
        child, rows = args
        transform = gp_Trsf()
        transform.SetValues(*(v * (MM if j == 3 else 1) for row in rows for j, v in enumerate(row)))
        return BRepBuilderAPI_Transform(build(child), transform, True).Shape()
    if op == "mirror":
        return mirror_positive(build(args[0]), args[1])
    if op in ("array", "radial"):
        child = build(args[0])
        sizes = [int(c) for c in args[2]] if op == "array" else [args[1]]
        count = math.prod(sizes)
        if not 0 < count <= 4096:
            raise ValueError("Maximum 4096 CAD instances per pattern")
        # Repetition in the SDF folds space at cell boundaries. Simple
        # replication is only equivalent for separated pattern members.
        lo, hi = bounds_mm(child)
        if op == "array":
            for i, n in enumerate(sizes):
                if n > 1 and max(abs(lo[i]), abs(hi[i])) >= args[1][i] * MM / 2:
                    raise ValueError("Keep each repeated solid inside its array cell")
        elif count > 1 and math.atan2(max(abs(lo[1]), abs(hi[1])), lo[0]) >= math.pi / count:
            raise ValueError("Keep the radial seed inside its angular sector around +X")
        copies = []
        for i in range(count):
            tr = gp_Trsf()
            if op == "array":
                xyz = []
                for size, spacing in zip(sizes, args[1]):
                    xyz.append(((i % size) - (size - 1) / 2) * spacing * MM)
                    i //= size
                tr.SetTranslation(gp_Vec(*xyz))
            else:
                tr.SetRotation(gp_Ax1(gp_Pnt(), Z), 2 * math.pi * i / count)
            copies.append(BRepBuilderAPI_Transform(child, tr, True).Shape())
        return compound(copies)
    raise ValueError(f"Unsupported solid {op}")


def read(path):
    if path.suffix.lower() == ".brep":
        shape = TopoDS_Shape()
        if not BRepTools.Read_s(shape, str(path), BRep_Builder()):
            raise ValueError("Invalid BREP")
        return shape
    reader = IGESControl_Reader() if path.suffix.lower() in (".igs", ".iges") else STEPControl_Reader()
    if reader.ReadFile(str(path)) != IFSelect_RetDone or reader.TransferRoots() < 1:
        raise ValueError("Unable to load CAD file")
    return reader.OneShape()


def properties(shape):
    solids = sum(1 for _ in children(shape, TopAbs_SOLID))
    if not solids or not BRepCheck_Analyzer(shape).IsValid():
        raise ValueError("Shape does not contain valid CAD solids")
    box = Bnd_Box()
    BRepBndLib.AddOptimal_s(shape, box, False, False)
    bounds = box.CornerMin().Coord() + box.CornerMax().Coord()
    mass = GProp_GProps()
    BRepGProp.VolumeProperties_s(shape, mass, True)
    if not math.isfinite(mass.Mass()) or mass.Mass() <= 0:
        raise ValueError("Solid has nonpositive volume")
    return {
        "ok": True,
        "solids": solids,
        "size_mm": [bounds[i + 3] - bounds[i] for i in range(3)],
        "volume_ml": mass.Mass() / 1000,
    }


def write(shape, dest):
    stats = properties(shape)
    ext = dest.suffix.lower()
    if ext in (".step", ".stp"):
        writer = STEPControl_Writer()
        if (
            writer.Transfer(shape, STEPControl_AsIs) != IFSelect_RetDone
            or writer.Write(str(dest)) != IFSelect_RetDone
        ):
            raise ValueError("STEP export failed")
    elif ext == ".brep":
        if not BRepTools.Write_s(shape, str(dest)):
            raise ValueError("BREP export failed")
    elif ext in (".iges", ".igs"):
        writer = IGESControl_Writer("MM", 1)
        if not writer.AddShape(shape) or not writer.Write(str(dest)):
            raise ValueError("IGES export failed")
    else:
        raise ValueError("Unsupported CAD output")
    other = properties(read(dest))
    if (
        stats["solids"] != other["solids"]
        or not math.isclose(stats["volume_ml"], other["volume_ml"], rel_tol=0.00001, abs_tol=1e-7)
        or any(abs(x - y) > 0.001 for x, y in zip(stats["size_mm"], other["size_mm"]))
    ):
        raise ValueError("Solid count, dimensions or volume changed during CAD round trip")
    return other


def convert(path, output):
    shape = read(path)
    result = properties(shape)
    if output:
        output.parent.mkdir(parents=True, exist_ok=True)
        if output.suffix.lower() in FORMATS:
            with tempfile.TemporaryDirectory(dir=output.parent) as staging:
                candidate = Path(staging) / output.name
                write(shape, candidate)
                candidate.replace(output)
        else:
            if __package__:
                from .inspect_mesh import inspect
            else:
                from inspect_mesh import inspect
            with tempfile.TemporaryDirectory() as tmp:
                mesh = Path(tmp) / "shape.stl"
                BRepMesh_IncrementalMesh(shape, 0.02, False, 0.12, True)
                writer = StlAPI_Writer()
                writer.ASCIIMode = False
                if not writer.Write(shape, str(mesh)):
                    raise ValueError("Cannot triangulate CAD solid")
                result["mesh"] = inspect(mesh, output, 0.001)
                result["ok"] = result["mesh"]["ok"]
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("--export", required=True, type=Path)
    args = parser.parse_args()
    try:
        items = [build(n) for n in json.loads(args.source.read_text())]
        print(json.dumps(write(compound(items), args.export)))
    except Exception as error:  # noqa: BLE001 - report native library errors at the CLI boundary
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
