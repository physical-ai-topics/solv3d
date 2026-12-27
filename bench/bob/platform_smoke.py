"""Check default GLBs and log process times on each native Actions runner."""

import json
import os
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
from tools.inspect_mesh import inspect


def main():
    with tempfile.TemporaryDirectory() as temp:
        for part, genus in (("gear_blank", 1), ("pipe_tee", 2), ("pegboard", 14)):
            output = Path(temp) / (part + ".glb")
            cmd = [os.environ["SOLV3D"], "eval", "--json", "--export", output, HERE / (part + ".s3d")]
            times = []
            for i in range(-3, 21):
                output.unlink(missing_ok=True)
                start = time.perf_counter_ns()
                p = subprocess.run(cmd, capture_output=True, check=True, timeout=90)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                if not json.loads(p.stdout)["ok"] or not output.is_file():
                    raise RuntimeError(part)
                if i >= 0:
                    times.append(elapsed)
            info = inspect(output)
            if not info["ok"] or info["components"] != 1 or info["genus_if_manifold"] != genus:
                raise ValueError(info)
            print(
                f"{part} median_ms={statistics.median(times):.3f} runs=21 triangles={info['triangles']} genus={genus}"
            )


if __name__ == "__main__":
    main()
