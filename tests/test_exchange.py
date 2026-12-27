"""Additional integration tests with the optional Python CAD environment."""

import importlib.util
import json
import math
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

from test_engine import evaluate, run

PLATE = "body=box(40mm,20mm,6mm) | cut(cyl(4mm,10mm))"


@unittest.skipUnless(importlib.util.find_spec("OCP"), "install tools/requirements-cad.txt")
class ExchangeTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def test_text_counters_survive_exchange(self):
        step, glb = self.root / "stamp.step", self.root / "stamp.glb"
        evaluate('stamp=text("B08",size=14mm,h=2mm)', "--export", step, "--export", glb)
        solid = run("inspect", step)
        mesh = run("inspect", glb)
        self.assertEqual(solid["solids"], 3)
        self.assertEqual(mesh["components"], 3)
        self.assertEqual(mesh["genus_if_manifold"], 5)
        self.assertAlmostEqual(solid["volume_ml"], mesh["signed_volume_ml"], places=5)

        native = self.root / "native.step"
        evaluate('stamp=text("B08",size=14mm,h=2mm)', "--native-exchange", "--export", native)
        imported = run("inspect", native)
        self.assertEqual(imported["solids"], 3)
        self.assertAlmostEqual(imported["volume_ml"], mesh["signed_volume_ml"], places=5)

    def test_solid_round_trip(self):
        step = self.root / "plate.step"
        evaluate(PLATE, "--export", step)
        self.assertIn(b"CYLINDRICAL_SURFACE", step.read_bytes())
        for ext in ("step", "iges", "brep"):
            with self.subTest(ext=ext):
                solid = self.root / ("plate." + ext)
                if solid != step:
                    run("inspect", step, "--export", solid)
                stats = run("inspect", solid)
                self.assertEqual(stats["solids"], 1)
                self.assertAlmostEqual(stats["volume_ml"], (800 - math.pi * 16) * 6 / 1000, places=5)
                self.assert_size(stats, (40, 20, 6))
        glb = self.root / "plate.glb"
        result = run("inspect", step, "--export", glb)
        self.assertTrue(result["mesh"]["ok"])
        hole = run("inspect", glb)
        self.assert_size(hole, (40, 20, 6))
        self.assertEqual(hole["genus_if_manifold"], 1)
        self.assertEqual(hole["components"], 1)
        run("inspect", glb, "--export", self.root / "fake.step", status=1)
        self.assertFalse((self.root / "fake.step").exists())

    def assert_size(self, stats, dimensions):
        for actual, wanted in zip(stats["size_mm"], dimensions, strict=True):
            self.assertAlmostEqual(actual, wanted, delta=0.001)

    def test_open_mesh_locations(self):
        path = self.root / "loose.obj"
        path.write_text("v 0 0 0\nv 1 0 0\nv 0 1 0\nv 3 0 0\nv 4 0 0\nv 3 1 0\nf 1 2 3\nf 4 5 6\n")
        bad = run("inspect", path, "--scale", "0.001", status=2)
        self.assertEqual(bad["components"], 2)
        self.assertIsNone(bad["genus_if_manifold"])
        self.assertEqual(len(bad["boundary_samples_mm"]), 6)
        self.assertIn([[0, 0, 0], [1, 0, 0]], bad["boundary_samples_mm"])

    def test_mirror_and_refusal(self):
        path = self.root / "symmetry.stp"
        evaluate('part=box(20mm,20mm,6mm) | at(5mm,0,0) | mirror("x")', "--export", path)
        self.assert_size(run("inspect", path), (30, 20, 6))
        original = path.read_bytes()
        for script in (
            "part=box(1,1,1) | smooth_add(sphere(0.6),k=0.1)",
            "part=box(1,1,1) | array(step=(0.6,0,0), count=(2,1,1))",
        ):
            self.assertFalse(evaluate(script, "--export", path, status=1)["ok"])
            self.assertEqual(original, path.read_bytes())

    def test_examples(self):
        for model in (
            "examples/drive_gear",
            "examples/loft_adapter",
            "examples/cable_route",
            "bench/bob/gear_blank",
            "bench/bob/pegboard",
            "bench/bob/pipe_tee",
        ):
            with self.subTest(model=model):
                step = self.root / "part.step"
                result = run("eval", "--json", "--export", step, model + ".s3d")
                self.assertTrue(result["ok"] and step.stat().st_size > 1000)
                step.unlink()

    def test_mesh_exchange(self):
        files = [
            self.root / ("body." + ext)
            for ext in ("ply", "off", "3mf", "gltf", "x3d", "wrl", "amf", "usda", "usdz", "dae")
        ]
        evaluate(PLATE, *(x for file in files for x in ("--export", file)))
        for file in files:
            with self.subTest(ext=file.suffix):
                self.assertGreater(file.stat().st_size, 100)
                if file.suffix in (".3mf", ".gltf", ".ply", ".off"):
                    stats = run("inspect", file)
                    self.assertTrue(stats["ok"])
                    self.assert_size(stats, (40, 20, 6))
                elif file.suffix in (".dae", ".x3d", ".amf"):
                    self.assertIsNotNone(ET.parse(file).getroot())
                elif file.suffix == ".usdz":
                    with zipfile.ZipFile(file) as package:
                        self.assertTrue(package.namelist())
                        self.assertIsNone(package.testzip())
        doc = json.loads((self.root / "body.gltf").read_bytes())
        self.assertTrue(all(buffer["uri"].startswith("data:") for buffer in doc["buffers"]))

    def test_closed_pipe_variants(self):
        for run_radius, tap_radius, offset, solid in [(9, 6, 2, False), (10, 5, -5, False), (8, 4, 0, True)]:
            with self.subTest(radius=run_radius):
                src = f"""_a=cyl({run_radius}mm,45mm) | rot(0,90,0)
_b=cyl({tap_radius}mm,25mm) | at({offset}mm,0,12.5mm)
tee=_a | add(_b)"""
                if not solid:
                    src += f" | cut(cyl(7mm,47mm) | rot(0,90,0)) | cut(cyl(3mm,26mm) | at({offset}mm,0,13mm))"
                file = self.root / "tee.glb"
                evaluate(src, "--export", file)
                stats = run("inspect", file)
                self.assertTrue(stats["ok"] and stats["signed_volume_ml"] > 0)
                self.assertAlmostEqual(stats["size_mm"][0], 45, delta=0.01)


if __name__ == "__main__":
    unittest.main()
