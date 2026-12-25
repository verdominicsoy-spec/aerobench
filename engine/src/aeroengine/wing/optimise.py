"""Gap, overlap and angle optimisation of a multi-element wing with Optuna.

Each trial builds the wing from the design values (geometry.apply), checks
it (intersections, minimum gap, rules box), then runs it through RANS.
A wing that breaks a constraint is not run: the sampler is told it scored
far worse than anything real (so it learns to stay away, which it would not
from a failed trial), it is marked invalid, and it does not count towards
the trial total. Trials whose mesh fails, or whose run diverges or does not
converge, are recorded as failed with the reason; the study carries on. The study lives in an Optuna SQLite file, so it resumes where it
stopped; after every trial a JSON export of all trials is written beside it
for the app to read."""

from __future__ import annotations

import hashlib
import json
import shutil
import threading
import time
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Callable

import numpy as np
import optuna

from ..job import EngineError
from .estimate import FRONT_LIFT_LIMIT
from .estimate import VERSION as ESTIMATE_VERSION
from .geometry import Variable, Wing, apply, label

OBJECTIVES = {
    "max_cla": "Most downforce (ClA)",
    "max_efficiency": "Best efficiency (ClA/CdA)",
    "max_cla_cda_cap": "Most downforce under a drag limit",
    "min_cda_cla_target": "Least drag for a downforce",
    "balance": "Hit an aero balance",
    "max_cl": "Most downforce (lift, upright)",
    "max_ld": "Best L/D (2D section)",
    "max_cl_cd_cap": "Most downforce under a drag cap",
    "min_cd_cl_target": "Least drag for a downforce target",
    "min_lap_time": "Fastest lap",
}
# Constraint penalty: 10 % past a cap or short of a target costs 1 in Cl
# (or 10 % in Cd). The sampler steers away; feasible says which trials hold.
PENALTY = 10.0
INVALID = 1e6  # what a wing that breaks a constraint scores (negated when maximising)
SEPARATED_DRAG = 3.0  # a RANS check with more than this times the estimate's drag counts as separated
# The estimate's lift keeps rising right up to its separation lines, and those
# lines are where it is least sure (docs/validation/optimiser): every
# downforce study picked a wing on one, and RANS separated 3 of 6 such picks.
# So a design within MARGIN degrees of a line loses part of its load, smoothly:
# none from MARGIN out, MARGIN_COST of it on the line, more past it.
# (Changing them changes every estimate score: bump estimate.VERSION.)
MARGIN = 2.0
MARGIN_COST = 0.5
EDGE = 0.10  # refine: a RANS best this share of its window from an inner edge makes the window follow it
MAX_WINDOWS = 6
DISTINCT = 0.05  # of a variable's range: how far apart two checked designs must be in at least one
# A RANS trial counts as failed (like one that never settles) when an element stalls from its leading
# edge or its trailing-edge separation runs over this share of its chord. Less is ordinary on a loaded
# flap (problem A: 16 to 29% from a 23 deg flap, lift still rising) and RANS counts it in Cl and Cd.
MASSIVE_SHARE = 0.30


@dataclass
class LapScore:
    """For the fastest-lap objective: the Lap Sim's car with this wing in
    place of the one it replaces, around one track. A lap takes about 10 ms,
    so every trial gets its own lap rather than a linearised guess."""
    car: object  # lapsim.Car, the car as it is (with the wing being replaced)
    track: object  # lapsim.Track
    span: float  # m
    chord: float  # m, the wing's total chord (its reference)
    endplate: float | None  # m; None: use the typed 3D factor
    factor: float = 1.0
    replaced_cla: float = 0.0
    replaced_cda: float = 0.0
    start_speed: float = 0.0

    def lap_time(self, load: float, cd: float, chord: float | None = None) -> float:
        """chord: the trial's total chord (coefficients stay on self.chord, the reference)."""
        from dataclasses import replace as _replace

        from ..lapsim import simulate
        from .finite import car_contribution

        c = chord or self.chord
        cla, cda = car_contribution(-load * self.chord / c, cd * self.chord / c, self.span, c, self.endplate, self.factor)
        car = _replace(self.car, cla=max(self.car.cla - self.replaced_cla + cla, 0.0),
                       cda=max(self.car.cda - self.replaced_cda + cda, 0.0))
        return simulate(car, self.track, self.start_speed).lap_time


@dataclass
class CarScore:
    """The wing in car terms for the goals in ClA: span and 3D settings, and,
    with a base car, the base car with the other end's wing (ClA, CdA and the
    ClA on the rear axle) and the axles in the design frame (m downstream)."""
    span: float
    endplate: float | None
    factor: float
    ref_chord: float | None  # what the coefficients are on; None: the wing's own total chord
    base: tuple[float, float, float] | None
    axles: tuple[float, float] | None
    cda_cap: float | None = None
    rear_target: float | None = None
    cla_target: float | None = None  # min_cda_cla_target: the downforce (ClA, m2; the car's with a base) to reach

    def wing(self, load: float, cd: float, wing: Wing) -> tuple[float, float, float]:
        """ClA and CdA of this wing on its own total chord, and its centre of pressure
        (the quarter chord behind its most upstream point, m in the design frame)."""
        from .finite import car_contribution

        c = sum(e.chord for e in wing.elements)
        ref = self.ref_chord or c
        cla, cda = car_contribution(-load * ref / c, cd * ref / c, self.span, c, self.endplate, self.factor)
        front = min(float(e.placed()[:, 0].min()) for e in wing.elements)
        return cla, cda, front + c / 4

    def numbers(self, load: float, cd: float, wing: Wing) -> dict:
        """What a trial shows: the wing's, and the car's with a base."""
        cla, cda, xcp = self.wing(load, cd, wing)
        out = {"cla": cla, "cda": cda, "cla_cda": cla / cda if cda > 0 else None}
        if self.base is not None:
            total, drag = self.base[0] + cla, self.base[1] + cda
            out.update(car_cla=total, car_cda=drag)
            if self.axles is not None and abs(total) > 1e-9:
                xf, xr = self.axles
                out["rear_share"] = (self.base[2] + cla * (xcp - xf) / (xr - xf)) / total
        return out


@dataclass
class Spec:
    variables: list[Variable]
    objective: str = "max_cl"
    cd_cap: float | None = None
    cl_target: float | None = None
    sampler: str = "tpe"  # or "cmaes"
    trials: int = 40  # in total, counting trials from earlier sessions of the study
    parallel: int = 1
    seed: int | None = None
    solver: str = "rans"  # what each trial is: "rans" (SU2) or "estimate" (panel method and NeuralFoil)
    lap: LapScore | None = None  # for min_lap_time
    # Unit coordinates of every section a section variable can choose, by key.
    sections: dict[str, np.ndarray] | None = None
    car: CarScore | None = None  # for the goals in car terms

    def __post_init__(self) -> None:
        if self.objective not in OBJECTIVES:
            raise EngineError(f"unknown objective '{self.objective}'", f"one of {', '.join(OBJECTIVES)}")
        if self.objective == "max_cl_cd_cap" and not (self.cd_cap and self.cd_cap > 0):
            raise EngineError("the drag cap objective needs a Cd cap above zero")
        if self.objective == "min_cd_cl_target" and not (self.cl_target and self.cl_target > 0):
            raise EngineError("the downforce target objective needs a target Cl above zero")
        if self.objective in ("max_cla", "max_efficiency", "max_cla_cda_cap", "balance", "min_cda_cla_target") \
                and self.car is None:
            raise EngineError(f"the {self.objective} goal needs the wing's span and 3D settings")
        if self.objective == "min_cda_cla_target" and not (self.car and self.car.cla_target and self.car.cla_target > 0):
            raise EngineError("the least-drag goal needs a downforce target (ClA) above zero")
        if self.objective == "max_cla_cda_cap" and not (self.car and self.car.cda_cap and self.car.cda_cap > 0):
            raise EngineError("the drag limit goal needs a CdA limit above zero")
        if self.objective == "balance" and not (self.car and self.car.base and self.car.axles
                                                and self.car.rear_target is not None):
            raise EngineError("the balance goal needs a base car (with its axles) and a rear share to aim for")
        if self.objective == "min_lap_time" and self.lap is None:
            raise EngineError("the fastest-lap objective needs a car and a track")
        if self.solver not in ("rans", "estimate"):
            raise EngineError("solver must be rans or estimate")
        if self.sampler not in ("tpe", "cmaes"):
            raise EngineError("sampler must be tpe or cmaes")
        if not self.variables:
            raise EngineError("tick at least one design variable")
        for v in self.variables:
            if v.kind not in ("angle", "gap", "overlap", "chord", "airfoil", "camber", "thickness", "height", "x",
                              "xfrac", "yfrac"):
                raise EngineError(f"unknown design variable '{v.kind}'")
            if v.kind == "airfoil":
                if len(v.choices) < 2:
                    raise EngineError(f"{v.name}: a section variable needs two or more sections to choose from")
                missing = [k for k in v.choices if not self.sections or k not in self.sections]
                if missing:
                    raise EngineError(f"{v.name}: no coordinates for {', '.join(missing[:3])}")
                v.low, v.high = 0.0, float(len(v.choices) - 1)
            if v.kind == "chord" and v.low <= 0:
                raise EngineError(f"{v.name}: a chord must stay above zero")
            if v.kind == "thickness" and v.low <= 0:
                raise EngineError(f"{v.name}: the thickness scale must stay above zero")
            if v.kind == "height" and v.low <= 0:
                raise EngineError(f"{v.name}: the ride height must stay above the ground")
            if not v.high > v.low:
                raise EngineError(f"{v.name}: the upper bound must be above the lower")
            if v.kind == "gap" and v.low < 0:
                raise EngineError(f"{v.name}: a gap cannot be negative")

    @property
    def direction(self) -> str:
        return "minimize" if self.objective in ("min_cd_cl_target", "min_cda_cla_target", "min_lap_time") else "maximize"


def score(spec: Spec, load: float, cd: float, wing: Wing | None = None,
          margin: float | None = None) -> tuple[float, bool]:
    """The value the sampler sees and whether the trial meets the constraint.
    load is Cl in the working direction: downforce for an inverted wing. The
    goals in car terms need the trial's wing (its chord and place). margin:
    the estimate's degrees to its nearest separation line (separation_margin;
    None for RANS), which costs load within MARGIN of the line."""
    if margin is not None and margin < MARGIN:
        load -= abs(load) * MARGIN_COST * ((MARGIN - margin) / MARGIN) ** 2
    if spec.objective in ("max_cla", "max_efficiency", "max_cla_cda_cap", "balance", "min_cda_cla_target"):
        if wing is None:
            raise EngineError(f"the {spec.objective} goal scores a wing, not bare coefficients")
        car = spec.car
        n = car.numbers(load, cd, wing)  # type: ignore[union-attr]
        cla = n["cla"]
        if spec.objective == "max_cla":
            return cla, True
        if spec.objective == "max_efficiency":
            total, drag = n.get("car_cla", cla), n.get("car_cda", n["cda"])
            if car.endplate is None:  # type: ignore[union-attr]
                # The typed factor scales lift and drag alike, which leaves the 2D L/D:
                # add a plain wing's induced drag, CL^2 / (pi AR) on span x chord = ClA^2 / (pi b^2).
                drag += cla**2 / (np.pi * car.span**2)  # type: ignore[union-attr]
            return total / max(drag, 1e-9), True
        if spec.objective == "min_cda_cla_target":
            drag = n.get("car_cda", n["cda"])
            short = max(0.0, 1 - n.get("car_cla", cla) / car.cla_target)  # type: ignore[union-attr,operator]
            return drag + PENALTY * short * abs(drag), short == 0
        if spec.objective == "max_cla_cda_cap":
            over = max(0.0, n.get("car_cda", n["cda"]) / car.cda_cap - 1)  # type: ignore[union-attr,operator]
            return cla - PENALTY * over, over == 0
        share = n.get("rear_share")
        off = 1.0 if share is None else max(0.0, abs(share - car.rear_target) - 0.01)  # type: ignore[union-attr,operator]
        return cla - PENALTY * off, off == 0
    if spec.objective == "max_cl":
        return load, True
    if spec.objective == "max_ld":
        return load / max(cd, 1e-9), True
    if spec.objective == "min_lap_time":
        chord = sum(e.chord for e in wing.elements) if wing is not None else None
        return spec.lap.lap_time(load, cd, chord), True  # type: ignore[union-attr]
    if spec.objective == "max_cl_cd_cap":
        over = max(0.0, cd / spec.cd_cap - 1)  # type: ignore[operator]
        return load - PENALTY * over, over == 0
    short = max(0.0, 1 - load / spec.cl_target)  # type: ignore[operator]
    return cd * (1 + PENALTY * short), short == 0


def separation_margin(row: dict) -> float | None:
    """Degrees an estimate row has left before the nearest separation line the
    estimate draws: a flap turned its max_deflection past the element in front,
    a front element FRONT_LIFT_LIMIT past its stall angle (its
    lift stops growing there; it separates a few degrees on). A slat and the
    main behind it have no line in degrees (their stall is a pressure rule).
    Negative past a line; None for a single element (its stall check keeps its
    own margin)."""
    els = row["elements"]
    if len(els) < 2:
        return None
    left = [e["max_deflection"] - e["deflection"] for e in els if e["deflection"] is not None]  # past the main: a warning only
    left += [FRONT_LIFT_LIMIT - (e["effective_angle"] - e["stall_angle"]) for e in els[:-1] if not e["led"]]
    return float(min(left)) if left else None


def from_estimate(row: dict) -> dict:
    """What a study trial takes from one estimate row. A separating wing is
    treated like a RANS run that never settles: failed, and the sampler steers
    away. So is one NeuralFoil does not trust: such answers won studies and
    RANS then separated them (docs/validation/optimiser)."""
    why = [row["why"]] if row["why"] else []
    why += [f"the estimate is not trusted here: NeuralFoil's confidence on {label(i)} is {e['confidence']:.2f}"
            for i, e in enumerate(row["elements"]) if not e["trusted"]]
    return {"cl": row["cl"], "cd": row["cd"], "cm": sum(e["cm"] for e in row["elements"]),
            "converged": not row["separating"] and row["trusted"], "reason": "; ".join(why) or None,
            "warnings": row.get("warnings") or [],
            "elements": [{"cl": e["cl"]} for e in row["elements"]], "margin": separation_margin(row)}


def resolve(spec: Spec, values: dict) -> tuple[dict[str, float], dict[int, np.ndarray], dict[int, str]]:
    """A trial's values split into the numbers apply() takes, the sections
    its section variables chose (unit coordinates by element) and their keys."""
    numbers, units, keys = {}, {}, {}
    for v in spec.variables:
        if v.name not in values:
            continue
        if v.kind == "airfoil":
            key = v.choices[int(round(values[v.name]))]
            units[v.element], keys[v.element] = spec.sections[key], key  # type: ignore[index]
        else:
            numbers[v.name] = float(values[v.name])
    return numbers, units, keys


def _sampler(spec: Spec, done: int = 0) -> optuna.samplers.BaseSampler:
    # A resumed study must not replay the proposals of the session before:
    # with a fixed seed it would, so the seed moves on by the trials so far.
    seed = None if spec.seed is None else spec.seed + done
    if spec.sampler == "cmaes":
        # CMA-ES needs two or more variables; with one it samples at random.
        return optuna.samplers.CmaEsSampler(seed=seed, warn_independent_sampling=False)
    return optuna.samplers.TPESampler(seed=seed, constant_liar=spec.parallel > 1, n_startup_trials=8)


Evaluate = Callable[[Wing, Path], dict]


def run(base: Wing, spec: Spec, evaluate: Evaluate, storage: Path, name: str, workroot: Path,
        progress: Callable[[float, str], None] = lambda p, m: None, log: Callable[..., None] = lambda *a, **k: None,
        keep_runs: bool = False, info: dict | None = None, seeds: list[dict] | None = None,
        deadline: float | None = None) -> dict:
    """Runs (or resumes) the study until it holds spec.trials finished trials.
    seeds: the first trials of a new study (variable values), instead of the wing as drawn.
    deadline: no new trial starts after this time (time.time()), except queued ones.
    evaluate(wing, folder) returns at least cl, cd, converged and reason, or
    raises EngineError; one call per trial, up to spec.parallel at once."""
    optuna.logging.set_verbosity(optuna.logging.WARNING)
    storage.parent.mkdir(parents=True, exist_ok=True)
    rdb = optuna.storages.RDBStorage(f"sqlite:///{storage}", engine_kwargs={"connect_args": {"timeout": 60}})
    study = optuna.create_study(study_name=name, storage=rdb, direction=spec.direction, sampler=_sampler(spec),
                                load_if_exists=True)
    if study.trials:
        study.sampler = _sampler(spec, len(study.trials))
    old = study.user_attrs.get("spec")
    now = _spec_dict(spec)
    if old and (old["variables"] != now["variables"] or old["objective"] != now["objective"]
                or old.get("solver", "rans") != now["solver"]):
        raise EngineError(f"study '{name}' was started with other design variables, another objective or another solver",
                          "start a new study for a different set-up")
    if old and now["solver"] == "estimate" and old.get("estimate_version") != ESTIMATE_VERSION:
        was = old.get("estimate_version")
        raise EngineError(f"study '{name}' was scored by {'an older estimate' if was is None else f'estimate version {was}'}"
                          f"; this engine's is estimate version {ESTIMATE_VERSION}",
                          "start a new study (another name): values from two versions of the estimate do not compare")
    study.set_user_attr("spec", now)
    if info:
        study.set_user_attr("info", info)
    # Shape trials store only camber and thickness relative to the sections the
    # study started from, so those go with the study (once: a resume keeps them).
    if any(v.kind in ("camber", "thickness") for v in spec.variables) and "base_sections" not in study.user_attrs:
        study.set_user_attr("base_sections", [np.round(e.unit, 6).tolist() for e in base.elements])
    inverted = base.elements[0].inverted
    # A section is a choice, not a number on a scale: categorical, by index.
    dists = {v.name: optuna.distributions.CategoricalDistribution(list(range(len(v.choices)))) if v.kind == "airfoil"
             else optuna.distributions.FloatDistribution(v.low, v.high) for v in spec.variables}

    # Trials an earlier session left running were cut off: mark them, and
    # queue the same values again. They do not count towards the total.
    for t in study.get_trials(deepcopy=False, states=(optuna.trial.TrialState.RUNNING,)):
        rdb.set_trial_user_attr(t._trial_id, "reason", "interrupted")
        rdb.set_trial_state_values(t._trial_id, optuna.trial.TrialState.FAIL)
        if set(t.params) == set(dists):
            study.enqueue_trial(t.params)
    if not study.trials and seeds:
        for q in seeds:
            study.enqueue_trial(q)
    elif not study.trials:
        # Start from the wing as drawn, brought inside the bounds where it lies just outside one
        # (frontwing#2: a gap 0.01127 against 0.011 lost the study its one valid point).
        start = _current(base, spec.variables)
        study.enqueue_trial({v.name: start[v.name] if v.kind == "airfoil" else float(np.clip(start[v.name], v.low, v.high))
                             for v in spec.variables})

    lock = threading.Lock()
    stop = threading.Event()
    export = storage.with_suffix(".json")

    def counts() -> tuple[int, int]:
        """Trials that count towards the total (run, or failed trying), and invalid wings."""
        run_, invalid = 0, 0
        for t in study.get_trials(deepcopy=False):
            if t.user_attrs.get("invalid"):
                invalid += 1
            elif t.state.is_finished() and t.user_attrs.get("reason") != "interrupted":
                run_ += 1
        return run_, invalid

    def finished() -> int:
        return counts()[0]

    def may_start() -> bool:
        """Before the deadline, or a queued trial (a seed, an interrupted one) still waits."""
        return deadline is None or time.time() < deadline or bool(
            study.get_trials(deepcopy=False, states=(optuna.trial.TrialState.WAITING,)))

    give_up = max(50, 5 * spec.trials)  # invalid wings in one session before deciding the bounds hold none

    def one() -> None:
        with lock:
            if stop.is_set() or not may_start() or finished() + len(study.get_trials(
                    deepcopy=False, states=(optuna.trial.TrialState.RUNNING,))) >= spec.trials:
                return
            trial = study.ask(dists)
            values = dict(trial.params)
        folder = workroot / f"trial_{trial.number:04d}"
        t0 = time.time()
        attrs: dict = {}
        state, value = optuna.trial.TrialState.FAIL, None
        try:
            numbers, units, keys = resolve(spec, values)
            wing = apply(base, numbers, units)
            if keys:
                attrs["airfoils"] = {str(i): k for i, k in keys.items()}
            attrs["chords"] = [e.chord for e in wing.elements]
            attrs["placement"] = [{"angle": e.angle, "leading_edge": e.leading_edge.tolist()} for e in wing.elements]
            attrs["gaps"] = [wing.gap(i) for i in range(1, len(wing.elements))]
            attrs["overlaps"] = [wing.overlap(i) for i in range(1, len(wing.elements))]
            problems = wing.issues()
            if problems:
                attrs.update(reason="; ".join(problems), invalid=True, feasible=False)
                state, value = optuna.trial.TrialState.COMPLETE, -INVALID if spec.direction == "maximize" else INVALID
            else:
                folder.mkdir(parents=True, exist_ok=True)
                res = evaluate(wing, folder)
                load = -res["cl"] if inverted else res["cl"]
                attrs.update(cl=res["cl"], cd=res["cd"], cm=res.get("cm"), load=load,
                             element_cl=[e.get("cl") for e in res.get("elements", [])],
                             converged=bool(res["converged"]), iterations=res.get("iterations"), margin=res.get("margin"),
                             cells=(res.get("mesh") or {}).get("cells"))
                if res.get("scheme", "jst") != "jst":
                    # Its drag is on another scheme's footing: not comparable with the rest.
                    attrs["reason"] = "ran only on the upwind fallback scheme, whose drag is not comparable"
                elif res["converged"] and spec.solver == "rans" and massive(res):
                    attrs.update(reason=f"separated in RANS: {res.get('separation') or 'massive separation'}",
                                 unsettled=True, separated=True)
                elif res["converged"]:
                    value, feasible = score(spec, load, res["cd"], wing, res.get("margin"))
                    attrs["feasible"] = feasible
                    if spec.solver == "rans":  # what RANS says about separation short of massive, kept to show
                        attrs.update(separated=bool(res.get("separated")), separation=res.get("separation"))
                    if spec.car is not None:
                        attrs.update(spec.car.numbers(load, res["cd"], wing))
                    state = optuna.trial.TrialState.COMPLETE
                else:
                    attrs.update(reason=f"not converged: {res.get('reason')}", unsettled=True)
        except EngineError as exc:
            attrs["reason"] = exc.msg + (f": {exc.detail.splitlines()[-1]}" if exc.detail else "")
        except Exception as exc:  # noqa: BLE001 - one bad trial must not end an overnight study
            attrs["reason"] = f"{type(exc).__name__}: {exc}"
        finally:
            if not keep_runs:
                shutil.rmtree(folder, ignore_errors=True)
        attrs["seconds"] = round(time.time() - t0, 1)
        if stop.is_set() and state is optuna.trial.TrialState.FAIL and not attrs.get("invalid"):
            return  # cut off by a cancel: left running, re-queued when the study resumes
        with lock:
            if attrs.get("unsettled"):
                # A run that never settles is nearly always separated flow: a
                # poor wing. It is told to the sampler as half the spread of the
                # real results below the worst (halfway to invalid until there are
                # two); shown as failed, never as a result.
                real = [t.value for t in study.get_trials(deepcopy=False, states=(optuna.trial.TrialState.COMPLETE,))
                        if not t.user_attrs.get("invalid") and not t.user_attrs.get("unsettled")]
                state = optuna.trial.TrialState.COMPLETE
                if len(real) >= 2:
                    worst, best = (min(real), max(real)) if spec.direction == "maximize" else (max(real), min(real))
                    value = worst - 0.5 * (best - worst)
                else:
                    # Halfway to a wing that breaks a constraint: told nothing, a sampler that has seen
                    # only invalid wings draws the same failing corner again (frontwing#2, 13 Nov 2026).
                    value = -INVALID / 2 if spec.direction == "maximize" else INVALID / 2
            for k, v in attrs.items():
                trial.set_user_attr(k, v)
            study.tell(trial, value, state=state)
            done = finished()
            _export(study, spec, export)
        if attrs.get("invalid"):
            return  # no log line or progress for a wing that was never run
        ok = value is not None and not attrs.get("unsettled")
        what = f"{value:.4g}" if ok else f"failed ({attrs.get('reason', '')})"
        log(f"trial {trial.number}: {what}", level="info" if ok else "warning")
        progress(100 * done / spec.trials, f"{done} of {spec.trials} trials")

    invalid_before = counts()[1]
    _export(study, spec, export)
    progress(100 * finished() / spec.trials, f"{finished()} of {spec.trials} trials")
    pool = ThreadPoolExecutor(max_workers=spec.parallel)
    running: set = set()
    try:
        while True:
            while len(running) < spec.parallel and finished() + len(running) < spec.trials and may_start():
                running.add(pool.submit(one))
            if not running:
                break
            done, running = wait(running, timeout=1.0, return_when=FIRST_COMPLETED)
            for f in done:
                f.result()
            if counts()[1] - invalid_before >= give_up:
                raise EngineError(f"{give_up} wings broke a constraint before {spec.trials} could be run",
                                  "the bounds hold almost no valid wing: check the minimum gap, the rules box "
                                  "and the gap and overlap ranges")
    except BaseException:
        # Cancelled (or a storage error): stop the solvers still running so
        # their threads return now (their trials are re-run on resume).
        stop.set()
        if running:
            _stop_children()
        raise
    finally:
        stop.set()
        pool.shutdown(wait=True, cancel_futures=True)
    _export(study, spec, export)
    return summary(study, spec)


def _stop_children() -> None:
    """Ends the solvers this engine started (they share its process group).
    The engine itself ignores SIGTERM by now: the cancel handler set that."""
    import os
    import signal

    if signal.getsignal(signal.SIGTERM) is not signal.SIG_IGN:
        return  # not the engine's cancel path (a test, a storage error): leave the group alone
    try:
        os.killpg(os.getpgid(0), signal.SIGTERM)
    except OSError:
        pass


def _current(base: Wing, variables: list[Variable]) -> dict[str, float]:
    out = {}
    for v in variables:
        if v.kind == "angle":
            out[v.name] = base.elements[v.element].angle
        elif v.kind == "gap":
            out[v.name] = base.gap(v.element)
        elif v.kind == "overlap":
            out[v.name] = base.overlap(v.element)
        elif v.kind == "height":
            out[v.name] = base.ride_height if base.ride_height is not None else v.low
        elif v.kind == "chord":
            out[v.name] = base.elements[v.element].chord
        elif v.kind == "airfoil":
            out[v.name] = 0  # the element's own section is the first choice
        elif v.kind in ("x", "xfrac", "yfrac"):  # where the wing sits in the design frame
            pts = np.vstack([e.placed() for e in base.elements])
            lo, size = pts.min(axis=0), np.ptp(pts, axis=0)
            if v.kind == "x" or base.rules_box is None:
                out[v.name] = float(lo[0]) if v.kind == "x" else 0.0
            else:
                x0, y0, x1, y1 = base.rules_box
                k = 0 if v.kind == "xfrac" else 1
                room = (x1 - x0, y1 - y0)[k] - size[k] - 2e-7
                out[v.name] = float(np.clip((lo[k] - (x0, y0)[k] - 1e-7) / room, 0.0, 1.0)) if room > 0 else 0.0
        else:  # the drawn shape: no camber added, thickness as it is
            out[v.name] = 0.0 if v.kind == "camber" else 1.0
    return out


def _spec_dict(spec: Spec) -> dict:
    return {"variables": [{"element": v.element, "kind": v.kind, "low": v.low, "high": v.high,
                           **({"choices": list(v.choices)} if v.choices else {})} for v in spec.variables],
            "objective": spec.objective, "cd_cap": spec.cd_cap, "cl_target": spec.cl_target, "sampler": spec.sampler,
            "solver": spec.solver, **({"estimate_version": ESTIMATE_VERSION} if spec.solver == "estimate" else {})}


def summary(study: optuna.Study, spec: Spec) -> dict:
    trials = []
    for t in study.get_trials(deepcopy=False):
        a = t.user_attrs
        state = "invalid" if a.get("invalid") else "fail" if a.get("unsettled") else t.state.name.lower()
        trials.append({"number": t.number, "state": state, "value": t.value if state == "complete" else None,
                       "params": t.params,
                       **{k: a.get(k) for k in ("cl", "cd", "cm", "load", "element_cl", "feasible", "converged",
                                                "reason", "placement", "gaps", "overlaps", "chords", "airfoils",
                                                "seconds", "iterations", "cells", "cla", "cda", "cla_cda",
                                                "car_cla", "car_cda", "rear_share", "ride_height", "x", "margin",
                                                "separated", "separation")}})
    good = [t for t in trials if t["state"] == "complete" and t["feasible"]]
    best = None
    if good:
        pick = min if spec.direction == "minimize" else max
        best = pick(good, key=lambda t: t["value"])["number"]
    return {"study": study.study_name, "objective": spec.objective, "objective_name": OBJECTIVES[spec.objective],
            "direction": spec.direction, "spec": _spec_dict(spec), "info": study.user_attrs.get("info"),
            "trials": trials, "best": best, "complete": sum(t["state"] == "complete" for t in trials),
            "failed": sum(t["state"] == "fail" for t in trials),
            "invalid": sum(t["state"] == "invalid" for t in trials), "target": spec.trials,
            "solver": spec.solver, "checks": study.user_attrs.get("checks", []),
            "anchor": study.user_attrs.get("anchor"),
            "base_sections": study.user_attrs.get("base_sections")}


def check(base: Wing, spec: Spec, storage: Path, name: str, evaluate: Evaluate, count: int, workroot: Path,
          progress: Callable[[float, str], None] = lambda p, m: None, log: Callable[..., None] = lambda *a, **k: None,
          scale: tuple[float, float] = (1.0, 1.0), until_pass: bool = False) -> dict:
    """Runs the best `count` designs of a study again with `evaluate` (RANS
    after a quick-estimate study) and records what it says beside them, so
    the ranking can be checked where the estimate is least sure. `scale`
    multiplies each trial's lift and drag before ranking: the estimate's
    calibration against a RANS run of the same wing family. until_pass:
    stop at the first design RANS confirms (the next is only a fallback)."""
    optuna.logging.set_verbosity(optuna.logging.WARNING)
    rdb = optuna.storages.RDBStorage(f"sqlite:///{storage}", engine_kwargs={"connect_args": {"timeout": 60}})
    study = optuna.load_study(study_name=name, storage=rdb)
    inverted = base.elements[0].inverted
    s = summary(study, spec)
    good = [t for t in s["trials"] if t["state"] == "complete" and t["feasible"]]

    def ranked(t: dict) -> float:
        if scale == (1.0, 1.0) or t.get("load") is None or t.get("cd") is None:
            return t["value"]
        wing = apply(base, *resolve(spec, t["params"])[:2]) if spec.car is not None else None
        return score(spec, t["load"] * scale[0], t["cd"] * scale[1], wing, t.get("margin"))[0]

    good.sort(key=ranked, reverse=spec.direction == "maximize")
    # Distinct designs only: each pick differs from every earlier one by at
    # least DISTINCT of some variable's range. The top of a converged study is
    # one design many times over (two picks a hundredth of a degree apart
    # cost two RANS runs and say the same thing).
    spans = {v.name: v.high - v.low for v in spec.variables}

    def apart(a: dict, b: dict) -> bool:
        return any(abs(a["params"][k] - b["params"].get(k, a["params"][k])) >= DISTINCT * spans.get(k, 0.0)
                   for k in a["params"] if spans.get(k))

    picked: list[dict] = []
    for t in good:
        if all(apart(t, p) for p in picked):
            picked.append(t)
        if len(picked) == count:
            break
    done = {c["number"]: c for c in study.user_attrs.get("checks", [])}
    for k, t in enumerate(picked):
        if until_pass and any(done.get(p["number"], {}).get("value") is not None for p in picked[:k]):
            break  # one design held in RANS: that is the answer
        progress(100 * k / max(len(picked), 1), f"checking trial {t['number']} ({k + 1} of {len(picked)})")
        if t["number"] in done:
            continue
        folder = workroot / f"check_{t['number']:04d}"
        folder.mkdir(parents=True, exist_ok=True)
        rec: dict = {"number": t["number"], "estimate_value": t["value"]}
        try:
            wing = apply(base, *resolve(spec, t["params"])[:2])
            res = evaluate(wing, folder)
            load = -res["cl"] if inverted else res["cl"]
            rec.update(cl=res["cl"], cd=res["cd"], load=load, converged=bool(res["converged"]), reason=res.get("reason"))
            # Converged is not attached: a stalled wing can settle. Skin friction says so,
            # or a drag many times the estimate's (the stalled study wing: 0.52 against 0.09).
            est_cd = t.get("cd")
            if res.get("separated"):
                rec.update(separated=True, reason=res.get("separation") or "separates in RANS")
            elif est_cd and res["cd"] > SEPARATED_DRAG * est_cd:
                rec.update(separated=True, reason=f"its drag in RANS is {res['cd'] / est_cd:.1f} times the estimate's: "
                                                  "separated flow")
            else:
                rec["separated"] = False
            if res["converged"] and res.get("scheme", "jst") == "jst" and not rec["separated"]:
                rec["value"], rec["feasible"] = score(spec, load, res["cd"], wing)
                if spec.car is not None:
                    rec.update(spec.car.numbers(load, res["cd"], wing))
        except EngineError as exc:
            rec.update(converged=False, reason=exc.msg)
        finally:
            shutil.rmtree(folder, ignore_errors=True)
        done[t["number"]] = rec
        study.set_user_attr("checks", list(done.values()))
        _export(study, spec, storage.with_suffix(".json"))
        what = f"{rec['value']:.4g}" if rec.get("value") is not None else f"failed ({rec.get('reason')})"
        log(f"check of trial {t['number']}: estimate {t['value']:.4g}, RANS {what}")
    _export(study, spec, storage.with_suffix(".json"))
    return summary(study, spec)


def massive(res: dict) -> bool:
    """A RANS answer with an element stalled from its leading edge, or separated
    from its trailing edge over MASSIVE_SHARE of its chord (rans.regions)."""
    return any(r.get("kind") == "leading-edge stall"
               or (r.get("kind") == "trailing-edge separation" and 1.0 - float(r.get("start", 1.0)) > MASSIVE_SHARE)
               for r in res.get("regions") or [])


def distinct_best(trials: list[dict], spec: Spec, count: int) -> list[dict]:
    """The best `count` complete, feasible trials, each differing from every
    better one by at least DISTINCT of some variable's range."""
    good = sorted((t for t in trials if t["state"] == "complete" and t["feasible"]), key=lambda t: t["value"],
                  reverse=spec.direction == "maximize")
    spans = {v.name: v.high - v.low for v in spec.variables}
    picked: list[dict] = []
    for t in good:
        if all(any(abs(t["params"][k] - p["params"].get(k, t["params"][k])) >= DISTINCT * spans.get(k, 0.0)
                   for k in t["params"] if spans.get(k)) for p in picked):
            picked.append(t)
        if len(picked) == count:
            break
    return picked


def refine(base: Wing, spec: Spec, storage: Path, name: str, evaluate: Evaluate, workroot: Path, minutes: float,
           seeds: int = 3, shrink: float = 0.25, progress: Callable[[float, str], None] = lambda p, m: None,
           log: Callable[..., None] = lambda *a, **k: None) -> dict:
    """RANS decides: a RANS study (`name`-rans-<window>, same storage) around the
    estimate study `name`'s best. Each number variable's range shrinks to
    `shrink` of its span, centred on the estimate's best (moved, not cut,
    where it meets a bound); sections keep every choice. The estimate's
    `seeds` best distinct designs run first, then the sampler until
    `minutes` have passed. A RANS trial counts only converged and without
    massive separation. Returns the RANS study's summary with the winner
    (its best trial, or None), the estimate's best and the seeds."""
    optuna.logging.set_verbosity(optuna.logging.WARNING)
    rdb = optuna.storages.RDBStorage(f"sqlite:///{storage}", engine_kwargs={"connect_args": {"timeout": 60}})
    est = summary(optuna.load_study(study_name=name, storage=rdb), spec)
    top = distinct_best(est["trials"], spec, seeds)
    if not top:
        return {"trials": [], "best": None, "winner": None, "estimate_best": None, "seeds": [],
                "spec": _spec_dict(spec)}
    # The estimate's best sits on its separation line, where RANS most often stalls
    # (docs/validation/optimiser): RANS starts from the best designs MARGIN degrees
    # clear of it, centred there, and runs the estimate's own best after them.
    # A ladder of seeds: the best design MARGIN, 2 MARGIN and 3 MARGIN degrees clear (where the estimate
    # has margins), so RANS has a conservative design to stand on when the estimate's region is wrong
    # (a two-element design in the box: its best three, 3 deg clear, did not settle in RANS).
    ladder = [MARGIN * (k + 1) for k in range(seeds)]
    if all(t.get("margin") is None for t in est["trials"]):
        picked = distinct_best(est["trials"], spec, seeds)
    else:
        picked = []
        for need in ladder:
            clear = [t for t in est["trials"] if t.get("margin") is not None and t["margin"] >= need
                     and all(t["number"] != p["number"] for p in picked)]
            picked += distinct_best(clear, spec, 1)
        picked = picked or top[:1]
    if all(top[0]["number"] != p["number"] for p in picked):
        picked.append(top[0])
    deadline = time.time() + 60 * minutes

    def window(centre: dict, held: list[dict]) -> list[Variable]:
        variables = []
        for v in spec.variables:
            if v.kind == "airfoil":
                variables.append(v)
                continue
            # At least `shrink` of the range, centred on `centre`, and wide enough to hold every seed.
            width = min(shrink * (v.high - v.low), v.high - v.low)
            lo = min([centre[v.name] - width / 2] + [p[v.name] for p in held])
            hi = max([centre[v.name] + width / 2] + [p[v.name] for p in held])
            lo, hi = max(v.low, lo), min(v.high, hi)
            if hi - lo < width:  # met a bound: move, do not cut
                lo, hi = (v.low, v.low + width) if lo <= v.low else (v.high - width, v.high)
            variables.append(Variable(v.element, v.kind, lo, hi, v.choices))
        return variables

    def session(variables: list[Variable], starts: list[dict]) -> dict:
        rspec = replace(spec, variables=variables, solver="rans", parallel=1)
        # Named by its window: the same window resumes (more RANS time), a new one starts fresh.
        key = hashlib.sha1(json.dumps(_spec_dict(rspec)["variables"], sort_keys=True).encode()).hexdigest()[:8]
        try:  # trials a resumed window already ran: the cap is those plus this session's allowance
            done = sum(t.state.is_finished() for t in optuna.load_study(study_name=f"{name}-rans-{key}",
                                                                          storage=rdb).trials)
        except KeyError:
            done = 0
        # The deadline ends the session; this cap only bounds it (a RANS run takes well over 30 s).
        rspec.trials = done + len(starts) + max(1, int(2 * max(0.0, deadline - time.time()) / 60))
        return run(base, rspec, evaluate, storage, f"{name}-rans-{key}", workroot, progress, log,
                   seeds=[{k: (p[k] if v.kind == "airfoil" else float(np.clip(p[k], v.low, v.high)))
                           for v in variables for k in [v.name]} for p in starts], deadline=deadline)

    def pressed(t: dict, variables: list[Variable]) -> dict:
        """The winner moved one half window past each inner window edge it sits on (empty: inside)."""
        moved = {}
        for v, full in zip(variables, spec.variables):
            if v.kind == "airfoil":
                continue
            x, edge = t["params"][v.name], EDGE * (v.high - v.low)
            if x - v.low < edge and v.low > full.low:
                moved[v.name] = max(full.low, x - (v.high - v.low) / 2)
            elif v.high - x < edge and v.high < full.high:
                moved[v.name] = min(full.high, x + (v.high - v.low) / 2)
        return moved

    # The first window is centred on the first seed; when RANS's best sits on an inner edge of its window
    # (RANS's optimum lies past where the estimate put it: problem G, docs/validation/optimiser), the
    # window recentres on that best with a probe past the edge, while time remains.
    variables = window(picked[0]["params"], [p["params"] for p in picked])
    out = session(variables, [p["params"] for p in picked])
    windows, trials, offset = [_spec_dict(replace(spec, variables=variables))["variables"]], [], 0
    winner = None
    for _ in range(MAX_WINDOWS):
        here = [{**t, "number": t["number"] + offset} for t in out["trials"]]
        best_here = next((t for t in here if out["best"] is not None and t["number"] == out["best"] + offset), None)
        trials += here
        offset += len(out["trials"])
        better = (lambda a, b: a > b) if spec.direction == "maximize" else (lambda a, b: a < b)
        if best_here is not None and (winner is None or better(best_here["value"], winner["value"])):
            winner = best_here
        move = pressed(best_here, variables) if best_here is not None and best_here is winner else {}
        if not move or time.time() >= deadline:
            break
        log(f"RANS's best sits on its window's edge ({', '.join(f'{k} {winner['params'][k]:.4g}' for k in move)}): "
            "the window follows it")
        centre = dict(winner["params"])
        variables = window(centre, [centre, {**centre, **move}])
        windows.append(_spec_dict(replace(spec, variables=variables))["variables"])
        out = session(variables, [{**centre, **move}])
    return {**out, "trials": trials, "best": None if winner is None else winner["number"], "winner": winner,
            "estimate_best": top[0], "seeds": picked, "windows": windows}


def record_anchor(storage: Path, name: str, spec: Spec, anchor: dict) -> None:
    """Keeps the calibration run with the study, for the export."""
    rdb = optuna.storages.RDBStorage(f"sqlite:///{storage}", engine_kwargs={"connect_args": {"timeout": 60}})
    study = optuna.load_study(study_name=name, storage=rdb)
    study.set_user_attr("anchor", anchor)
    _export(study, spec, storage.with_suffix(".json"))


def _export(study: optuna.Study, spec: Spec, path: Path) -> None:
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(summary(study, spec), default=_plain))
    tmp.replace(path)


def _plain(o):
    if isinstance(o, np.generic):
        return o.item()
    if isinstance(o, np.ndarray):
        return o.tolist()
    return str(o)
