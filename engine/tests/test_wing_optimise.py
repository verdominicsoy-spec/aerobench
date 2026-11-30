"""Wing geometry (the app's rules, in Python) and the optimiser loop, with a
stand-in for the RANS run so the loop's bookkeeping is tested in seconds."""

from __future__ import annotations

import json

import numpy as np
import optuna
import pytest

from aeroengine.job import EngineError
from aeroengine.wing import optimise
from aeroengine.wing.airfoils import naca4
from aeroengine.wing.geometry import Element, Variable, Wing, apply


def _area(p):
    return 0.5 * np.sum(p[:-1, 0] * p[1:, 1] - p[1:, 0] * p[:-1, 1])


def _starter() -> Wing:
    s = naca4("4412")
    w = Wing([Element(s, 0.30, 3.0, np.zeros(2), True), Element(s, 0.14, 25.0, np.array([0.27, 0.025]), True)])
    w.set_gap(0.012, 1)
    return w


def test_placing_matches_the_app():
    s = naca4("4412")
    up = Element(s, 0.5, 0.0, np.array([1.0, 2.0]), False)
    assert np.allclose(up.placed(), s * 0.5 + (1, 2))
    down = Element(s, 0.5, 0.0, np.array([1.0, 2.0]), True)
    assert np.allclose(down.placed(), s[::-1] * (0.5, -0.5) + (1, 2))
    # Counter-clockwise (Selig) either way up.
    assert _area(up.placed()) > 0 and _area(down.placed()) > 0
    # A bigger angle: trailing edge down upright, up when inverted.
    assert Element(s, 1, 10, np.zeros(2), False).trailing_edge[1] < -0.15
    assert Element(s, 1, 10, np.zeros(2), True).trailing_edge[1] > 0.15
    assert np.allclose(np.linalg.norm(Element(s, 1, 10, np.zeros(2), True).chord_direction), 1)


def test_gap_and_overlap_setters():
    w = _starter()
    assert w.gap(1) == pytest.approx(0.012, abs=1e-9)
    w.set_overlap(0.02, 1)
    assert w.overlap(1) == pytest.approx(0.02, abs=1e-12)
    before = w.elements[1].leading_edge.copy()
    w2 = apply(w, {"gap_1": 0.015, "overlap_1": 0.01})
    assert w2.gap(1) == pytest.approx(0.015, abs=1e-6) and w2.overlap(1) == pytest.approx(0.01, abs=1e-6)
    assert np.array_equal(w.elements[1].leading_edge, before)  # the base is untouched


def test_turning_a_flap_keeps_its_slot():
    w = _starter()
    w2 = apply(w, {"angle_1": 35.0})
    assert w2.elements[1].angle == 35.0
    assert w2.gap(1) == pytest.approx(w.gap(1), abs=1e-6) and w2.overlap(1) == pytest.approx(w.overlap(1), abs=1e-6)
    # Turning the main element carries the flap round with the slot intact.
    w3 = apply(w, {"angle_0": 8.0})
    assert w3.issues() == []
    assert w3.gap(1) == pytest.approx(w.gap(1), abs=1e-6) and w3.overlap(1) == pytest.approx(w.overlap(1), abs=1e-6)


def test_issues():
    w = _starter()
    assert w.issues() == []
    assert any("intersect" in m for m in apply(w, {"overlap_1": 0.12}).issues())
    w.min_gap = 0.02
    assert any("under the minimum gap" in m for m in w.issues())
    w.min_gap = 0.005
    w.rules_box = (-0.01, -0.2, 0.35, 0.2)
    assert any("outside the rules box" in m for m in w.issues())


def test_scores_and_penalties():
    spec = optimise.Spec([Variable(1, "angle", 0, 40)], objective="max_cl_cd_cap", cd_cap=0.05)
    assert optimise.score(spec, 2.0, 0.04) == (2.0, True)
    v, ok = optimise.score(spec, 2.0, 0.055)  # 10 % over the cap costs 1
    assert v == pytest.approx(1.0) and not ok
    spec = optimise.Spec([Variable(1, "angle", 0, 40)], objective="min_cd_cl_target", cl_target=2.0)
    assert spec.direction == "minimize"
    assert optimise.score(spec, 2.1, 0.04) == (0.04, True)
    v, ok = optimise.score(spec, 1.8, 0.04)
    assert v == pytest.approx(0.08) and not ok
    with pytest.raises(EngineError):
        optimise.Spec([Variable(1, "angle", 0, 40)], objective="max_cl_cd_cap")
    with pytest.raises(EngineError):
        optimise.Spec([Variable(1, "angle", 10, 5)])


def _fake(fail_every=0):
    """Downforce peaks at a flap angle of 30 degrees and a 12 mm gap."""
    calls = {"n": 0}

    def evaluate(wing: Wing, folder):
        calls["n"] += 1
        assert folder.is_dir()
        if fail_every and calls["n"] % fail_every == 0:
            raise EngineError("SU2 diverged at every CFL tried")
        a, g = wing.elements[1].angle, wing.gap(1)
        load = 2.5 - ((a - 30) / 10) ** 2 - ((g - 0.012) / 0.004) ** 2
        return {"cl": -load, "cd": 0.05, "cm": -0.2, "converged": not (fail_every and calls["n"] % fail_every == 1 and calls["n"] > 1),
                "reason": "Cl still moving", "elements": [{"cl": -0.6 * load}, {"cl": -0.4 * load}], "mesh": {"cells": 1}}

    return evaluate, calls


def test_finds_the_optimum_and_records_everything(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.02)], trials=30, seed=1)
    evaluate, _ = _fake()
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "work")
    assert out["base_sections"] is None  # no shape variables: nothing to keep
    assert out["complete"] == 30 and out["failed"] == 0
    first = out["trials"][0]
    assert first["params"] == pytest.approx({"angle_1": 25.0, "gap_1": 0.012}, abs=1e-6)  # the wing as drawn
    best = out["trials"][out["best"]]
    assert best["load"] > 2.3 and best["load"] == pytest.approx(-best["cl"])
    assert best["placement"][1]["angle"] == pytest.approx(best["params"]["angle_1"])
    assert best["gaps"][0] == pytest.approx(best["params"]["gap_1"], abs=1e-6)
    assert json.loads((tmp_path / "s.json").read_text())["best"] == out["best"]
    assert not any((tmp_path / "work").iterdir())  # trial folders are removed


def test_failures_are_recorded_and_the_study_carries_on(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40)], trials=12, seed=2)
    evaluate, _ = _fake(fail_every=4)
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    states = [t["state"] for t in out["trials"] if t["state"] != "invalid"]  # invalid wings are never run
    assert len(states) == 12 and out["failed"] >= 4
    reasons = {t["reason"] for t in out["trials"] if t["state"] == "fail"}
    assert any("diverged" in r for r in reasons) and any("not converged" in r for r in reasons)
    assert out["best"] is not None and out["trials"][out["best"]]["state"] == "complete"


def test_invalid_wings_are_never_run_and_do_not_count(tmp_path):
    # Wide angle bounds: big flap angles hit the main element.
    spec = optimise.Spec([Variable(1, "angle", 15, 60), Variable(1, "gap", 0.003, 0.02)], trials=15, seed=1)
    evaluate, calls = _fake()
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    assert out["complete"] == 15 == calls["n"] and out["invalid"] > 0
    bad = [t for t in out["trials"] if t["state"] == "invalid"]
    assert all(t["value"] is None and "Main and Flap 1" in t["reason"] for t in bad)
    assert out["trials"][out["best"]]["state"] == "complete"


def test_bounds_with_no_valid_wing_stop_the_study(tmp_path):
    spec = optimise.Spec([Variable(1, "overlap", 0.10, 0.14)], trials=4, seed=3)
    evaluate, calls = _fake()
    with pytest.raises(EngineError, match="broke a constraint"):
        optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    assert calls["n"] == 0


def test_resume_and_interrupted_trials(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40)], trials=5, seed=4)
    evaluate, calls = _fake()
    optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    # A trial cut off mid-run (the app quit): left running in the file.
    study = optuna.load_study(study_name="s", storage=f"sqlite:///{tmp_path / 's.db'}")
    cut = study.ask({"angle_1": optuna.distributions.FloatDistribution(15, 40)})
    spec.trials = 8
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    assert out["complete"] == 8 and calls["n"] == 8
    assert out["trials"][cut.number]["reason"] == "interrupted"
    assert any(t["params"] == cut.params for t in out["trials"][cut.number + 1:])  # run again
    other = optimise.Spec([Variable(1, "gap", 0.005, 0.02)], trials=9)
    with pytest.raises(EngineError, match="other design variables"):
        optimise.run(_starter(), other, evaluate, tmp_path / "s.db", "s", tmp_path / "w")


@pytest.mark.parametrize("sampler", ["tpe", "cmaes"])
def test_parallel_trials(tmp_path, sampler):
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.02)], trials=16, parallel=4,
                         sampler=sampler, seed=5)
    evaluate, calls = _fake()
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    assert out["complete"] == 16 and calls["n"] == 16
    assert sum(t["state"] == "complete" for t in out["trials"]) == 16  # plus any invalid wings, never run


def test_fallback_scheme_trials_are_failed(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 20, 35)], trials=3, seed=6)
    evaluate, _ = _fake()

    def on_fallback(wing, folder):
        return {**evaluate(wing, folder), "scheme": "fds"}

    out = optimise.run(_starter(), spec, on_fallback, tmp_path / "s.db", "s", tmp_path / "w")
    assert out["failed"] == 3 and all("fallback" in t["reason"] for t in out["trials"])


def test_a_resumed_seeded_study_does_not_replay_its_proposals(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.02)], trials=4, seed=7)
    evaluate, _ = _fake()
    for total in (4, 8, 12):  # three sessions, each a fresh process in real use
        spec.trials = total
        out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    points = [tuple(round(v, 9) for v in t["params"].values()) for t in out["trials"] if t["state"] != "invalid"]
    assert len(points) == len(set(points))


def test_unsettled_runs_are_failed_but_steer_the_sampler(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 45)], trials=10, seed=3)
    evaluate, _ = _fake()

    def separating(wing, folder):
        res = evaluate(wing, folder)
        if wing.elements[1].angle > 34:  # the flap separates: the run never settles
            res.update(converged=False, reason="Cl still moving")
        return res

    out = optimise.run(_starter(), spec, separating, tmp_path / "s.db", "s", tmp_path / "w")
    bad = [t for t in out["trials"] if t["params"]["angle_1"] > 34 and t["state"] != "invalid"]
    assert bad and all(t["state"] == "fail" and t["value"] is None and "not converged" in t["reason"] for t in bad)
    assert out["complete"] + out["failed"] == 10 and out["trials"][out["best"]]["params"]["angle_1"] <= 34
    # The sampler saw each as worse than every real result before it, and before
    # there were two to measure by, as halfway to a wing that breaks a constraint.
    study = optuna.load_study(study_name="s", storage=f"sqlite:///{tmp_path / 's.db'}")
    told = 0
    for t in study.trials:
        if not t.user_attrs.get("unsettled"):
            continue
        before = [o.value for o in study.trials[:t.number] if o.state.name == "COMPLETE"
                  and not o.user_attrs.get("unsettled") and not o.user_attrs.get("invalid")]
        if len(before) < 2:
            assert t.value == -optimise.INVALID / 2
        else:
            told += 1
            assert t.value < min(before)
    assert told


def test_the_best_designs_are_checked_with_another_solver(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.02)], trials=20, seed=8,
                         solver="estimate")
    evaluate, _ = _fake()
    optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    checked = []

    def rans(wing, folder):
        checked.append(round(wing.elements[1].angle, 6))
        load = 2.0 if len(checked) == 2 else 1.5  # RANS prefers the second-best estimate
        return {"cl": -load, "cd": 0.05, "converged": True}

    out = optimise.check(_starter(), spec, tmp_path / "s.db", "s", rans, 3, tmp_path / "w")
    assert len(out["checks"]) == 3 and len(set(checked)) == 3  # three distinct designs
    # The best by the estimate, skipping any within 5% of a range of one already picked.
    spans = {"angle_1": 25.0, "gap_1": 0.014}
    expected = []
    for t in sorted([t for t in out["trials"] if t["state"] == "complete"], key=lambda t: -t["value"]):
        if all(any(abs(t["params"][k] - p["params"][k]) >= optimise.DISTINCT * s for k, s in spans.items()) for p in expected):
            expected.append(t)
    assert [c["number"] for c in out["checks"]] == [t["number"] for t in expected[:3]]
    assert out["checks"][1]["value"] == 2.0 and out["checks"][1]["converged"]
    assert out["solver"] == "estimate"
    # Checking again does not rerun what is already checked.
    optimise.check(_starter(), spec, tmp_path / "s.db", "s", rans, 3, tmp_path / "w")
    assert len(checked) == 3
    # And the study cannot be resumed with another solver.
    with pytest.raises(EngineError, match="another solver"):
        optimise.run(_starter(), optimise.Spec(spec.variables, trials=25, solver="rans"), evaluate, tmp_path / "s.db", "s",
                     tmp_path / "w")


def test_checks_skip_near_copies_and_stop_at_the_first_that_holds(tmp_path):
    """The top of a converged study is one design many times over: checking
    two of them costs two RANS runs to learn one thing. The next check is a
    design apart from it, and a design run stops once one holds."""
    spec = optimise.Spec([Variable(1, "angle", 15, 45), Variable(1, "gap", 0.006, 0.02)], trials=60, seed=3,
                         solver="estimate")
    evaluate, _ = _fake()
    optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    checked = []

    def rans(wing, folder):
        checked.append((wing.elements[1].angle, wing.gap(1)))
        first = len(checked) == 1
        return {"cl": -2.0, "cd": 0.05, "converged": not first, "reason": "Cl still moving" if first else None}

    out = optimise.check(_starter(), spec, tmp_path / "s.db", "s", rans, 3, tmp_path / "w", until_pass=True)
    assert len(checked) == 2  # the first failed, the second held: no third
    (a0, g0), (a1, g1) = checked
    assert abs(a1 - a0) >= 0.05 * 30 or abs(g1 - g0) >= 0.05 * 0.014
    assert [c["converged"] for c in out["checks"]] == [False, True]
    best = sorted([t for t in out["trials"] if t["state"] == "complete"], key=lambda t: -t["value"])
    assert out["checks"][0]["number"] == best[0]["number"]
    near = [t for t in best[1:] if abs(t["params"]["angle_1"] - best[0]["params"]["angle_1"]) < 1.5
            and abs(t["params"]["gap_1"] - best[0]["params"]["gap_1"]) < 0.0007]
    assert near and out["checks"][1]["number"] not in [t["number"] for t in near]  # near copies were passed over


def test_reshaping_a_section():
    from aeroengine.wing.geometry import reshape

    s = naca4("0012")
    assert reshape(s) is s
    cambered = reshape(s, camber=0.02)
    i = int(np.argmin(s[:, 0]))
    up, lo = cambered[: i + 1][::-1], cambered[i:]
    x = np.linspace(0.05, 0.95, 19)
    mean = 0.5 * (np.interp(x, up[:, 0], up[:, 1]) + np.interp(x, lo[:, 0], lo[:, 1]))
    assert mean == pytest.approx(0.02 * 4 * x * (1 - x), abs=2e-4)  # the camber added, the thickness kept
    assert np.interp(0.3, up[:, 0], up[:, 1]) - np.interp(0.3, lo[:, 0], lo[:, 1]) == pytest.approx(0.12, abs=0.002)
    thin = reshape(naca4("2412"), thickness=0.75)
    t = lambda p, k: np.interp(0.3, p[: k + 1][::-1, 0], p[: k + 1][::-1, 1]) - np.interp(0.3, p[k:, 0], p[k:, 1])
    k = int(np.argmin(thin[:, 0]))
    assert t(thin, k) == pytest.approx(0.75 * t(naca4("2412"), k), rel=0.01)
    assert thin.shape == s.shape and thin[k] == pytest.approx(s[k])  # same points, leading edge in place


def test_shape_variables_with_the_quick_estimate(tmp_path):
    """More camber on the flap means more downforce until it separates: the
    estimate-driven search finds it, and the trial's wing carries the shape."""
    from aeroengine.wing.estimate import estimate

    def evaluate(wing, folder):
        els = [{"coords": e.placed().tolist(), "unit": e.unit.tolist(), "chord": e.chord, "angle": e.angle,
                "inverted": e.inverted} for e in wing.elements]
        r = estimate(els, [0.0], 15.0)["rows"][0]
        return {"cl": r["cl"], "cd": r["cd"], "cm": 0.0, "converged": not r["separating"], "reason": "separating",
                "elements": r["elements"]}

    spec = optimise.Spec([Variable(1, "camber", 0.0, 0.03), Variable(1, "thickness", 0.8, 1.2)],
                         trials=16, seed=5, solver="estimate")
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "work")
    assert out["trials"][0]["params"] == {"camber_1": 0.0, "thickness_1": 1.0}
    best = out["trials"][out["best"]]
    assert best["params"]["camber_1"] > 0.01 and best["load"] > out["trials"][0]["load"]
    # The sections the shapes are relative to go with the study, for the app.
    assert np.allclose(out["base_sections"][1], _starter().elements[1].unit, atol=1e-6)
    with pytest.raises(EngineError, match="above zero"):
        optimise.Spec([Variable(1, "thickness", 0.0, 1.2)])


def test_fastest_lap_trades_downforce_for_drag_by_track(tmp_path):
    """A flap angle that buys downforce with drag: the acceleration run wants
    much less of it than the skidpad."""
    from aeroengine.lapsim import Car
    from aeroengine.lapsim.track import resolve

    car = Car(mass=280, cla=2.0, cda=1.0, mu_lat=1.5, mu_long=1.4, power=60000, driven_axle_fraction=0.55,
              aero_balance_driven=0.5, crr=0.015, rho=1.225, v_max=33)

    def evaluate(wing, folder):
        a = wing.elements[1].angle
        load = 1.0 + 0.04 * (a - 15)  # more flap, more downforce...
        cd = 0.03 + 0.0002 * (a - 15) ** 2 + 0.004 * (a - 15)  # ...and more drag
        return {"cl": -load, "cd": cd, "cm": 0.0, "converged": True, "reason": None,
                "elements": [{"cl": -load * 0.6}, {"cl": -load * 0.4}]}

    best = {}
    for kind in ("acceleration", "skidpad"):
        lap = optimise.LapScore(car=car, track=resolve({"builtin": kind}), span=1.0, chord=0.44, endplate=0.25,
                                replaced_cla=0.5, replaced_cda=0.2)
        spec = optimise.Spec([Variable(1, "angle", 15, 45)], objective="min_lap_time", trials=25, seed=3,
                             solver="estimate", lap=lap)
        out = optimise.run(_starter(), spec, evaluate, tmp_path / f"{kind}.db", kind, tmp_path / kind)
        assert out["direction"] == "minimize"
        t = out["trials"][out["best"]]
        best[kind] = t["params"]["angle_1"]
        assert t["value"] == pytest.approx(lap.lap_time(t["load"], t["cd"]))
    # Off the line downforce buys traction, so the acceleration run's best is a
    # shallow minimum near 23 degrees (lap times checked directly), not 15.
    assert best["acceleration"] < 30 and best["skidpad"] > 35
    with pytest.raises(EngineError, match="car and a track"):
        optimise.Spec([Variable(1, "angle", 15, 45)], objective="min_lap_time")


def test_calibration_changes_which_designs_rans_checks(tmp_path):
    """Scaling drag up before ranking moves the check from a high-load,
    high-drag design to a leaner one when the objective weighs drag."""

    def evaluate(wing, folder):
        a = wing.elements[1].angle
        load = 1.0 + 0.04 * (a - 15)
        cd = 0.02 + 0.001 * (a - 15)  # drag grows with the flap: L/D peaks inside the range once drag weighs more
        return {"cl": -load, "cd": cd, "cm": 0.0, "converged": True, "reason": None,
                "elements": [{"cl": -load * 0.6}, {"cl": -load * 0.4}]}

    spec = optimise.Spec([Variable(1, "angle", 15, 45)], objective="max_cl_cd_cap", cd_cap=0.04, trials=30, seed=2,
                         solver="estimate")
    optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "work")
    plain = optimise.check(_starter(), spec, tmp_path / "s.db", "s", evaluate, 1, tmp_path / "w1")
    first = plain["checks"][0]["number"]
    # The estimate's drag turns out half of RANS's: designs near the cap are really over it.
    calibrated = optimise.check(_starter(), spec, tmp_path / "s.db", "s", evaluate, 2, tmp_path / "w2", scale=(1.0, 2.0))
    numbers = [c["number"] for c in calibrated["checks"]]
    angles = {t["number"]: t["params"]["angle_1"] for t in calibrated["trials"]}
    assert numbers[0] == first and angles[numbers[1]] < angles[first]
    optimise.record_anchor(tmp_path / "s.db", "s", spec, {"cl_scale": 1.0, "cd_scale": 2.0, "converged": True})
    assert json.loads((tmp_path / "s.json").read_text())["anchor"]["cd_scale"] == 2.0


def test_sections_and_chords_are_design_variables(tmp_path):
    """A section variable chooses between library sections (categorical, the
    element's own first), a chord variable resizes from the leading edge;
    the slot behind stays where the design puts it."""
    from aeroengine.wing.airfoils import naca4

    keys = ("naca/4412", "naca/2412", "naca/6412")
    sections = {k: naca4(k.split("/")[1]) for k in keys}

    def evaluate(wing, folder):
        # More camber on the flap and a longer main make more load here.
        camber = float(np.max(wing.elements[1].unit[:, 1]))
        load = 1.0 + 4 * camber + 2 * wing.elements[0].chord
        return {"cl": -load, "cd": 0.03, "cm": 0.0, "converged": True, "reason": None,
                "elements": [{"cl": -0.6 * load}, {"cl": -0.4 * load}]}

    spec = optimise.Spec([Variable(1, "airfoil", 0, 0, keys), Variable(0, "chord", 0.25, 0.35)], trials=40, seed=4,
                         solver="estimate", sections=sections)
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    first = out["trials"][0]
    assert first["params"] == {"airfoil_1": 0, "chord_0": pytest.approx(0.30)}  # the wing as drawn
    assert first["airfoils"] == {"1": "naca/4412"} and first["chords"][0] == pytest.approx(0.30)
    best = out["trials"][out["best"]]
    assert best["airfoils"] == {"1": "naca/6412"} and best["chords"][0] > 0.33
    assert out["spec"]["variables"][0]["choices"] == list(keys)
    # The study's best wing: the flap's slot as on the drawn wing, the chosen section in place.
    w = apply(_starter(), *optimise.resolve(spec, best["params"])[:2])
    assert w.gap(1) == pytest.approx(_starter().gap(1), abs=1e-6)
    assert np.allclose(w.elements[1].unit, sections["naca/6412"])
    with pytest.raises(EngineError, match="no coordinates"):
        optimise.Spec([Variable(1, "airfoil", 0, 0, ("naca/4412", "x/unknown"))], sections=sections)
    with pytest.raises(EngineError, match="two or more"):
        optimise.Spec([Variable(1, "airfoil", 0, 0, ("naca/4412",))], sections=sections)


def _var():
    from aeroengine.wing.geometry import Variable

    return Variable(0, "angle", -4.0, 12.0)


def _wing(chord: float):
    """A one-element NACA 6412 wing at the origin, inverted, with this chord."""
    from aeroengine.wing.airfoils import naca4
    from aeroengine.wing.geometry import Element, Wing

    return Wing([Element(naca4("6412"), chord, 3.0, np.zeros(2), True)])


def test_a_bigger_wing_scores_more_downforce():
    from aeroengine.wing.finite import car_contribution
    from aeroengine.wing.optimise import CarScore, Spec, score

    car = CarScore(span=1.2, endplate=0.25, factor=1.0, ref_chord=0.44, base=None, axles=None)
    spec = Spec([_var()], objective="max_cla", car=car)
    small, big = _wing(chord=0.44), _wing(chord=0.66)
    v_small = score(spec, 2.0, 0.05, small)[0]
    v_big = score(spec, 2.0 * 0.66 / 0.44 * 0.95, 0.05, big)[0]  # nearly the same section Cl on its own chord
    # Half again the chord at 95% of the section Cl: 1.43 times the 2D downforce, less the 3D loss
    # of a lower aspect ratio (1.8 against 2.7 on a 1.2 m span): about 1.2 times in all.
    assert v_big > 1.15 * v_small
    cla, _ = car_contribution(-2.0, 0.05, 1.2, 0.44, 0.25)
    assert v_small == pytest.approx(cla)


def test_efficiency_is_the_whole_cars_with_a_base():
    from aeroengine.wing.optimise import CarScore, Spec, score

    on = CarScore(1.2, 0.25, 1.0, 0.44, base=(-0.2, 1.1, -0.1), axles=(0.9, 2.45))
    off = CarScore(1.2, 0.25, 1.0, 0.44, base=None, axles=None)
    w = _wing(chord=0.44)
    cla, cda, _ = on.wing(2.0, 0.05, w)
    assert score(Spec([_var()], objective="max_efficiency", car=on), 2.0, 0.05, w)[0] == pytest.approx((cla - 0.2) / (cda + 1.1))
    assert score(Spec([_var()], objective="max_efficiency", car=off), 2.0, 0.05, w)[0] == pytest.approx(cla / cda)


def test_balance_is_on_target_within_a_percent():
    from aeroengine.wing.optimise import CarScore, Spec, score

    car = CarScore(1.2, 0.25, 1.0, 0.44, base=(1.0, 1.1, 0.6), axles=(0.9, 2.45), rear_target=0.5)
    w = _wing(chord=0.44)  # its centre of pressure ahead of the front axle: it moves the balance forward
    value, ok = score(Spec([_var()], objective="balance", car=car), 2.0, 0.05, w)
    cla, _, xcp = car.wing(2.0, 0.05, w)
    share = (0.6 + cla * (xcp - 0.9) / (2.45 - 0.9)) / (1.0 + cla)
    assert ok == (abs(share - 0.5) <= 0.01)
    assert value <= cla
    with pytest.raises(Exception, match="balance"):
        Spec([_var()], objective="balance", car=CarScore(1.2, 0.25, 1.0, 0.44, None, None))


def test_a_check_that_separates_in_rans_does_not_hold(tmp_path):
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.02)], trials=20, seed=8,
                         solver="estimate")
    evaluate, _ = _fake()
    optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    calls = []

    def rans(wing, folder):
        calls.append(1)
        if len(calls) == 1:  # converged, but stalled: reversed flow over the main
            return {"cl": -1.8, "cd": 0.05, "converged": True, "separated": True, "separation": "Main separates in RANS"}
        if len(calls) == 2:  # converged and attached by skin friction, but its drag is many times the estimate's
            return {"cl": -1.8, "cd": 0.50, "converged": True, "separated": False, "separation": None}
        return {"cl": -1.5, "cd": 0.05, "converged": True, "separated": False, "separation": None}

    out = optimise.check(_starter(), spec, tmp_path / "s.db", "s", rans, 3, tmp_path / "w")
    first, second, third = out["checks"]
    assert first.get("value") is None and first["separated"] and "Main" in first["reason"]
    assert second.get("value") is None and second["separated"] and "drag" in second["reason"]
    assert third["value"] == pytest.approx(1.5) and not third["separated"]


def test_a_design_near_a_separation_line_scores_less_smoothly():
    """Within MARGIN degrees of a line the estimate draws, the load a goal sees
    falls off smoothly (nothing lost from MARGIN out, MARGIN_COST of it on the line)."""
    spec = optimise.Spec([Variable(1, "angle", 15, 45)])
    m = optimise.MARGIN
    assert optimise.score(spec, 2.0, 0.05, margin=None) == (2.0, True)  # RANS: no margin to keep
    assert optimise.score(spec, 2.0, 0.05, margin=m + 3)[0] == 2.0
    assert optimise.score(spec, 2.0, 0.05, margin=m)[0] == 2.0
    assert optimise.score(spec, 2.0, 0.05, margin=m - 1e-4)[0] == pytest.approx(2.0, abs=1e-6)  # no cliff
    assert optimise.score(spec, 2.0, 0.05, margin=0.0)[0] == pytest.approx(2.0 * (1 - optimise.MARGIN_COST))
    values = [optimise.score(spec, 2.0, 0.05, margin=x)[0] for x in np.linspace(-1, m + 1, 30)]
    assert all(b >= a for a, b in zip(values, values[1:]))
    # The same load lost for a goal that minimises: a lap with less downforce is slower.
    target = optimise.Spec([Variable(1, "angle", 15, 45)], objective="min_cd_cl_target", cl_target=2.0)
    assert optimise.score(target, 2.0, 0.05, margin=0.5)[0] > optimise.score(target, 2.0, 0.05)[0]


def test_the_margin_is_to_the_nearest_line():
    def el(deflection, angle, stall, past=None):
        return {"deflection": deflection, "past_main": deflection if past is None else past, "max_deflection": 25.0,
                "led": False, "effective_angle": angle, "stall_angle": stall}

    # Front element 5 past its stall (4 left to the lift limit), the flap 24 past it (1 left).
    row = {"elements": [el(None, 15.0, 10.0), el(24.0, 3.0, 12.0)]}
    assert optimise.separation_margin(row) == pytest.approx(1.0)
    row = {"elements": [el(None, 18.5, 10.0), el(10.0, 3.0, 12.0)]}  # 8.5 past stall: 0.5 left
    assert optimise.separation_margin(row) == pytest.approx(optimise.FRONT_LIFT_LIMIT - 8.5)
    # Three elements: each flap 15 past the one in front, the last 30 past the main. Past the main is only a
    # warning since estimate v4 (frontwing#2's study scored a Cl 3.0 wing infeasible for a 1.3 target on it).
    row = {"elements": [el(None, 0.0, 10.0), el(15.0, 0.0, 10.0), el(15.0, 3.0, 12.0, past=30.0)]}
    assert optimise.separation_margin(row) == pytest.approx(25.0 - 15.0)
    assert optimise.separation_margin({"elements": [el(None, 3.0, 12.0)]}) is None  # one element: no such line


def test_the_estimate_study_keeps_off_the_deflection_line(tmp_path):
    """The overnight problem by the estimate: lift rises right up to the
    25 degree deflection line, so without the margin every seed picked a flap
    within 0.1 degrees of it. With it the pick sits about MARGIN inside."""
    from aeroengine.wing.estimate import MAX_DEFLECTION, estimate

    def evaluate(wing, folder):
        els = [{"coords": e.placed().tolist(), "unit": e.unit.tolist(), "chord": e.chord, "angle": e.angle,
                "inverted": e.inverted} for e in wing.elements]
        return optimise.from_estimate(estimate(els, [0.0], 15.0)["rows"][0])

    spec = optimise.Spec([Variable(1, "angle", 15, 45)], trials=40, seed=1, solver="estimate")
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    best = out["trials"][out["best"]]
    left = MAX_DEFLECTION - (best["params"]["angle_1"] - 3.0)
    assert 1.0 < left < 3.0 and best["margin"] == pytest.approx(left, abs=1e-6)


def test_an_untrusted_estimate_fails_its_trial_with_the_reason():
    def el(confidence):
        return {"cl": -1.0, "cd": 0.02, "cm": -0.1, "deflection": None, "past_main": None, "max_deflection": 25.0,
                "led": False, "effective_angle": 3.0, "stall_angle": 12.0, "confidence": confidence,
                "trusted": confidence >= 0.8}

    row = {"cl": -2.0, "cd": 0.04, "separating": False, "why": None, "elements": [el(0.95), el(0.95)], "trusted": True}
    row["elements"][1].update(deflection=10.0, past_main=10.0)
    assert optimise.from_estimate(row)["converged"]
    row["elements"][0].update(confidence=0.72, trusted=False)
    row["trusted"] = False
    res = optimise.from_estimate(row)
    assert not res["converged"] and "Main" in res["reason"] and "0.72" in res["reason"] and "trust" in res["reason"]
    # Separating and untrusted: both reasons.
    row.update(separating=True, why="Flap 1 is turned 26.0° past the main: it separates")
    res = optimise.from_estimate(row)
    assert not res["converged"] and "separates" in res["reason"] and "0.72" in res["reason"]


def test_an_estimate_study_is_not_resumed_on_another_estimate(tmp_path, monkeypatch):
    """Values from two versions of the estimate do not compare: the study
    records its version, and a resume on another (or none recorded) is refused."""
    spec = optimise.Spec([Variable(1, "angle", 15, 40)], trials=3, seed=4, solver="estimate")
    evaluate, _ = _fake()
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    assert out["spec"]["estimate_version"] == optimise.ESTIMATE_VERSION
    spec.trials = 4
    assert optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")["complete"] == 4
    monkeypatch.setattr(optimise, "ESTIMATE_VERSION", optimise.ESTIMATE_VERSION + 1)
    spec.trials = 6
    with pytest.raises(EngineError, match="estimate version"):
        optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    # A study from before the estimate had versions.
    study = optuna.load_study(study_name="s", storage=f"sqlite:///{tmp_path / 's.db'}")
    old = dict(study.user_attrs["spec"])
    del old["estimate_version"]
    study.set_user_attr("spec", old)
    with pytest.raises(EngineError, match="older estimate"):
        optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "w")
    # A RANS study does not depend on the estimate.
    rans = optimise.Spec([Variable(1, "angle", 15, 40)], trials=2, seed=4)
    optimise.run(_starter(), rans, evaluate, tmp_path / "r.db", "r", tmp_path / "w")
    rans.trials = 3
    assert "estimate_version" not in optimise.run(_starter(), rans, evaluate, tmp_path / "r.db", "r", tmp_path / "w")["spec"]


def test_efficiency_without_endplates_counts_induced_drag():
    """With no endplate height the typed factor scales lift and drag alike, so
    ClA/CdA would be the section's 2D L/D: the efficiency goal adds the induced
    drag of a plain wing of that span, ClA^2 / (pi b^2)."""
    import math

    w = _starter()
    plain = optimise.CarScore(span=1.0, endplate=None, factor=1.0, ref_chord=None, base=None, axles=None)
    spec = optimise.Spec([Variable(1, "angle", 15, 45)], objective="max_efficiency", car=plain)
    n = plain.numbers(2.0, 0.04, w)
    assert n["cla_cda"] == pytest.approx(2.0 / 0.04)  # the shown numbers stay the app's
    value, _ = optimise.score(spec, 2.0, 0.04, w)
    assert value == pytest.approx(n["cla"] / (n["cda"] + n["cla"] ** 2 / math.pi))
    # Same 2D L/D, twice the load: it pays for it in induced drag.
    assert optimise.score(spec, 2.0, 0.04, w)[0] < optimise.score(spec, 1.0, 0.02, w)[0]
    # With endplates the lifting-line induced drag is already in CdA: nothing more.
    plated = optimise.CarScore(span=1.0, endplate=0.25, factor=1.0, ref_chord=None, base=None, axles=None)
    spec = optimise.Spec([Variable(1, "angle", 15, 45)], objective="max_efficiency", car=plated)
    n = plated.numbers(2.0, 0.04, w)
    assert optimise.score(spec, 2.0, 0.04, w)[0] == pytest.approx(n["cla_cda"])
    assert "2D" in optimise.OBJECTIVES["max_ld"]


def test_an_estimate_trial_as_on_the_car_scores_at_the_induced_angle(monkeypatch):
    # The study used to judge every trial at the 2D angle: a wing whose main stalls on the car
    # (frontwing#1, +10.7 deg there) scored as attached. With params.finite the estimate is read at the
    # induced angle and carries the induced drag; the car terms then take it as it is.
    import numpy as np

    from aeroengine.commands import wing as cmd

    def fake(elements, alphas, *a, **k):
        rows = []
        for x in alphas:
            cl = -0.08 * (12 - x)
            rows.append({"alpha": x, "cl": cl, "cd": 0.03, "why": None, "separating": x > 8, "trusted": True,
                         "elements": [{"cl": cl, "cm": 0.0, "confidence": 0.99, "trusted": True}]})
        return {"rows": rows}

    monkeypatch.setattr("aeroengine.wing.estimate.estimate", fake)
    p = {"alpha": 0.0, "speed": 20.0, "ref_chord": 1.0}
    flat = cmd._estimate_trial([{}], p, None, None)
    car = cmd._estimate_trial([{}], p, None, {"span": 2.0, "endplate": 0.0})
    assert flat["cl"] == pytest.approx(-0.96) and flat["converged"]
    assert car["alpha_effective"] == pytest.approx(5.06, abs=0.1) and car["cl"] == pytest.approx(-0.08 * (12 - car["alpha_effective"]))
    assert car["cd"] == pytest.approx(0.03 + car["cl"] ** 2 / (np.pi * 2.0))
    stalled = cmd._estimate_trial([{}], p, None, {"span": 0.5, "endplate": 0.0})  # AR 0.5: the flow turns past 8 deg
    assert not stalled["converged"]


def test_car_terms_take_a_run_as_on_the_car_as_it_is():
    # A trial run as on the car already holds the 3D lift and induced drag: AR/(AR+2) and the
    # induced drag must not go on top a second time.
    from aeroengine.commands import wing as cmd

    car = optimise.CarScore(span=1.0, endplate=0.25, factor=0.7, ref_chord=0.5, base=None, axles=None)
    spec = optimise.Spec([Variable(1, "angle", 15, 45)], car=car)
    cmd._three_d_already(spec)
    assert spec.car.endplate is None and spec.car.factor == 1.0
    cla, cda, _ = spec.car.wing(1.2, 0.09, type("W", (), {"elements": [type("E", (), {"chord": 0.5, "placed": lambda s: np.zeros((2, 2))})()]})())
    assert cla == pytest.approx(1.2 * 0.5) and cda == pytest.approx(0.09 * 0.5)



def test_a_study_where_every_wing_separates_still_steers(tmp_path):
    # frontwing#2 (13 Nov 2026): 21 of the first 22 trials broke the rules box, the rest separated in the
    # estimate; separated trials were told nothing, so the sampler only saw the invalid ones and drew the
    # same failing corner again and again. Told as halfway to invalid, they rank between.
    spec = optimise.Spec([Variable(1, "angle", 15, 45)], trials=6, seed=3)
    evaluate, _ = _fake()
    out = optimise.run(_starter(), spec, lambda w, f: {**evaluate(w, f), "converged": False, "reason": "separates"},
                       tmp_path / "s.db", "s", tmp_path / "w")
    study = optuna.load_study(study_name="s", storage=f"sqlite:///{tmp_path / 's.db'}")
    told = [t.value for t in study.trials if t.user_attrs.get("unsettled")]
    assert told and all(v == -optimise.INVALID / 2 for v in told) and out["best"] is None


def test_a_study_starts_from_the_drawn_wing_even_just_outside_a_bound(tmp_path):
    # frontwing#2 (13 Nov 2026): its Flap 1 gap was 0.01127 m against an upper bound of 0.011 (the app's range
    # rounds), so the study never started from the drawn wing, the one valid point it had. Brought inside.
    spec = optimise.Spec([Variable(1, "angle", 15, 40), Variable(1, "gap", 0.006, 0.0119)], trials=2, seed=1)
    evaluate, _ = _fake()
    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path / "work")
    assert out["trials"][0]["params"] == pytest.approx({"angle_1": 25.0, "gap_1": 0.0119}, abs=1e-6)


def test_least_drag_for_downforce_scores_cda():
    from aeroengine.wing.optimise import CarScore, Spec, score

    car = CarScore(1.2, 0.25, 1.0, 0.44, base=None, axles=None, cla_target=0.5)
    w = _wing(chord=0.44)
    cla, cda, _ = car.wing(2.0, 0.05, w)
    assert cla > 0.5
    spec = Spec([_var()], objective="min_cda_cla_target", car=car)
    assert spec.direction == "minimize"
    value, ok = score(spec, 2.0, 0.05, w)
    assert ok and value == pytest.approx(cda)


def test_least_drag_short_of_target_penalised():
    from aeroengine.wing.optimise import CarScore, Spec, score

    w = _wing(chord=0.44)
    cla, cda, _ = CarScore(1.2, 0.25, 1.0, 0.44, None, None).wing(2.0, 0.05, w)
    car = CarScore(1.2, 0.25, 1.0, 0.44, None, None, cla_target=cla / 0.9)
    value, ok = score(Spec([_var()], objective="min_cda_cla_target", car=car), 2.0, 0.05, w)
    assert not ok and value > cda


def test_least_drag_target_unreachable_has_no_best(tmp_path):
    from aeroengine.wing.optimise import CarScore, Spec

    car = CarScore(1.2, 0.25, 1.0, 0.44, None, None, cla_target=50.0)
    spec = Spec([Variable(1, "angle", 15.0, 45.0)], objective="min_cda_cla_target", car=car, trials=6,
                solver="estimate", seed=1)

    def evaluate(wing, folder):
        return {"cl": -2.0, "cd": 0.05, "converged": True, "reason": None}

    out = optimise.run(_starter(), spec, evaluate, tmp_path / "s.db", "s", tmp_path)
    assert out["best"] is None and all(not t["feasible"] for t in out["trials"] if t["state"] == "complete")


def test_least_drag_needs_target():
    from aeroengine.wing.optimise import CarScore, Spec

    with pytest.raises(EngineError, match="downforce target"):
        Spec([_var()], objective="min_cda_cla_target", car=CarScore(1.2, 0.25, 1.0, 0.44, None, None))


def _peaked(at=28.0, separate_above=None, fail=False, calls=None):
    """Downforce peaks at flap angle `at`; RANS-like rows, separating above `separate_above`."""

    def evaluate(wing, folder):
        a = wing.elements[1].angle
        if calls is not None:
            calls.append(a)
        if fail:
            raise EngineError("SU2 diverged")
        regions = []
        if separate_above is not None and a > separate_above:
            regions = [{"element": 1, "kind": "trailing-edge separation", "start": 0.4, "end": 1.0}]
        return {"cl": -(2.0 - 0.002 * (a - at) ** 2), "cd": 0.05, "converged": True, "reason": None,
                "regions": regions, "separated": bool(regions)}

    return evaluate


def _estimate_study(tmp_path, trials=25):
    spec = optimise.Spec([Variable(1, "angle", 15.0, 45.0)], objective="max_cl", trials=trials, solver="estimate", seed=3)
    optimise.run(_starter(), spec, _peaked(), tmp_path / "s.db", "s", tmp_path)
    return spec


def test_refine_bounds_shrink_around_best(tmp_path):
    spec = _estimate_study(tmp_path)
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(), tmp_path, minutes=0.0)
    best = out["estimate_best"]["params"]["angle_1"]
    v = out["spec"]["variables"][0]
    assert v["low"] <= best - 3.75 + 1e-9 or v["low"] == 15.0
    assert v["high"] >= best + 3.75 - 1e-9 or v["high"] == 45.0
    assert v["high"] - v["low"] >= 7.5 - 1e-9 and 15.0 <= v["low"] and v["high"] <= 45.0
    assert all(v["low"] <= s["params"]["angle_1"] <= v["high"] for s in out["seeds"])


def test_refine_seeds_are_run_first(tmp_path):
    spec = _estimate_study(tmp_path)
    calls: list = []
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(calls=calls), tmp_path, minutes=0.0,
                          seeds=3)
    assert len(calls) == len(out["seeds"]) == 3
    assert [round(c, 6) for c in calls] == [round(s["params"]["angle_1"], 6) for s in out["seeds"]]


def test_refine_skips_massive_separation(tmp_path):
    spec = _estimate_study(tmp_path)
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(separate_above=27.0), tmp_path,
                          minutes=0.05, seeds=3)
    assert out["winner"] is not None and out["winner"]["params"]["angle_1"] <= 27.0


def test_refine_all_failed_has_no_winner(tmp_path):
    spec = _estimate_study(tmp_path)
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(fail=True), tmp_path, minutes=0.0)
    assert out["winner"] is None


def test_refine_stops_on_time(tmp_path):
    spec = _estimate_study(tmp_path)
    calls: list = []
    optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(calls=calls), tmp_path, minutes=0.0, seeds=2)
    assert len(calls) == 2


def test_massive_separation_rule():
    te = {"element": 1, "kind": "trailing-edge separation", "end": 1.0}
    assert not optimise.massive({"regions": [{**te, "start": 0.84}]})
    assert optimise.massive({"regions": [{**te, "start": 0.6}]})
    assert optimise.massive({"regions": [{"element": 0, "kind": "leading-edge stall", "start": 0.0, "end": 0.2}]})
    assert not optimise.massive({"regions": [{"element": 0, "kind": "bubble", "start": 0.3, "end": 0.5}]})


def test_refine_seeds_start_clear_of_the_separation_line(tmp_path):
    # The estimate's own best sits on its separation line (margin 0); RANS starts from the best design
    # at least MARGIN degrees clear of it, and the window is centred there.
    spec = optimise.Spec([Variable(1, "angle", 15.0, 45.0)], objective="max_cl", trials=25, solver="estimate", seed=3)

    def estimate(wing, folder):
        a = wing.elements[1].angle
        return {"cl": -(1.0 + 0.03 * a), "cd": 0.05, "converged": True, "reason": None, "margin": 30.0 - a}

    optimise.run(_starter(), spec, estimate, tmp_path / "s.db", "s", tmp_path)
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(), tmp_path, minutes=0.0, seeds=3)
    first = out["seeds"][0]["params"]["angle_1"]
    assert first <= 28.0 + 1e-9  # margin >= 2
    angles = [x["params"]["angle_1"] for x in out["seeds"]]
    assert angles[1] <= 26.0 + 1e-9 and angles[2] <= 24.0 + 1e-9  # the ladder: 4 and 6 deg clear
    assert out["estimate_best"]["params"]["angle_1"] > first  # the edge pick is the estimate's best, run later
    v = out["spec"]["variables"][0]
    assert v["low"] <= first <= v["high"]


def test_refine_again_after_the_estimate_moved_starts_a_new_window(tmp_path):
    spec = _estimate_study(tmp_path, trials=10)
    optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(), tmp_path, minutes=0.0, seeds=2)
    more = optimise.Spec(spec.variables, objective="max_cl", trials=40, solver="estimate", seed=3)
    optimise.run(_starter(), more, _peaked(at=20.0), tmp_path / "s.db", "s", tmp_path)  # the estimate's best moves
    out = optimise.refine(_starter(), more, tmp_path / "s.db", "s", _peaked(), tmp_path, minutes=0.0, seeds=2)
    assert out["trials"]


def test_refine_keeps_what_rans_says_about_separation(tmp_path):
    spec = _estimate_study(tmp_path)

    def light(wing, folder):  # 20% trailing-edge separation: allowed, but said
        r = _peaked()(wing, folder)
        r.update(separated=True, separation="Flap 1 separates from 80% of its chord to the trailing edge (RANS).",
                 regions=[{"element": 1, "kind": "trailing-edge separation", "start": 0.8, "end": 1.0}])
        return r

    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", light, tmp_path, minutes=0.0, seeds=2)
    assert out["winner"]["separated"] is True and "80%" in out["winner"]["separation"]


def test_refine_resumed_runs_more_trials(tmp_path):
    spec = _estimate_study(tmp_path)
    calls: list = []
    optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(calls=calls), tmp_path, minutes=0.02, seeds=2)
    first = len(calls)
    optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(calls=calls), tmp_path, minutes=0.02, seeds=2)
    assert len(calls) > first


def test_refine_follows_a_rans_best_past_its_window(tmp_path):
    # The estimate peaks at 28 deg, RANS at 18: the first window (about 24-32) holds RANS's best on its
    # lower edge, so the window moves after it until the best sits inside one (problem G's case).
    spec = _estimate_study(tmp_path)
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(at=18.0), tmp_path, minutes=5.0,
                          seeds=2)
    assert out["winner"]["params"]["angle_1"] < 22.0
    assert len({t["number"] for t in out["trials"]}) == len(out["trials"])  # windows merged, numbers distinct
    assert any(t["number"] == out["best"] for t in out["trials"])


def test_refine_stays_when_the_best_is_inside_its_window(tmp_path):
    spec = _estimate_study(tmp_path)
    calls: list = []
    out = optimise.refine(_starter(), spec, tmp_path / "s.db", "s", _peaked(calls=calls), tmp_path, minutes=0.0,
                          seeds=2)
    assert len(out["windows"]) == 1
