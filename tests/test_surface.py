"""Only the binary and the Python standard library are required for this suite."""

import json
import os
import shutil
import struct
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
import zlib
from pathlib import Path

from test_engine import BIN, evaluate, run


def glb(path):
    b = path.read_bytes()
    size = struct.unpack_from("<I", b, 12)[0]
    return json.loads(b[20 : 20 + size]), b[28 + size :]


class Surface(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)

    def test_printable_type(self):
        path = self.folder / "type.glb"
        result = evaluate(
            'label=text("B08",size=14mm,h=2mm)\nensures { watertight(label) }', "--export", path
        )
        self.assertEqual(result["diagnostics"]["parts"][0]["components"], 3)
        doc, _ = glb(path)
        p = doc["meshes"][0]["primitives"][0]
        vertices = doc["accessors"][p["attributes"]["POSITION"]]["count"]
        faces = doc["accessors"][p["indices"]]["count"] // 3
        self.assertEqual(3 - (vertices - faces / 2) / 2, 5)
        for text, height in [("", 1), ("  ", 1), ("A", 0)]:
            script = f'part=text("{text}",size=1,h={height})'
            self.assertFalse(evaluate(script, status=1)["ok"])

    def test_native_trace(self):
        scene = """plate=box(3,2,0.3) | mat("lacquer",clearcoat=0.65)
glass=cyl(0.6,0.5) | at(0,0,0.4) | mat("glass",ior=1.51)
light(at=[(2,-3,5),(-2,2,5)],radius=0.6,power=20)
camera((3,-4,6),look=(0,0,0),focus=7.81,aperture=0.1)
"""
        path = self.folder / "camera.png"

        def render():
            result = run(
                "render",
                "--json",
                "--engine",
                "trace",
                "--transparent",
                "--size",
                "96x72",
                "--spp",
                "4",
                "--out",
                path,
                "-",
                src=scene,
            )
            self.assertEqual(result["gpu"], "solv3d CPU trace")
            return path.read_bytes()

        png = render()
        self.assertEqual(render(), png)
        self.assertEqual(struct.unpack_from(">IIBB", png, 16), (96, 72, 8, 6))
        pos = 8
        compressed = bytearray()
        while pos < len(png):
            n, kind = struct.unpack_from(">I4s", png, pos)
            if kind == b"IDAT":
                compressed.extend(png[pos + 8 : pos + 8 + n])
            pos += n + 12
        data = zlib.decompress(compressed)
        stride = 96 * 4 + 1
        self.assertEqual(len(data), stride * 72)
        self.assertEqual(set(data[::stride]), {0})
        alpha = [a for y in range(72) for a in data[y * stride + 4 : (y + 1) * stride : 4]]
        self.assertIn(0, alpha)
        self.assertIn(255, alpha)
        self.assertTrue(any(0 < a < 255 for a in alpha))
        for op in ["camera((1,1,1),focus=0)", "light(at=[],radius=1)", "light(radius=-1)"]:
            self.assertFalse(evaluate("part=box(1,1,1)\n" + op, status=1)["ok"])

    def test_uv_and_embedded_maps(self):
        run(
            "render",
            "--json",
            "--size",
            "64x64",
            "--out",
            self.folder / "tile.png",
            "examples/drive_gear.s3d",
        )
        model = self.folder / "test.s3d"
        model.write_text(
            'part=box(2,3,4) | unwrap() | mat("lacquer",texture="tile.png",orm="tile.png",normal_map="tile.png",sheen=0.4)\n'
            'lens=cyl(1,1) | at(4,0,0) | mat("glass",ior=1.45)'
        )
        path = self.folder / "test.glb"
        obj = self.folder / "test.obj"
        run("eval", "--json", "--export", path, "--export", obj, model)
        preview = self.folder / "preview.png"
        result = run("render", "--json", "--out", preview, "--spp", "2", "--size", "80x60", model)
        self.assertEqual(result["gpu"], "solv3d CPU trace")
        self.assertTrue(preview.stat().st_size > 128)
        doc, b = glb(path)
        prim = doc["meshes"][0]["primitives"][0]
        mat = doc["materials"][prim["material"]]
        self.assertEqual(len(doc["images"]), 1)
        self.assertIn("KHR_materials_transmission", doc["extensionsUsed"])
        self.assertIn("KHR_materials_sheen", mat["extensions"])
        self.assertEqual(mat["normalTexture"], mat["pbrMetallicRoughness"]["baseColorTexture"])
        image = doc["bufferViews"][doc["images"][0]["bufferView"]]
        start = image["byteOffset"]
        self.assertEqual(b[start : start + image["byteLength"]], (self.folder / "tile.png").read_bytes())

        def values(i, fmt):
            a = doc["accessors"][i]
            v = doc["bufferViews"][a["bufferView"]]
            off = v["byteOffset"]
            return list(struct.iter_unpack(fmt, b[off : off + v["byteLength"]]))

        coords = values(prim["attributes"]["TEXCOORD_0"], "<ff")
        self.assertTrue(all(0 <= v <= 1 for pair in coords for v in pair))
        ids = [i[0] for i in values(prim["indices"], "<H")]
        for i in range(0, len(ids), 3):
            a, c, d = [coords[j] for j in ids[i : i + 3]]
            self.assertGreater(abs((c[0] - a[0]) * (d[1] - a[1]) - (d[0] - a[0]) * (c[1] - a[1])), 1e-8)
        self.assertIn("\nvt ", obj.read_text())
        for bad in ['unwrap("unknown")', 'mat("glass",ior=0)', 'mat(texture="../input.png")']:
            self.assertFalse(evaluate("p=box(1,1,1) | " + bad, status=1)["ok"])

    def test_deformations(self):
        run(
            "render",
            "--json",
            "--size",
            "96x72",
            "--out",
            self.folder / "flex.png",
            "--export",
            self.folder / "handle.glb",
            "examples/flex_handle.s3d",
        )
        for op in [
            "taper(0)",
            "curve([(0,0,0),(0,0,1)])",
            "lattice(offsets=[(0,0,0)])",
            "lattice(offsets=[" + ",".join(["(0,0,0)"] * 7 + ["(3,0,0)"]) + "])",
        ]:
            self.assertFalse(evaluate("part=box(1,1,1) | " + op, status=1)["ok"])
        src = "part=box(1,1,1) | lattice(offsets=[" + ",".join(["(0.5,0,0)"] * 8) + "])"
        center = evaluate(src)["diagnostics"]["parts"][0]["center_of_mass"]
        self.assertAlmostEqual(center[0], 0.5, delta=0.005)

    def test_threads(self):
        path = self.folder / "screw.glb"
        for hand in ("left", "right"):
            src = f'shaft=thread(d=10mm,pitch=2mm,h=4mm,depth=1mm,hand="{hand}")'
            evaluate(src + "\nensures { watertight(shaft) }", "--export", path)
            doc, b = glb(path)
            i = doc["meshes"][0]["primitives"][0]["attributes"]["POSITION"]
            offset = doc["bufferViews"][doc["accessors"][i]["bufferView"]]["byteOffset"]
            points = [
                struct.unpack_from("<fff", b, offset + j * 12) for j in range(doc["accessors"][i]["count"])
            ]
            # A quarter turn and a quarter pitch must reach the next crest.
            radii = [abs(z) for x, y, z in points if abs(x) < 1e-7 and abs(y - 0.0005) < 1e-7]
            self.assertEqual(len(radii), 2)
            expected = [0.005, 0.004] if hand == "right" else [0.004, 0.005]
            for value, target in zip(radii, expected):
                self.assertAlmostEqual(value, target, places=7)
        for invalid in [
            "thread(1,0,1)",
            "thread(1,1,1,depth=0.5)",
            "thread(2,1,65)",
            'thread(2,1,1,hand="other")',
        ]:
            self.assertFalse(evaluate("s=" + invalid, status=1)["ok"])
        info = run(
            "animate",
            "--param",
            "t=0:1",
            "--frames",
            "5",
            "--verify",
            "--out",
            path,
            "examples/lead_screw.s3d",
        )
        self.assertTrue(info["all_frames_passed"])

    def test_motion_clip(self):
        model = self.folder / "motion.s3d"
        path = self.folder / "motion.glb"
        model.write_text("""param t = 0 in [0,1]
part=box(1,2,3) | at(2,0,0) | rot(0,0,360*t) | at(0,0,t)
camera((5+t,-6,7),look=(0,0,0))
light(at=[(0,-4,4),(0,4,4)],power=1)
ensures { watertight(part) }
""")
        cmd = ["animate", "--param", "t=0:1", "--frames", "9", "--fps", "8", "--out", path, model]
        info = run(*cmd, "--verify")
        self.assertTrue(info["all_frames_passed"])
        self.assertIsNone(info["mp4"])
        doc, binary = glb(path)
        self.assertEqual(len(doc["extensions"]["KHR_lights_punctual"]["lights"]), 2)
        self.assertEqual(len(doc["cameras"]), 1)
        (animation,) = doc["animations"]

        def values(i):
            a = doc["accessors"][i]
            v = doc["bufferViews"][a["bufferView"]]
            offset = v["byteOffset"]
            fmt = {"VEC3": "<fff", "VEC4": "<ffff", "SCALAR": "<f"}[a["type"]]
            return list(struct.iter_unpack(fmt, binary[offset : offset + v["byteLength"]]))

        tracks = {}
        for channel in animation["channels"]:
            target = channel["target"]
            sampler = animation["samplers"][channel["sampler"]]
            self.assertEqual(values(sampler["input"]), [(i / 8,) for i in range(9)])
            tracks[target["node"], target["path"]] = values(sampler["output"])
        self.assertEqual(tracks[1, "translation"][-1], (6, 7, 6))
        p = tracks[0, "translation"]
        for row, expected in [(p[2], (0, 0.25, -2)), (p[-1], (2, 1, 0))]:
            for x, y in zip(row, expected):
                self.assertAlmostEqual(x, y, places=5)
        rotations = tracks[0, "rotation"]
        self.assertAlmostEqual(rotations[4][1], 1, places=5)
        for a, b in zip(rotations, rotations[1:]):
            self.assertGreater(sum(x * y for x, y in zip(a, b)), 0)
        orig = path.read_bytes()
        model.write_text("param t=0 in [0,1]\na=box(1+t,1,1)")
        failure = subprocess.run([BIN, *cmd], capture_output=True, timeout=30)
        self.assertEqual(failure.returncode, 1)
        self.assertIn(b"changes geometry", failure.stderr + failure.stdout)
        model.write_text("param t=0 in [0,1]\na=box(1,1,1)\nb=box(1,1,1) | at(2-t*1.5,0,0)")
        self.assertIsNone(run(*cmd, "--all-pairs", status=2)["clip"])
        self.assertEqual(orig, path.read_bytes())

    def test_standalone(self):
        exe = Path(shutil.copy2(BIN, self.folder))
        env = dict(os.environ, SOLV3D_ROOT=str(self.folder), SOLV3D_PYTHON=str(self.folder / "absent"))
        args = [str(exe), "render", "--json", "--engine", "trace", "--size", "64x64", "--out", "label.png"]
        files = [
            self.folder / ("label." + ext)
            for ext in ("glb", "stl", "obj", "off", "ply", "amf", "wrl", "x3d", "3mf", "gltf")
        ]
        for f in files:
            args += ["--export", f]
        model = self.folder / "model.s3d"
        model.write_text('mark=text("A8",size=10mm,h=1mm) | unwrap()')
        p = subprocess.run(args + [model], cwd=self.folder, env=env, capture_output=True, timeout=90)
        self.assertEqual(p.returncode, 0, (p.stdout[:300], p.stderr[:300]))
        self.assertTrue(json.loads(p.stdout)["ok"])
        self.assertTrue((self.folder / "label.png").is_file())
        self.assertTrue(all(f.stat().st_size > 64 for f in files))
        with zipfile.ZipFile(self.folder / "label.3mf") as z:
            self.assertIsNone(z.testzip())
            ET.fromstring(z.read("3D/3dmodel.model"))
        obj = json.loads((self.folder / "label.gltf").read_bytes())
        self.assertIn("TEXCOORD_0", obj["meshes"][0]["primitives"][0]["attributes"])


if __name__ == "__main__":
    unittest.main()
