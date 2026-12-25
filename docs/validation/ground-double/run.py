"""Zerihan's double-element wing in ground effect (Tyrrell 026 front-wing main plus its flap, 80% scale)
against AeroBench's RANS as on the car (rans.solve_finite: span, endplates, a moving ground), the
app's default model and mesh. The one published multi-element wing at Formula Student Reynolds number.

Source: J. Zerihan, PhD thesis, University of Southampton, 2001, chapter 8 (see measured.json). Combined
chord 380 mm, span 1100 mm (AR 2.89), endplates 400 x 170 mm, 30 m/s, Re 0.735-0.765e6 on the combined
chord, moving belt, transition free. Flap deflections: datum (Table 4) and -8.5 deg, turned about
x/c 0.567, y/c 0.076. Height h: ground to the wing's lowest point. CL and CD from the balance
(digitised, measured.json).

    cd engine && .venv/bin/python ../docs/validation/ground-double/run.py <cores> <flap: datum|low> [h/c ...]
Results merge into results.json beside this script.
"""
import json
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "published"))
from build import selig, to_element  # noqa: E402  the published cases' geometry path

from aeroengine.wing import rans  # noqa: E402

HERE = Path(__file__).resolve().parent
CHORD, SPAN, ENDPLATE, SPEED, RHO, MU, TU = 0.380, 1.1, 0.170, 30.0, 1.2, 1.8e-5, 0.002
PIVOT = np.array([0.567, 0.076])
FLAPS = {"datum": 0.0, "low": -8.5}  # deg, positive more flap
MEASURED = json.loads((HERE / "measured.json").read_text())
SERIES = {"datum": "datum", "low": "low_-8.5"}


def elements(flap: str) -> list[dict]:
    out = []
    for name, table in (("main", MEASURED["main"]), ("flap", MEASURED["flap"])):
        loop = np.array(table["pressure"][::-1] + table["suction"][1:], float)
        if name == "flap" and FLAPS[flap]:
            # More flap turns the trailing edge further up (the wing is inverted, y up): clockwise is less.
            t = np.radians(FLAPS[flap])
            rot = np.array([[np.cos(t), -np.sin(t)], [np.sin(t), np.cos(t)]])
            loop = (loop - PIVOT) @ rot.T + PIVOT
        el = to_element(selig(loop * CHORD), f"T026 {name}")
        out.append({k: el[k] for k in ("coords", "unit", "chord", "angle", "inverted")})
    return out


def measured(flap: str, hc: float) -> dict:
    def at(series):
        pts = np.array(sorted(MEASURED[series][SERIES[flap]]))
        # Inside the digitised range, or within 0.005 of its ends (the heights asked are rounded).
        return float(np.interp(hc, pts[:, 0], pts[:, 1])) if pts[0, 0] - 0.005 <= hc <= pts[-1, 0] + 0.005 else None

    return {"cl": at("cl"), "cd": at("cd")}


def run(flap: str, hc: float, cores: int) -> dict:
    p = {"elements": elements(flap), "speed": SPEED, "rho": RHO, "mu": MU, "alpha": 0.0, "ref_chord": CHORD,
         "model": "sst-lm", "mesh": "fine", "transition": "auto", "n_crit": 9.0, "turbulence_intensity": TU,
         "ride_height": hc * CHORD, "finite": {"span": SPAN, "endplate": ENDPLATE}}
    work = Path(tempfile.mkdtemp())
    log = lambda *a, **k: print(f"[{flap} {hc}]", *a, flush=True)
    r = rans.solve_finite(p, work, work / "wing.su2", None, cores, None, lambda *a: None, log, field=False)
    return {"cl": -r["cl"], "cd": r["cd"], "converged": r["converged"], "reason": r.get("reason"),
            "unsteady": bool(str(r.get("reason") or "").startswith("unsteady")),
            "separation": r.get("separation"), "regions": r.get("regions"), "finite": r.get("finite")}


if __name__ == "__main__":
    cores, flap = int(sys.argv[1]), sys.argv[2]
    hcs = [float(h) for h in sys.argv[3:]]
    f = HERE / "results.json"
    res = json.loads(f.read_text()) if f.exists() else {}
    for hc in hcs:
        key = f"{flap} {hc:g}"
        if key in res:
            continue
        row = {"flap": flap, "hc": hc, **run(flap, hc, cores), "measured": measured(flap, hc)}
        print(key, json.dumps({k: row[k] for k in ("cl", "cd", "converged", "measured")}), flush=True)
        res = {**(json.loads(f.read_text()) if f.exists() else {}), key: row}  # another series may have written
        f.write_text(json.dumps(res, indent=1))
