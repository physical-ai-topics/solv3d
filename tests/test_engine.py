"""CLI regression tests. Set SOLV3D to run the same suite against a portable build."""

import json
import os
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BIN = os.environ.get("SOLV3D", str(ROOT / ".build/release" / ("solv3d.exe" if os.name == "nt" else "solv3d")))


def run(*args, src=None, status=0):
    result = subprocess.run([BIN, *args], input=src, capture_output=True, text=True, cwd=ROOT, timeout=90)
    if result.returncode != status:
        raise AssertionError((result.returncode, result.stderr[:500], result.stdout[:400]))
    return json.loads(result.stdout or result.stderr)


def evaluate(src, *extra, status=0):
    return run("eval", "--json", *extra, "-", src=src, status=status)


class Engine(unittest.TestCase):
    def test_windows_newlines(self):
        # Exercise file decoding independently of Python's stdin translation.
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "crlf.s3d"
            path.write_bytes(b"// first line\r\npart = box(1,2,3)\r\nensures { watertight(part) }\r\n")
            diag = run("eval", "--json", path)["diagnostics"]
            self.assertEqual([p["name"] for p in diag["parts"]], ["part"])
            self.assertTrue(diag["contracts"][0]["passed"])

    def test_mechanical_examples(self):
        for example in ("loft_adapter", "drive_gear", "cable_route"):
            d = run("eval", "--json", "examples/" + example + ".s3d")["diagnostics"]
            self.assertTrue(d["parts"] and d["contracts"] and d["all_contracts_passed"])
        for bad in [
            "gear(teeth=2,module=1mm,h=5mm)",
            "sweep(rect2d(1,1),path=[(0,0,0),(1,0,0)])",
            "loft([rect2d(1,1),circle2d(2)],z=[0,1])",
        ]:
            self.assertFalse(evaluate("part = " + bad, status=1)["ok"])

    def test_lists_paths_and_color(self):
        batch = "box(40mm,20mm,6mm) | cut([cyl(5mm,10mm),cyl(4mm,10mm,at=(6mm,0,0))])"
        chained = batch.replace("cut([", "cut(").replace("),cyl", ")) | cut(cyl").replace("])", ")")

        def volume(expression):
            return evaluate("part=" + expression)["diagnostics"]["parts"][0]["volume_ml"]

        self.assertAlmostEqual(volume(batch + ' | mat("steel",color="#70aACc")'), volume(chained))
        points = "resample([(0,0,0),(0,0,0),(0,0,1),(0,0,4)],count=5)"
        self.assertAlmostEqual(
            volume("tube(points=" + points + ",r=1)"), volume("capsule((0,0,0),(0,0,4),1)")
        )
        for bad in [
            'box(1,1,1) | mat(color="#GG0000")',
            "box(1,1,1) | cut([sphere(1),2])",
            "tube(points=resample([(0,0,0),(0,0,0)],5),r=1)",
        ]:
            self.assertFalse(evaluate("a=" + bad, status=1)["ok"])

    def test_overlap_contact_and_unknown_names(self):
        scene = "pin = box(10mm,10mm,10mm)\nb = box(10mm,10mm,10mm) | at(OFFSET,0,0)\nensures { TEST }"
        for offset, predicate, code in [
            ("9mm", "no_intersection(pin,b)", 2),
            ("9.99mm", "no_intersection(pin,b)", 2),
            ("10mm", "contact(pin,b)", 0),
            ("11mm", "contact(pin,b)", 2),
            ("9mm", "contact(pin,b)", 2),
            ("10mm", "no_intersection(pin,b)", 0),
            ("12mm", "no_intersection(pni,b)", 1),
            ("12mm", "clearance(pin,typo) > 1mm", 1),
        ]:
            with self.subTest(offset=offset, predicate=predicate):
                reply = evaluate(scene.replace("OFFSET", offset).replace("TEST", predicate), status=code)
                self.assertEqual(reply["ok"], code == 0)

    def test_cannot_export_failed_design(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp) / "failed.glb"
            src = "param x = 10mm in [8mm,12mm]\na = box(x,1cm,1cm)\nsolve(x) { width(a) == 1m }"
            diag = evaluate(src, "--export", out, status=2)["diagnostics"]
            self.assertFalse(diag["solve"]["converged"])
            self.assertFalse(diag["solve"]["goals"][0]["passed"])
            self.assertFalse(out.exists())

    def test_mug_recheck(self):
        diag = run("eval", "--json", "examples/mug.s3d")["diagnostics"]
        self.assertTrue(all(c["passed"] for c in diag["solve"]["goals"]))
        mug = next(p for p in diag["parts"] if p["name"] == "mug")
        self.assertTrue(mug["watertight"])
        self.assertLess(abs(mug["volume_ml"] - 175), 175 * 0.035)
        self.assertLess(abs(mug["size_mm"][2] - 104), 104 * 0.035)

    def test_array_instances(self):
        src = (
            "blocks = box(80mm,80mm,80mm,round=4mm) | z0(0) | "
            'array(step=(150mm,150mm,0),count=(32,32,1)) | mat("aluminum")'
        )
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp) / "array.glb"
            diag = evaluate(src, "--export", out)["diagnostics"]
            self.assertEqual(diag["parts"][0]["components"], 1024)
            data = out.read_bytes()
            (length,) = struct.unpack_from("<I", data, 12)
            gltf = json.loads(data[20 : 20 + length])
            self.assertEqual(len(gltf["meshes"]), 1)
            self.assertEqual(len(gltf["scenes"][0]["nodes"]), 1024)
            self.assertEqual(len({tuple(n["translation"]) for n in gltf["nodes"]}), 1024)
            self.assertEqual({n["mesh"] for n in gltf["nodes"]}, {0})

    def test_profiles_and_paths(self):
        diag = run("eval", "--json", "examples/profile_fitting.s3d")["diagnostics"]
        self.assertTrue(all(p["watertight"] for p in diag["parts"]))
        for line in [
            "a = extrude([(0,0),(1,1),(0,1),(1,0)], h=2)",
            "a = revolve([(-1,0),(1,0),(0,1)])",
            "a = tube(points=[(0,0,0),(0,0,0)], r=1)",
            "a = sphere(2) | radial(2.5)",
            'a = sphere(2)\nlink("base",parts=["ghost"])',
        ]:
            self.assertFalse(evaluate(line, status=1)["ok"])

    def test_motion_checks_endpoint_and_undeclared_pairs(self):
        with tempfile.TemporaryDirectory() as temp:
            scene, log = Path(temp) / "case.s3d", Path(temp) / "report.json"
            scene.write_text("param t = 0 in [0,1]\na = box(1,1,1)\nb = box(1,1,1) | at(2-t*1.1,0,0)")
            args = ["animate", "--check-only", "--frames", "4", "--param", "t=0:1", "--report", log]
            run(*args, scene, status=1)
            result = run(*args, "--all-pairs", scene, status=2)
            self.assertFalse(result["ok"])
            self.assertEqual(result["failed_frames"], 1)
            self.assertIsNone(result["mp4"])
            last = json.loads(log.read_text())["frames"][-1]
            self.assertEqual(last["t"], 1)
            self.assertEqual(last["overlapping_pairs"], [["a", "b"]])


if __name__ == "__main__":
    unittest.main()
