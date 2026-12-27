"""Replay the saved controls against the free body in a selected MuJoCo trial."""

import argparse
import json
import subprocess
from pathlib import Path

import mujoco
import numpy as np


def replay(folder, video=None):
    report = json.loads((folder / "report.json").read_text())
    if not report["ok"]:
        raise ValueError("No validated trial to replay")
    item = next(row for row in report["attempts"] if row["candidate"] == report["selected"])
    path = folder / item["candidate"]
    model = mujoco.MjModel.from_xml_path(str(path / "trial.xml"))
    controls = np.load(path / "commands.npy", allow_pickle=False)
    data = mujoco.MjData(model)
    data.qpos[:8] = controls[0]
    mujoco.mj_forward(model, data)
    renderer = encoder = None
    if video:
        width, height = 1280, 720
        model.vis.global_.offwidth, model.vis.global_.offheight = width, height
        model.vis.quality.offsamples = 4
        model.vis.headlight.ambient[:] = [0.45, 0.45, 0.45]
        model.vis.headlight.diffuse[:] = [0.78, 0.78, 0.8]
        model.geom("bench").rgba[:] = [0.32, 0.37, 0.42, 1]
        model.geom("bench").size[:] = [0, 0, 0.03]
        model.geom("work").rgba[:] = [0.18, 0.49, 0.60, 1]
        if report["shape"] == "bottle":
            model.geom("bottle_body").rgba[:] = [0.32, 0.65, 0.74, 1]
        camera = mujoco.MjvCamera()
        mujoco.mjv_defaultCamera(camera)
        camera.lookat[:] = [0.145, 0.04, 0.176]
        camera.elevation, camera.azimuth, camera.distance = -25.0, 63.0, 0.78
        renderer = mujoco.Renderer(model, height=height, width=width)
        encoder = subprocess.Popen(
            [
                "ffmpeg",
                "-v",
                "error",
                "-y",
                "-f",
                "rawvideo",
                "-pix_fmt",
                "rgb24",
                "-s",
                f"{width}x{height}",
                "-r",
                "25",
                "-i",
                "-",
                "-an",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
                "-crf",
                "16",
                "-movflags",
                "+faststart",
                str(video),
            ],
            stdin=subprocess.PIPE,
        )
    peak = 0.0
    try:
        for i, command in enumerate(controls):
            data.ctrl[:] = command
            mujoco.mj_step(model, data)
            peak = max(peak, data.body("object").xpos[2] - 0.023)
            if renderer and i % 40 == 0:
                renderer.update_scene(data, camera=camera)
                # Draw the target ring as a visual annotation, never as a contact geometry.
                for j in range(48):
                    geom = renderer.scene.geoms[renderer.scene.ngeom]
                    angle = (j + 0.5) * 2 * np.pi / 48
                    point = [
                        0.3 * np.cos(0.48) + 0.043 * np.cos(angle),
                        0.3 * np.sin(0.48) + 0.043 * np.sin(angle),
                        0.0005,
                    ]
                    mujoco.mjv_initGeom(
                        geom,
                        mujoco.mjtGeom.mjGEOM_SPHERE,
                        [0.00165] * 3,
                        point,
                        np.eye(3).ravel(),
                        np.array([0.55, 0.92, 0.78, 1], dtype=np.float32),
                    )
                    renderer.scene.ngeom += 1
                encoder.stdin.write(renderer.render().tobytes())
    finally:
        if renderer:
            renderer.close()
        if encoder:
            encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError("ffmpeg failed")
    target = [0.3 * np.cos(0.48), 0.3 * np.sin(0.48), 0.023]
    error = np.linalg.norm(data.body("object").xpos - target)
    if (
        abs(peak * 1000 - item["lift_mm"]) > 0.05
        or abs(error * 1000 - item["target_error_mm"]) > 0.05
        or not np.isfinite(data.qpos).all()
        or any(w.number for w in data.warning)
    ):
        raise RuntimeError("Replay diverged from the recorded result")
    return dict(
        reproduced=True,
        steps=len(controls),
        lift_mm=round(float(peak * 1000), 3),
        target_error_mm=round(float(error * 1000), 3),
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--video", type=Path)
    args = parser.parse_args()
    print(json.dumps(replay(args.folder, args.video)))
