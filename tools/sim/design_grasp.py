"""Search jaw geometry and controller targets against a free object using the exported six-axis example."""

import argparse
import json
import math
import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

import mujoco
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
CLI = os.environ.get("SOLV3D", str(ROOT / ".build/release" / ("solv3d.exe" if os.name == "nt" else "solv3d")))
SOURCE = ROOT / "examples/robot_arm_6dof.s3d"
STEP = 0.001
PI = math.pi
RADIUS = 0.30
SWING = 0.48
HEIGHT = 0.046
BODY_H = 0.13
NECK_H = 0.044
TARGET = np.array([RADIUS * math.cos(SWING), RADIUS * math.sin(SWING), HEIGHT / 2])


def export_arm(folder, pad_mm, width_mm, urdf=False):
    folder.mkdir(parents=True, exist_ok=True)
    args = [
        CLI,
        "eval",
        "--json",
        "--set",
        f"pad_t={pad_mm}mm",
        "--set",
        f"pad_width={width_mm}mm",
        "--export",
        str(folder / ("arm.urdf" if urdf else "arm.xml")),
        str(SOURCE),
    ]
    run = subprocess.run(args, text=True, capture_output=True)
    if run.returncode:
        raise ValueError(run.stderr or run.stdout[:800])


def setup(folder, mass, friction, width, name="trial", shape="bottle"):
    # MuJoCo uses convex hulls for the actual exported finger and pad meshes.
    # Decorative components have no contact surfaces in this task.
    root = ET.parse(folder / "arm.xml").getroot()
    world = root.find("worldbody")
    root.find("option").attrib.update(timestep=str(STEP), cone="elliptic", iterations="80")
    contact = dict(friction=f"{friction} 0.003 0.0001", solref="0.004 1", solimp="0.95 0.99 0.001")
    for geom in world.iter("geom"):
        geom.attrib.update(contype="0", conaffinity="0")
    for body in world.iter("body"):
        body.set("gravcomp", "1")
        joint = body.find("joint")
        if joint is not None:
            joint.set("armature", "0.01")
        if body.get("name") == "hand":
            for geom in body.findall("geom"):
                geom.attrib.update(name="palm", contype="2", conaffinity="1")
        if body.get("name") in ("left", "right"):
            for geom in body.findall("geom"):
                geom.attrib.update(contype="2", conaffinity="1")
                if geom.get("mesh").startswith("pad_"):
                    geom.attrib.update(name=body.get("name") + "_contact", **contact)
                else:
                    geom.attrib.update(name=body.get("name") + "_jaw")
    for servo in root.find("actuator"):
        fingers = servo.get("joint") in ("j_left", "j_right")
        servo.attrib.update(kp="2400" if fingers else "4500", kv="15" if fingers else "105")
    ET.SubElement(world, "geom", type="plane", name="bench", size="0.6 0.6 0.01")
    obj = ET.SubElement(world, "body", name="object", pos=f"{RADIUS} 0 {HEIGHT / 2 + 0.0001}")
    ET.SubElement(obj, "freejoint", name="object_free")
    if shape == "box":
        ET.SubElement(
            obj,
            "geom",
            name="work",
            type="box",
            size=f"{width / 2} 0.012 {HEIGHT / 2}",
            mass=str(mass),
            **contact,
        )
    else:
        # The body's local origin is kept at 23 mm from the bottom for both objects.
        ET.SubElement(
            obj,
            "geom",
            name="bottle_body",
            type="cylinder",
            size=f"0.034 {BODY_H / 2}",
            pos=f"0 0 {(BODY_H - HEIGHT) / 2}",
            mass=str(0.95 * mass),
            **contact,
        )
        ET.SubElement(
            obj,
            "geom",
            name="work",
            type="cylinder",
            size=f"{width / 2} {NECK_H / 2}",
            pos=f"0 0 {BODY_H + (NECK_H - HEIGHT) / 2}",
            mass=str(0.05 * mass),
            **contact,
        )
    path = folder / f"{name}.xml"
    ET.ElementTree(root).write(path, encoding="utf-8")
    return mujoco.MjModel.from_xml_path(str(path))


def pose(z, yaw, finger):
    # Two-link planar IK through the pitch pivot, with the tool pointing down.
    a, b = 0.225, 0.195 + 0.028
    vertical = z + 0.085 - 0.112
    elbow = math.acos((RADIUS**2 + vertical**2 - a * a - b * b) / (2 * a * b))
    shoulder = math.atan2(RADIUS, vertical) - math.atan2(b * math.sin(elbow), a + b * math.cos(elbow))
    return [
        yaw,
        shoulder + math.radians(24),
        elbow - math.radians(102),
        0,
        PI - shoulder - elbow,
        0,
        finger,
        finger,
    ]


def ramp(t, a, b):
    u = min(1.0, max(0.0, (t - a) / (b - a)))
    return u * u * (3 - 2 * u)


def commands(close_mm, shape):
    grip = HEIGHT / 2 if shape == "box" else BODY_H + NECK_H / 2
    for i in range(4200):
        t = i * STEP
        lift = 1 - ramp(t, 0.1, 0.65) + ramp(t, 1.15, 1.75) - ramp(t, 2.55, 3.15) + ramp(t, 3.65, 4.15)
        close = ramp(t, 0.72, 1.08) - ramp(t, 3.22, 3.55)
        yield pose(
            grip + 0.085 * lift, SWING * ramp(t, 1.8, 2.5), 0.009 * (1 - close) + 0.001 * close_mm * close
        )


def simulate(model, close_mm, force_cap, shape):
    data = mujoco.MjData(model)
    controls = np.array(list(commands(close_mm, shape)))
    if np.any(controls < model.actuator_ctrlrange[:, 0]) or np.any(controls > model.actuator_ctrlrange[:, 1]):
        raise ValueError("command outside joint limits")
    data.qpos[:8] = controls[0]
    mujoco.mj_forward(model, data)
    piece = model.body("object").id
    pad = {model.geom(k + "_contact").id for k in ("left", "right")}
    work = model.geom("work").id
    jaws = {model.geom(k + "_jaw").id for k in ("left", "right")}
    jaws.add(model.geom("palm").id)
    obj_ids = set(np.flatnonzero(model.geom_bodyid == piece))
    jaw_contact = False
    buf = np.zeros(6)
    peak, lift, grip_steps, min_carry = 0.0, 0.0, 0, 1.0
    for i, control in enumerate(controls):
        data.ctrl[:] = control
        mujoco.mj_step(model, data)
        force = 0.0
        touching = set()
        for ci in range(data.ncon):
            con = data.contact[ci]
            a, b = con.geom1, con.geom2
            other = a if b in obj_ids else b if a in obj_ids else -1
            if other in jaws:
                jaw_contact = True
            if other in pad or other in jaws:
                if work in (a, b):
                    touching.add(other)
                mujoco.mj_contactForce(model, data, ci, buf)
                force += abs(float(buf[0]))
        peak = max(peak, force)
        h = float(data.xpos[piece, 2]) - HEIGHT / 2
        lift = max(lift, h)
        if 1800 <= i < 2500:
            min_carry = min(min_carry, h)
            if touching == pad:
                grip_steps += 1
    error = float(np.linalg.norm(data.xpos[piece] - TARGET))
    tilt = math.degrees(math.acos(float(np.clip(data.xmat[piece, 8], -1.0, 1.0))))
    reasons = []
    if min_carry < 0.06 or grip_steps < 630:
        reasons.append("lost_grasp")
    if error > 0.008 or tilt > 5 or np.linalg.norm(data.qvel[-6:]) > 0.05:
        reasons.append("placement")
    if jaw_contact:
        reasons.append("metal_contact")
    if peak > force_cap:
        reasons.append("force_limit")
    if not np.isfinite(data.qpos).all() or any(w.number for w in data.warning):
        reasons.append("simulation")
    return dict(
        passed=not reasons,
        reasons=reasons,
        peak_n=round(peak, 3),
        lift_mm=round(lift * 1000, 2),
        carry_min_mm=round(min_carry * 1000, 2),
        opposed_steps=grip_steps,
        target_error_mm=round(error * 1000, 3),
        tilt_deg=round(tilt, 3),
    )


def search(
    folder,
    mass_g=500.0,
    width_mm=24.0,
    friction=0.45,
    force_cap=25.0,
    budget=10,
    shape="bottle",
    exhaustive=False,
):
    """Search discrete pad geometries with feedback from the previous trial."""
    if not (
        0 < mass_g <= 2000
        and 14 <= width_mm <= 34
        and 0.05 <= friction <= 2
        and 0 < force_cap <= 150
        and 1 <= budget <= 100
    ):
        raise ValueError(
            "expected mass (0,2000] g, width 14..34 mm, friction 0.05..2, force (0,150] N, budget 1..100"
        )
    folder = Path(folder).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    attempts = []
    result = dict(
        ok=False,
        shape=shape,
        mujoco=mujoco.__version__,
        mass_g=mass_g,
        width_mm=width_mm,
        friction=friction,
        force_cap_n=force_cap,
        budget=budget,
        exhaustive=exhaustive,
        attempts=attempts,
    )
    # Search 10 thicknesses by 10 widths, starting with the example's 3x15 mm pads.
    designs = [(3.0 + 0.3 * i, 15 + 0.7 * j) for j in range(10) for i in range(10)]
    close = -1.0
    chosen = None
    for index, (thickness, width) in enumerate(designs[:budget]):
        label = f"candidate_{index + 1:03d}"
        # Keep only the selected meshes. A full search would otherwise leave several GB of STL.
        with tempfile.TemporaryDirectory(dir=folder) as scratch:
            trial = Path(scratch)
            export_arm(trial, thickness, width)
            model = setup(trial, mass_g / 1000, friction, width_mm / 1000, shape=shape)
            metrics = simulate(model, close, force_cap, shape)
            row = dict(
                candidate=label,
                pad_mm=round(thickness, 2),
                pad_width_mm=round(width, 2),
                finger_target_mm=round(close, 4),
                **metrics,
            )
            attempts.append(row)
            if metrics["passed"] and chosen is None:
                chosen = row
                selected = folder / label
                shutil.copytree(trial, selected, dirs_exist_ok=True)
                result["selected"] = label
        if metrics["passed"]:
            if not exhaustive:
                break
            continue
        if "simulation" in metrics["reasons"]:
            break
        # Increase squeeze on slip. Back off if contact force is excessive.
        if "force_limit" in metrics["reasons"] or "metal_contact" in metrics["reasons"]:
            close += 0.75
        else:
            close -= 1.0
        close = max(-11.5, min(close, 8.5))

    result["nominal_passes"] = sum(row["passed"] for row in attempts)
    if chosen is not None:
        # Freeze the first passing design before evaluating perturbations. No retry on these results.
        close = chosen["finger_target_mm"]
        export_arm(selected, chosen["pad_mm"], chosen["pad_width_mm"], urdf=True)
        np.save(selected / "commands.npy", np.array(list(commands(close, shape))))
        checks = []
        for k, (mass, mu) in enumerate(
            [(mass_g * 1.05, friction), (mass_g, friction * 0.9), (mass_g, friction * 1.1)]
        ):
            held = setup(selected, mass / 1000, mu, width_mm / 1000, f"check_{k}", shape)
            checks.append(dict(mass_g=mass, friction=mu, **simulate(held, close, force_cap, shape)))
        result.update(ok=all(c["passed"] for c in checks), holdout=checks)
    (folder / "report.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", default="out/grasp")
    parser.add_argument("--mass-g", type=float, default=500)
    parser.add_argument("--width-mm", type=float, default=24)
    parser.add_argument("--friction", type=float, default=0.45)
    parser.add_argument("--force-cap", type=float, default=25)
    parser.add_argument("--budget", type=int, default=10)
    parser.add_argument("--shape", choices=("box", "bottle"), default="bottle")
    parser.add_argument(
        "--exhaustive", action="store_true", help="continue through budget after first success"
    )
    args = parser.parse_args()
    try:
        result = search(
            args.out_dir,
            args.mass_g,
            args.width_mm,
            args.friction,
            args.force_cap,
            args.budget,
            args.shape,
            args.exhaustive,
        )
    except (ValueError, OSError, mujoco.FatalError) as exc:
        print(json.dumps(dict(ok=False, error=str(exc))))
        return 1
    print(json.dumps(result, indent=2))
    return 0 if result["ok"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
