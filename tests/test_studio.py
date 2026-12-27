"""Portable regression checks for template skins, weather and native exchange."""

import os
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_engine import BIN, ROOT, evaluate, run
from test_surface import glb

SCENE = "a=box(0.9,0.6,0.1)\ncamera((1.2,-1.1,1.2),look=(0,0,0))\n"


class Studio(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)

    def render(self, src, *args, status=0):
        png = self.folder / "test.png"
        script = self.folder / "temp.s3d"
        script.write_text(src, encoding="utf-8")
        result = run(
            "render",
            "--json",
            "--engine",
            "trace",
            "--out",
            png,
            "--size",
            "96x72",
            "--spp",
            "2",
            *args,
            script,
            status=status,
        )
        if status:
            self.assertFalse(result["ok"])
            return
        return png.read_bytes()

    def test_clips_contain_normalized_joint_weights(self):
        for name, count in (("wing", 15), ("walker", 15), ("field_fox", 17)):
            with self.subTest(name=name):
                out = self.folder / (name + ".glb")
                info = run(
                    "animate",
                    "--param",
                    "t=0:1",
                    "--frames",
                    "9",
                    "--out",
                    out,
                    ROOT / "examples" / (name + ".s3d"),
                )
                self.assertFalse(info["verified"])
                doc, data = glb(out)
                (skin,) = doc["skins"]
                self.assertEqual(len(skin["joints"]), count)
                ibm = doc["accessors"][skin["inverseBindMatrices"]]
                self.assertEqual((ibm["type"], ibm["count"]), ("MAT4", count))
                (animation,) = doc["animations"]
                self.assertGreater(len(animation["channels"]), 2)
                for channel in animation["channels"]:
                    self.assertIn(channel["target"]["node"], skin["joints"])
                    sampler = animation["samplers"][channel["sampler"]]
                    self.assertEqual(doc["accessors"][sampler["output"]]["count"], 9)

                def rows(index, fmt):
                    accessor = doc["accessors"][index]
                    view = doc["bufferViews"][accessor["bufferView"]]
                    offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
                    return struct.iter_unpack(
                        fmt, data[offset : offset + accessor["count"] * struct.calcsize(fmt)]
                    )

                mixed = False
                for node in doc["nodes"]:
                    if "mesh" not in node:
                        continue
                    self.assertEqual(node["skin"], 0)
                    attrs = doc["meshes"][node["mesh"]]["primitives"][0]["attributes"]
                    joints = rows(attrs["JOINTS_0"], "<4H")
                    weights = rows(attrs["WEIGHTS_0"], "<4f")
                    self.assertEqual(
                        doc["accessors"][attrs["JOINTS_0"]]["count"],
                        doc["accessors"][attrs["WEIGHTS_0"]]["count"],
                    )
                    for ids, w in zip(joints, weights):
                        self.assertLess(max(ids), count)
                        self.assertGreaterEqual(min(w), 0)
                        self.assertAlmostEqual(sum(w), 1, places=5)
                        mixed |= w[1] > 0.05
                self.assertTrue(mixed)

    def test_multiple_motions_and_custom_skeleton(self):
        path = self.folder / "moves.glb"
        args = ("animate", "--param", "t=0:1", "--frames", "9", "--out", path)
        names = ["walk", "run", "idle", "wave", "jump"]
        run(*args, "--motions", ",".join(names), "examples/walker.s3d")
        doc, _ = glb(path)
        self.assertEqual([clip["name"] for clip in doc["animations"]], names)
        self.assertEqual(len(doc["skins"]), 1)
        # Switching actions must reset previously keyed joints, including
        # constant tracks in the destination action.
        expected = {
            (joint, prop) for joint in doc["skins"][0]["joints"] for prop in ("translation", "rotation")
        }
        for action in doc["animations"]:
            keyed = {(ch["target"]["node"], ch["target"]["path"]) for ch in action["channels"]}
            self.assertTrue(expected.issubset(keyed), action["name"])
        fbx = self.folder / "moves.fbx"
        run(*args[:-1], fbx, "--motions", ",".join(names), "examples/walker.s3d")
        blob = fbx.read_bytes()
        self.assertTrue(b"KeyValueFloat" in blob)
        self.assertEqual(blob.count(b"\0\1AnimStack"), len(names))
        for name in names:
            self.assertTrue(name.encode() + b"\0\1AnimStack" in blob, name)
        run(*args, "examples/fin.s3d")
        doc, _ = glb(path)
        self.assertEqual([doc["nodes"][i]["name"] for i in doc["skins"][0]["joints"]], ["base", "mid", "tip"])
        for bad in [
            'rig("custom")',
            'rig("custom")\nbone("base",head=(0,0,0),tip=(0,0,0))',
            'rig("custom")\nbone("tip",parent="missing",head=(0,0,0),tip=(0,0,1))',
        ]:
            self.assertFalse(evaluate(SCENE + bad, status=1)["ok"])

    def test_no_encoder_required(self):
        args = (
            "animate",
            "--param",
            "t=0:1",
            "--frames",
            "4",
            "--fps",
            "12",
            "--size",
            "80x64",
            "--spp",
            "1",
            "--blur",
            "0.5",
            "--steps",
            "2",
        )
        for ext in ["gif", "y4m", "png"]:
            path = self.folder / ("fin." + ext)
            result = run(*args, "--out", path, "examples/fin.s3d")
            self.assertIsNone(result["mp4"])
            if ext == "gif":
                raw = path.read_bytes()
                self.assertTrue(raw.startswith(b"GIF89a") and raw.endswith(b";"))
                self.assertIn(b"NETSCAPE2.0", raw)
            elif ext == "y4m":
                header, raw = path.read_bytes().split(b"\n", 1)
                self.assertIn(b"W80 H64 F12:1", header)
                self.assertEqual(len(raw), 4 * (80 * 64 * 3 + 6))
            else:
                frames = sorted(self.folder.glob("fin-*.png"))
                self.assertEqual(len(frames), 4)
                self.assertNotEqual(frames[0].read_bytes(), frames[1].read_bytes())

    def test_invalid_effects_and_verification(self):
        for bad in [
            'rig("unknown")',
            'rig("bird",motion="wave")',
            'rig("human",parts=["missing"])',
            'rig("human")\npose("missing",(0,0,1))',
            'rig("human")\nlink("base",parts=["a"])',
            "fog(density=-1)",
            "rain(count=0.3)",
            "snow(count=999999)",
            "sky(sun=(1,1,-1))",
            'hdri("../sky.hdr")',
        ]:
            with self.subTest(bad=bad):
                self.assertFalse(evaluate(SCENE + bad, status=1)["ok"])
        self.assertFalse(evaluate("a=box(1,1,1) | fur(length=-1)", status=1)["ok"])
        result = subprocess.run(
            [BIN, "animate", "--param", "t=0:1", "--check-only", ROOT / "examples/walker.s3d"],
            capture_output=True,
            timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"rigid parts", result.stderr + result.stdout)

    def test_seeded_effects(self):
        baseline = self.render(SCENE)
        for effect in [
            "sky(sun=(1,1,1))",
            "fog(0.9)",
            "rain(count=500,size=0.003,wet=0.85)",
            "snow(count=800,size=0.015)",
        ]:
            self.assertNotEqual(baseline, self.render(SCENE + effect), effect)
        for kind in ["grass", "fur"]:
            grown = SCENE.replace("0.1)", f"0.1) | {kind}(density=1700,length=0.15,width=0.01,seed=57)")
            first = self.render(grown)
            self.assertNotEqual(first, baseline)
            self.assertEqual(first, self.render(grown))
            self.assertNotEqual(first, self.render(grown + "wind((2,1,0),time=0.17)"))

    def test_hdr_relative_asset_and_rotation(self):
        hdr = self.folder / "sky.hdr"
        header = b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 2 +X 4\n"
        hdr.write_bytes(
            header + bytes([220, 40, 15, 129, 220, 40, 15, 129, 12, 50, 210, 129, 12, 50, 210, 129]) * 2
        )
        src = SCENE + 'hdri("sky.hdr",rotation=0)'
        self.assertNotEqual(self.render(src), self.render(src.replace("rotation=0", "rotation=180")))
        self.render(src + "\nsky()", status=1)
        hdr.write_bytes(b"not an HDR file")
        self.render(src, status=1)

    def test_temporal_exposure(self):
        src = "param t=0 in [0,1]\na=sphere(0.2) | at(t,0,0)\ncamera((0.5,-2,0.1),look=(0.5,0,0))"
        args = ("--shutter", "t=0:1", "--steps", "5", "--transparent")
        frame = self.render(src, *args)
        self.assertNotEqual(frame, self.render(src, "--transparent"))
        self.assertEqual(frame, self.render(src, *args))
        self.render(src, "--shutter", "unknown=0:1", status=1)

    def test_native_exchange_away_from_checkout(self):
        exe = self.folder / Path(BIN).name
        shutil.copy2(BIN, exe)
        env = dict(os.environ, SOLV3D_ROOT=str(self.folder), SOLV3D_PYTHON=str(self.folder / "missing"))
        subprocess.run(
            [
                exe,
                "eval",
                "--json",
                "--native-exchange",
                "--export",
                "type.step",
                "--export",
                "type.fbx",
                "-",
            ],
            input='stamp=text("B08",size=14mm,h=2mm)',
            text=True,
            cwd=self.folder,
            env=env,
            capture_output=True,
            check=True,
            timeout=30,
        )
        self.assertEqual((self.folder / "type.step").read_bytes().count(b"FACETED_BREP("), 3)
        self.assertTrue((self.folder / "type.fbx").read_bytes().startswith(b"Kaydara FBX Binary"))


if __name__ == "__main__":
    unittest.main()
