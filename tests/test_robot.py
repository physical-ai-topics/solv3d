"""MuJoCo integration and independent checks for exported mesh files."""

import json
import sys
import tempfile
import unittest
from pathlib import Path

import mujoco
import numpy as np
from test_engine import ROOT, run

sys.path.insert(0, str(ROOT))
from tools.inspect_mesh import inspect
from tools.sim.replay_grasp import replay


class PhysicalAI(unittest.TestCase):
    def test_bottle_and_joint_frames(self):
        with tempfile.TemporaryDirectory() as temp:
            result = run("grasp", "--budget", "5", "--out-dir", temp)
            self.assertTrue(result["ok"])
            self.assertIn("lost_grasp", result["attempts"][0]["reasons"])
            selected = Path(temp) / result["selected"]
            self.assertEqual(len(result["holdout"]), 3)
            self.assertTrue(all(row["passed"] for row in result["holdout"]))
            self.assertTrue(replay(Path(temp))["reproduced"])
            models = [mujoco.MjModel.from_xml_path(str(selected / f"arm.{ext}")) for ext in ("xml", "urdf")]
            self.assertEqual(models[0].nu, 8)
            self.assertEqual(models[1].nu, 0)
            for model in models:
                self.assertEqual(model.njnt, 8)
                self.assertEqual(np.count_nonzero(model.jnt_type == mujoco.mjtJoint.mjJNT_HINGE), 6)
                self.assertEqual(np.count_nonzero(model.jnt_type == mujoco.mjtJoint.mjJNT_SLIDE), 2)
            for i in range(8):
                states = []
                for model in models:
                    data = mujoco.MjData(model)
                    mujoco.mj_forward(model, data)
                    # The slide frame is on the roll axis. Its pad is offset from that axis.
                    side = "pad_a" if i != 7 else "pad_b"
                    pad = next(
                        k
                        for k, mesh_id in enumerate(model.geom_dataid)
                        if model.mesh(mesh_id).name.endswith(side)
                    )
                    reference = data.geom_xpos[pad].copy()
                    data.qpos[i] = 0.1 if i < 6 else 0.002
                    mujoco.mj_forward(model, data)
                    finger = data.body("left" if i != 7 else "right")
                    states.append(np.r_[finger.xpos, finger.xmat, data.geom_xpos[pad]])
                    self.assertGreater(np.linalg.norm(data.geom_xpos[pad] - reference), 1e-5)
                np.testing.assert_allclose(*states, atol=1e-6)
            self.assertTrue(inspect(selected / "arm_xml_pad_a.stl")["ok"])

    def test_failed_search(self):
        with tempfile.TemporaryDirectory() as temp:
            result = run("grasp", "--force-cap", "1", "--budget", "1", "--out-dir", temp, status=2)
            self.assertNotIn("selected", result)
            self.assertIn("force_limit", result["attempts"][0]["reasons"])
            self.assertEqual(result, json.loads((Path(temp) / "report.json").read_text()))

    def test_conversion_and_open_edge(self):
        with tempfile.TemporaryDirectory() as temp:
            source = Path(temp) / "part.glb"
            run("eval", "--json", "--export", source, "-", src="part = box(10mm,20mm,30mm)")
            for ext in ["ply", "off", "stl", "obj", "glb"]:
                dest = Path(temp) / f"out.{ext}"
                metrics = inspect(source, dest)
                self.assertTrue(metrics["ok"])
                np.testing.assert_allclose(metrics["size_mm"], [10, 20, 30], atol=0.1)
                source = dest
            self.assertTrue(inspect(source)["ok"])
            bad = Path(temp) / "open.obj"
            bad.write_text("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
            result = run("inspect", bad, status=2)
            self.assertEqual(result["boundary_edges"], 3)


if __name__ == "__main__":
    unittest.main()
