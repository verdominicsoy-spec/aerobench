"""The true RANS optimum of a small optimiser problem: a grid of RANS runs
over its variables, as Wing Lab runs RANS (rans.solve, the default model),
so a RANS-decided Design pick can be scored against it.

Problem A (see small_study.py): NACA 4412 main 300 mm at 3 deg, flap 140 mm,
flap angle and gap free, most downforce, free air, 15 m/s.

    cd engine && uv run python ../docs/validation/optimiser/rans_truth.py <workdir> [mesh] [cores]
Results merge into rans_truth.json beside this script (resumable: a point
already there is not run again)."""

from __future__ import annotations

import json
import shutil
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from small_study import PROBLEMS  # noqa: E402

from aeroengine.job import EngineError  # noqa: E402
from aeroengine.wing import optimise, rans, su2  # noqa: E402
from aeroengine.wing.geometry import Variable, apply  # noqa: E402

HERE = Path(__file__).resolve().parent
OUT = HERE / "rans_truth.json"
FLAPS = [20.0, 23.0, 25.0, 26.0, 27.0, 28.0, 29.0, 30.0, 32.0]
GAPS = [0.006, 0.009, 0.012, 0.016, 0.020, 0.025]
# Problem G: A's wing over a ground at 15 m/s, ride height (lowest point, m) and flap angle free.
G_FLAPS = [18.0, 21.0, 24.0, 27.0, 30.0, 33.0]
G_HEIGHTS = [0.045, 0.06, 0.08, 0.11, 0.15, 0.20]


def problem(key):
    """(base wing, variables, objective, grid of (name1, name2) values, row keys) for A or G."""
    make, variables, objective = PROBLEMS["A"]
    base = make()
    if key == "A":
        return base, variables, objective, [(f, g) for g in GAPS for f in FLAPS], ("flap", "gap")
    base.ride_height = 0.15
    return (base, [Variable(0, "height", 0.04, 0.22), Variable(1, "angle", 15.0, 36.0)], objective,
            [(h, f) for h in G_HEIGHTS for f in G_FLAPS], ("height", "flap"))


def main() -> None:
    work = Path(sys.argv[1])
    mesh = sys.argv[2] if len(sys.argv) > 2 else "quick"
    cores = int(sys.argv[3]) if len(sys.argv) > 3 else 12
    which = sys.argv[4] if len(sys.argv) > 4 else "A"
    base, variables, objective, grid, cols = problem(which)
    spec = optimise.Spec([Variable(v.element, v.kind, v.low, v.high) for v in variables], objective=objective,
                         solver="rans")
    names = [v.name for v in spec.variables]
    data = json.loads(OUT.read_text()) if OUT.exists() else {}
    key = f"{which} | {mesh} | {su2.DEFAULT_MODEL}"
    rows = data.setdefault(key, [])
    have = {tuple(r[c] for c in cols) for r in rows}
    for values in grid:
        if values in have:
            continue
        if True:
            wing = apply(base, *optimise.resolve(spec, dict(zip(names, values)))[:2])
            folder = work / f"{which}_{mesh}_{values[0]:g}_{values[1]:g}"
            folder.mkdir(parents=True, exist_ok=True)
            els = [{"coords": e.placed().tolist(), "unit": e.unit.tolist(), "angle": e.angle,
                    "inverted": e.inverted, "chord": e.chord} for e in wing.elements]
            q = {"elements": els, "speed": 15.0, "alpha": 0.0, "mesh": mesh, "ride_height": wing.ride_height}
            t = time.time()
            try:
                r = rans.solve(q, folder, folder / "wing.su2", None, cores, None, lambda *a: None,
                               lambda *a, **k: None, field=False)
                row = {**dict(zip(cols, values)), "cl": r["cl"], "cd": r["cd"], "converged": bool(r["converged"]),
                       "separated": bool(r.get("separated")), "reason": r.get("reason") or r.get("separation"),
                       "regions": r.get("regions"), "seconds": time.time() - t}
            except EngineError as exc:
                row = {**dict(zip(cols, values)), "error": exc.msg, "seconds": time.time() - t}
            shutil.rmtree(folder, ignore_errors=True)
            rows.append(row)
            OUT.write_text(json.dumps(data, indent=1))
            print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
