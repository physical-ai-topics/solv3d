"""Geometry exchange. Internal vertices are always metres, Z up."""

import tempfile

import numpy as np
import trimesh


def write_usd(mesh, output):
    from pxr import Usd, UsdGeom, UsdUtils, Vt

    with tempfile.TemporaryDirectory() as tmp:
        package = output.suffix.lower() == ".usdz"
        path = tmp + "/model.usda" if package else str(output)
        stage = Usd.Stage.CreateNew(path)
        UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.z)
        UsdGeom.SetStageMetersPerUnit(stage, 1.0)
        geo = UsdGeom.Mesh.Define(stage, "/Part")
        stage.SetDefaultPrim(geo.GetPrim())
        geo.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
        geo.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(np.array(mesh.vertices, dtype=np.float32)))
        geo.CreateFaceVertexCountsAttr(Vt.IntArray.FromNumpy(np.full(len(mesh.faces), 3, dtype=np.int32)))
        geo.CreateFaceVertexIndicesAttr(Vt.IntArray.FromNumpy(np.array(mesh.faces.ravel(), dtype=np.int32)))
        geo.CreateExtentAttr(UsdGeom.Mesh.ComputeExtent(geo.GetPointsAttr().Get()))
        stage.GetRootLayer().Save()
        if package and not UsdUtils.CreateNewUsdzPackage(path, str(output)):
            raise ValueError("USDZ packaging failed")


def write_geometry(mesh, output):
    suffix = output.suffix.lower()
    if suffix in (".usda", ".usdz"):
        write_usd(mesh, output)
    elif suffix == ".gltf":
        files = trimesh.exchange.gltf.export_gltf(mesh.scene(), embed_buffers=True, merge_buffers=True)
        output.write_bytes(files["model.gltf"])
    elif suffix == ".3mf":
        mesh.apply_scale(1000.0)
        mesh.export(str(output))
    elif suffix == ".amf":
        with output.open("w", encoding="utf-8") as f:
            f.write(
                '<?xml version="1.0" encoding="UTF-8"?><amf unit="millimeter"><object id="0"><mesh><vertices>'
            )
            for x, y, z in mesh.vertices * 1000:
                f.write(f"<vertex><coordinates><x>{x}</x><y>{y}</y><z>{z}</z></coordinates></vertex>")
            f.write("</vertices><volume>")
            for a, b, c in mesh.faces:
                f.write(f"<triangle><v1>{a}</v1><v2>{b}</v2><v3>{c}</v3></triangle>")
            f.write("</volume></mesh></object></amf>")
    elif suffix in (".x3d", ".wrl"):
        # X3D and VRML use Y-up and distances in metres.
        coords = ", ".join(f"{x} {z} {-y}" for x, y, z in mesh.vertices)
        faces = " ".join(f"{a} {b} {c} -1" for a, b, c in mesh.faces)
        if suffix == ".x3d":
            output.write_text(
                f'<X3D profile="Interchange" version="3.3"><Scene><Shape><IndexedFaceSet coordIndex="{faces}"><Coordinate point="{coords}"/></IndexedFaceSet></Shape></Scene></X3D>'
            )
        else:
            output.write_text(
                "#VRML V2.0 utf8\nShape { geometry IndexedFaceSet { coord Coordinate { point [ "
                + coords
                + " ] } coordIndex [ "
                + faces
                + " ] } }\n"
            )
    else:
        mesh.export(str(output))
