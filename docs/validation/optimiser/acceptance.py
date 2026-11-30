"""The optimiser's acceptance test: Design's way (an estimate study, then optimise.refine, RANS
deciding) on problem A, against the true RANS optimum from rans_truth.py's grid of the same RANS.

Passes when the pick's RANS value is within 2% of the grid's best converged, not massively separated
value, and the pick itself converged without massive separation.

    cd engine && uv run python ../docs/validation/optimiser/acceptance.py <workdir> [minutes] [cores]
Writes acceptance.json beside this script."""

from __future__ import annotations

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import trial_row  # noqa: E402
from small_study import PROBLEMS  # noqa: E402

from aeroengine.wing import optimise, rans, su2  # noqa: E402
from aeroengine.wing.geometry import Variable  # noqa: E402

HERE = Path(__file__).resolve().parent
FLOW = {"speed": 15.0, "alpha": 0.0}
SHORTFALL = 0.02


def massive(reason: str | None) -> bool:
    """optimise.massive from rans.separation's words (the grid stored the words, not the regions)."""
    import re

    if not reason:
        return False
    if "from the leading edge" in reason:
        return True
    return any(1 - int(m) / 100 > optimise.MASSIVE_SHARE
               for m in re.findall(r"from (\d+)% of its chord to the trailing edge", reason))


def truth(mesh: str) -> dict:
    rows = json.loads((HERE / "rans_truth.json").read_text())[f"A | {mesh} | {su2.DEFAULT_MODEL}"]
    ok = [r for r in rows if r.get("converged") and not massive(r.get("reason")) and "cl" in r]
    best = max(ok, key=lambda r: -r["cl"])
    return {"flap": best["flap"], "gap": best["gap"], "cl": -best["cl"], "points": len(rows), "usable": len(ok)}


def main() -> None:
    work = Path(sys.argv[1])
    minutes = float(sys.argv[2]) if len(sys.argv) > 2 else 60.0
    cores = int(sys.argv[3]) if len(sys.argv) > 3 else 12
    mesh = "quick"
    make, variables, objective = PROBLEMS["A"]
    base = make()
    spec = optimise.Spec([Variable(v.element, v.kind, v.low, v.high) for v in variables], objective=objective,
                         trials=150, seed=1, solver="estimate")
    work.mkdir(parents=True, exist_ok=True)
    db = work / "acceptance.db"
    optimise.run(base, spec, lambda w, f: optimise.from_estimate(trial_row(w, FLOW)), db, "A", work)

    def evaluate(wing, folder):
        els = [{"coords": e.placed().tolist(), "unit": e.unit.tolist(), "angle": e.angle, "inverted": e.inverted,
                "chord": e.chord} for e in wing.elements]
        q = {"elements": els, **FLOW, "mesh": mesh, "ride_height": wing.ride_height}
        return rans.solve(q, folder, folder / "wing.su2", None, cores, None, lambda *a: None, lambda *a, **k: None,
                          field=False)

    t0 = time.time()
    out = optimise.refine(base, spec, db, "A", evaluate, work, minutes,
                          log=lambda m, **k: print(m, flush=True))
    w = out["winner"]
    t = truth(mesh)
    pick = None if w is None else {"flap": w["params"]["angle_1"], "gap": w["params"]["gap_1"], "cl": w["load"],
                                   "cd": w["cd"]}
    shortfall = None if pick is None else 1 - pick["cl"] / t["cl"]
    res = {"A": {"truth_best": t, "pick": pick, "estimate_best": out["estimate_best"]["params"],
                 "seeds": [s["params"] for s in out["seeds"]], "rans_trials": len(out["trials"]),
                 "minutes": round((time.time() - t0) / 60, 1), "shortfall": shortfall,
                 "pass": shortfall is not None and shortfall <= SHORTFALL,
                 "settings": {"mesh": mesh, "model": su2.DEFAULT_MODEL, "refine_minutes": minutes}}}
    (HERE / "acceptance.json").write_text(json.dumps(res, indent=1))
    print(json.dumps(res, indent=1))


if __name__ == "__main__":
    main()
