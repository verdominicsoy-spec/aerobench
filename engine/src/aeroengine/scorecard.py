"""The scorecard: every published case against Dominic's pass rule
(docs/superpowers/specs/2026-11-30-trustworthy-design-design.md).

Below stall, every attached angle within LIFT of the tunnel's lift and DRAG
of its drag; at stall, the maximum lift within CLMAX and its angle within
STALL_DEG degrees; points past stall are not scored one by one. A RANS
answer that did not converge never passes. A section is scored 2D against
2D, a finite wing as on the car against the balance.

Reads what the validation runs stored (data/validation/uiuc_results.json,
docs/validation/published/results_rans.json, docs/validation/ground-3d/
results.json); the UIUC tunnel data is read from the download, never
stored. build() writes nothing; the scorecard command writes
data/validation/scorecard.json."""

from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path

import numpy as np

from . import validation
from .wing import su2
from .wing.airfoils import data_dir

LIFT, DRAG, CLMAX, STALL_DEG = 0.05, 0.20, 0.05, 1.5
FILE = data_dir() / "validation" / "scorecard.json"
DOCS = data_dir().parent / "docs" / "validation"

# Regimes the scorecard shows outside the trusted band after the fixes tried
# (spec: "When a case will not pass"); single RANS and Design warn in them.
KNOWN_LIMITS: list[dict] = [
    {"regime": "Single sections near Re 300,000 with a laminar bubble",
     "what": "drag 20 to 76% high from about Cl 1 up, and lift 5 to 16% high near zero lift; negative angles on "
             "cambered sections often do not settle",
     "evidence": "UIUC ten sections at the tunnel's 0.1% turbulence (docs/validation/uiuc-transition): every SU2 "
                 "option tried; the model's turbulent layer behind the bubble is too thin-walled"},
    {"regime": "Slatted wings near maximum lift (transition model)",
     "what": "lift keeps rising past the tunnel's stall",
     "evidence": "30P30N: +5.6% at 21.3 deg, no steady answer at 23.3 deg; fully turbulent SST within 1%"},
    {"regime": "As on the car, very close to the ground (h/c under 0.08)",
     "what": "the run does not settle", "evidence": "Zerihan's wing at h/c 0.067"},
    {"regime": "As on the car: multi-element wings of aspect ratio under 4 over a ground",
     "what": "lift 9 to 47% high and drag 40 to 120% high, worse nearer the ground",
     "evidence": "Zerihan's double-element wing (AR 2.9, Re 0.75 million), low flap at h/c 0.59 to 0.11. The run "
                 "reports the mid-span section's Cl for the whole wing; spanwise strips on the same RANS put the "
                 "wing 12% high at h/c 0.263 (not 26%) with the tip right, and the section itself reads about 10% "
                 "high there (docs/validation/ground-double)"},
    {"regime": "As on the car in free air", "what": "lift 10% low",
     "evidence": "Zerihan's wing; about 4 points of it his tunnel's walls"},
]

# Zerihan's thesis (docs/validation/ground-3d/run.py): the whole wing's CL from the balance, Figure 9b,
# and the freestream CL of 0.69 from the text, by h/c (ground to the wing's lowest point over chord).
ZERIHAN_CL = {"free": 0.69, "0.448": 0.941, "0.224": 1.269, "0.134": 1.612, "0.09": 1.72, "0.067": 1.71}


def _interp(model: list[tuple], alpha: float) -> tuple[float, float] | None:
    """Model Cl and Cd at alpha, linear between converged neighbours only (no extrapolation)."""
    pts = sorted((r[0], r[1], r[2]) for r in model if r[3])
    for (a0, c0, d0), (a1, c1, d1) in zip(pts, pts[1:]):
        if a0 <= alpha <= a1:
            t = 0.0 if a1 == a0 else (alpha - a0) / (a1 - a0)
            return c0 + t * (c1 - c0), d0 + t * (d1 - d0)
    for a, c, d in pts:  # a single converged angle exactly at the tunnel's
        if abs(a - alpha) < 1e-6:
            return c, d
    return None


def _point(alpha, tcl, tcd, cl, cd) -> dict:
    le = (cl - tcl) / max(abs(tcl), validation.LIFT_FLOOR)
    de = None if tcd is None or cd is None else (cd - tcd) / tcd
    return {"alpha": alpha, "tunnel_cl": tcl, "cl": cl, "lift_err": le, "tunnel_cd": tcd, "cd": cd, "drag_err": de,
            "pass": abs(le) <= LIFT and (de is None or abs(de) <= DRAG)}


def _verdict(points: list[dict], missing: list[float], cl_max: dict | None, where=lambda a: f"{a:g} deg") -> dict:
    lift_pass = bool(points) and not missing and all(abs(p["lift_err"]) <= LIFT for p in points)
    drags = [p["drag_err"] for p in points if p["drag_err"] is not None]
    drag_pass = None if not drags else (not missing and all(abs(d) <= DRAG for d in drags))
    why = None
    if missing:
        why = f"no converged RANS answer at {', '.join(where(a) for a in missing)}"
    elif not points:
        why = "no converged RANS answer in the attached range"
    elif cl_max is not None and not cl_max["pass"]:
        why = cl_max.get("why")
    elif not (lift_pass and drag_pass is not False):  # the band itself: say where it is worst
        worst = max(points, key=lambda p: max(abs(p["lift_err"]) / LIFT, abs(p["drag_err"] or 0) / DRAG))
        what = ("lift", worst["lift_err"]) if abs(worst["lift_err"]) / LIFT >= abs(worst["drag_err"] or 0) / DRAG \
            else ("drag", worst["drag_err"])
        why = f"{what[0]} {what[1]:+.1%} at {where(worst['alpha'])}"
    ok = lift_pass and drag_pass is not False and (cl_max is None or cl_max["pass"])
    return {"points": points, "cl_max": cl_max, "lift_pass": lift_pass, "drag_pass": drag_pass, "pass": ok,
            "why": why}


def score_polar(tunnel: list[tuple], model: list[tuple]) -> dict:
    """tunnel: (alpha, cl, cd or None) rows; model: (alpha, cl, cd, converged) rows."""
    tunnel = sorted(tunnel)
    i_max = int(np.argmax([r[1] for r in tunnel]))
    stalls = i_max < len(tunnel) - 1  # the tunnel's lift peaks inside its range
    upto = tunnel[i_max][0] - validation.STALL_BACKOFF if stalls else np.inf
    points, missing = [], []
    for a, tcl, tcd in tunnel:
        if a > upto:
            continue
        m = _interp(model, a)
        if m is None:
            missing.append(a)
        else:
            points.append(_point(a, tcl, tcd, m[0], m[1] if tcd is not None else None))
    cl_max = None
    if stalls:
        ta, tc = tunnel[i_max][0], tunnel[i_max][1]
        conv = sorted((r[0], r[1]) for r in model if r[3])
        cl_max = {"tunnel": tc, "alpha_tunnel": ta, "model": None, "alpha_model": None, "err": None, "pass": False}
        if not conv:
            cl_max["why"] = "no converged RANS angle"
        else:
            j = int(np.argmax([c for _, c in conv]))
            ma, mc = conv[j]
            cl_max.update(model=mc, alpha_model=ma, err=(mc - tc) / abs(tc))
            peaked = any(a > ma and c < mc for a, c in conv[j + 1:])
            if not peaked and ma < ta + STALL_DEG:
                cl_max["why"] = f"RANS does not reach its stall (converged to {conv[-1][0]:g} deg, still rising)"
            elif abs(cl_max["err"]) > CLMAX:
                cl_max["why"] = f"Cl max {cl_max['err']:+.1%} off"
            elif abs(ma - ta) > STALL_DEG:
                cl_max["why"] = f"stall at {ma:g} deg, the tunnel's at {ta:g}"
            else:
                cl_max["pass"] = True
    return _verdict(points, missing, cl_max)


def score_points(points: list[dict], where=lambda a: f"{a:g} deg") -> dict:
    """Single-angle cases: alpha, tunnel_cl, tunnel_cd (or None), cl, cd, converged."""
    pts, missing = [], []
    for p in points:
        if p.get("converged") and p.get("cl") is not None:
            pts.append(_point(p["alpha"], p["tunnel_cl"], p.get("tunnel_cd"), p["cl"], p.get("cd")))
        else:
            missing.append(p["alpha"])
    return _verdict(pts, missing, None, where)


def _published(model: str) -> list[dict]:
    path = DOCS / "published" / "results_rans.json"
    runs = json.loads(path.read_text()) if path.exists() else {}
    out = []
    exp = DOCS / "published" / "data" / "30p30n" / "clalpha_exp.dat"
    run = runs.get(f"30P30N | quick | {model}")
    if run and exp.exists():
        tunnel = [(float(a), float(c), None) for a, c in np.loadtxt(exp, skiprows=1)]
        rows = [(r["alpha"], r["cl"], r["cd"], bool(r["converged"])) for r in run["rows"]]
        out.append({"key": "30p30n", "name": "30P30N three-element wing", "source": "NASA LTPT",
                    "regime": {"re": 9e6, "elements": 3, "ground_hc": None}, "model": f"{model}, quick mesh",
                    **score_polar(tunnel, rows)})
    for name, a, cl, cd in (("NLR 7301 gap 2.6", 13.1, 3.141, 0.0445), ("NLR 7301 gap 1.3", 6.0, 2.416, 0.0229)):
        run = runs.get(f"{name} | quick | {model}")
        row = next((r for r in run["rows"] if abs(r["alpha"] - a) < 1e-6), None) if run else None
        p = {"alpha": a, "tunnel_cl": cl, "tunnel_cd": cd, "cl": row and row["cl"], "cd": row and row["cd"],
             "converged": bool(row and row["converged"])}
        out.append({"key": name.lower().replace(" ", "-").replace(".", ""), "name": f"NLR 7301 main and flap, {name[9:]}%",
                    "source": "NLR (AGARD AR-138 A2)", "regime": {"re": 2.51e6, "elements": 2, "ground_hc": None},
                    "model": f"{model}, quick mesh", **score_points([p])})
    return out


# The UIUC tunnel ran at under 0.1% turbulence. The benchmark in uiuc_results.json runs at the app's
# default (1%), which moves transition, so it is not like for like; the transition study ran the same
# ten sections at 0.1% on the fine mesh (10 Nov 2026; 2D RANS unchanged since but for MPI ranks).
LIKE_FOR_LIKE = DOCS / "uiuc-transition" / "sst_lm_fine.json"


def _uiuc() -> list[dict]:
    view = validation.results_view()
    if LIKE_FOR_LIKE.exists():
        study = json.loads(LIKE_FOR_LIKE.read_text())
        names = {c["key"]: (c["name"], c.get("re")) for r in view["runs"][:1] for c in r["cases"]}
        names.update({k: (t["name"], t["re"]) for k, t in view["tunnel"].items()})
        cases = [{"key": k, "name": names.get(k, (k.upper(), None))[0], "re": names.get(k, (None, None))[1],
                  "rans": v["rows"]} for k, v in study.items()]
        label = "sst-lm, fine mesh, Tu 0.1% (the tunnel's)"
    elif view["runs"]:
        run = view["runs"][0]
        cases, label = run["cases"], f"{run['settings']['model']}, {run['settings']['mesh']} mesh"
    else:
        return []
    out = []
    for c in cases:
        t = view["tunnel"].get(c["key"])
        base = {"key": f"uiuc-{c['key']}", "name": c["name"], "source": "UIUC",
                "regime": {"re": c.get("re"), "elements": 1, "ground_hc": None}, "model": label}
        if t is None:
            why = view.get("tunnel_error") or "no tunnel data for this section"
            out.append({**base, "points": [], "cl_max": None, "lift_pass": False, "drag_pass": None, "pass": False,
                        "why": why})
            continue
        out.append({**base, **score_polar([tuple(r) for r in t["rows"]], [tuple(r) for r in c["rans"]])})
    return out


def _zerihan() -> list[dict]:
    path = DOCS / "ground-3d" / "results.json"
    if not path.exists():
        return []
    res = json.loads(path.read_text())
    out = []
    for h, cl in ZERIHAN_CL.items():
        r = (res.get(h) or {}).get("on_car")
        if not r:
            continue
        # A flow with no steady answer, settled into a cycle and averaged over whole periods, is an answer:
        # the balance measures the same time-mean. A run that never settled is not.
        unsteady = str(r.get("reason") or "").startswith("unsteady")
        s = score_points([{"alpha": 0.0, "tunnel_cl": cl, "tunnel_cd": None, "cl": r["cl"], "cd": None,
                           "converged": bool(r["converged"]) or unsteady}], where=lambda a: "its height")
        if not (r["converged"] or unsteady):
            s["why"] = r.get("reason") or "not converged"
        elif unsteady:
            s["note"] = "unsteady: the mean over whole periods"
        out.append({"key": f"zerihan-{h}", "name": f"Zerihan's front wing, {'free air' if h == 'free' else f'h/c {h}'}",
                    "source": "Zerihan 2001 (balance)",
                    "regime": {"re": 4.5e5, "elements": 1, "ground_hc": None if h == "free" else float(h)},
                    "model": "as on the car, sst-lm fine mesh", **s})
    return out


def _zerihan_double() -> list[dict]:
    """Zerihan's double-element wing in ground effect (docs/validation/ground-double): as on the car
    against the balance's CL and CD at each height, one case per flap deflection."""
    path = DOCS / "ground-double" / "results.json"
    if not path.exists():
        return []
    res = json.loads(path.read_text())
    out = []
    for flap, title in (("datum", "datum flap"), ("low", "flap 8.5 deg less")):
        rows = sorted((r for r in res.values() if r["flap"] == flap), key=lambda r: -r["hc"])
        if not rows:
            continue
        pts = [{"alpha": r["hc"], "tunnel_cl": r["measured"]["cl"], "tunnel_cd": r["measured"]["cd"], "cl": r["cl"],
                "cd": r["cd"], "converged": bool(r["converged"]) or bool(r.get("unsteady"))}
               for r in rows if r["measured"]["cl"] is not None]
        s = score_points(pts, where=lambda a: f"h/c {a:g}")
        out.append({"key": f"zerihan-double-{flap}", "name": f"Zerihan's double-element wing, {title}",
                    "source": "Zerihan 2001 (balance)", "regime": {"re": 7.5e5, "elements": 2,
                                                                     "ground_hc": min(r["hc"] for r in rows)},
                    "model": "as on the car, sst-lm fine mesh", "note": "points by height h/c, not angle", **s})
    return out


def _optimiser() -> list[dict]:
    """Design's way (estimate, then RANS deciding) against the true RANS optimum of the same problem
    (docs/validation/optimiser/acceptance.py): passes within 2% of the grid's best."""
    path = DOCS / "optimiser" / "acceptance.json"
    if not path.exists():
        return []
    out = []
    for key, r in json.loads(path.read_text()).items():
        t, p = r["truth_best"], r.get("pick")
        out.append({"key": key, "name": {"A": "NACA 4412 main and flap: flap angle and gap, most downforce",
                             "G": "the same wing over a ground: ride height and flap angle, most downforce"}.get(key, key),
                    "truth": t, "pick": p, "shortfall": r.get("shortfall"), "pass": bool(r.get("pass")),
                    "estimate_best": r.get("estimate_best"), "rans_trials": r.get("rans_trials"),
                    "minutes": r.get("minutes"), "settings": r.get("settings")})
    return out


# The stored runs were judged before the converged rule became the 500-iteration mean (su2.judge, 30 Nov
# 2026); the histories were not kept, so they can't be judged again without running them. Clear (None) once
# the validation has run again under the new rule.
CONVERGENCE_NOTE = ("Runs judged by the rule before 30 Nov 2026 (residual down 3 to 4 orders, forces still within "
                    "0.05 to 0.1%); converged is now the 500-iteration mean of Cl and Cd held within 1%. "
                    "Not yet run again under it.")


def build() -> dict:
    model = su2.DEFAULT_MODEL
    cases = _published(model) + _uiuc() + _zerihan() + _zerihan_double()
    return {"date": datetime.now().isoformat(timespec="seconds"),
            "rule": {"lift": LIFT, "drag": DRAG, "cl_max": CLMAX, "stall_deg": STALL_DEG},
            "cases": cases, "passed": sum(c["pass"] for c in cases), "limits": list(KNOWN_LIMITS),
            "optimiser": _optimiser(), "convergence_note": CONVERGENCE_NOTE}


def write(path: Path = FILE) -> dict:
    out = build()
    path.write_text(json.dumps(out, indent=1))
    return out
