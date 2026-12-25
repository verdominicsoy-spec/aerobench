# A wing you can trust: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wing Lab's Design, its optimiser and a single RANS run are proven against published data (lift ±5%, drag ±20%, Cl max ±5% and ±1.5°), and Design's winner is always a RANS answer.

**Architecture:** A scorecard module scores every stored RANS result against its tunnel data with Dominic's pass rule and writes one JSON the Accuracy window shows. Design gains a RANS refinement stage after the estimate study (a second Optuna study with `solver="rans"`, narrowed around the estimate's best and seeded with it), so finalists are RANS answers. An optimiser acceptance script compares Design's pick with a dense RANS grid of the same problem. Then iterate: rerun the scorecard, fix the worst failure, mark what cannot be fixed as a known limit.

**Tech Stack:** Python 3.12 engine (uv, pytest, Optuna, SU2 via `aeroengine.wing.rans`), SwiftUI app + AeroBenchKit (XCTest), Snell look.

**Spec:** docs/superpowers/specs/2026-11-30-trustworthy-design-design.md

## Global Constraints

- Pass rule: below stall every attached angle within ±5% lift and ±20% drag of the tunnel's nominal value; at stall Cl max within ±5% and stall angle within 1.5°; points past stall not scored one by one; "not converged" never passes.
- A section is compared 2D against 2D; a finite wing as on the car against the balance.
- Tunnel data under GPL is read from the download, never committed.
- A correction fitted on published data is fitted on half the UIUC sections (alternate by camber) and scored on the rest; in-sample numbers are labelled.
- An estimate-only number is never shown as Design's answer.
- New UI uses Snell.swift components; copy is plain, numbers have units.
- Every accuracy claim in README, DECISIONS and the app matches the latest scorecard.
- Each commit leaves `uv run pytest -q` (engine) and `swift test` (AeroBenchKit) passing and the Release build green.

## Review Focus

- Tunnel data not downloaded: the scorecard still lists the UIUC cases, marked "tunnel data not downloaded", not passed and not dropped (Task 1 test `test_missing_tunnel_is_not_a_pass`).
- A model polar that does not reach the tunnel's stall angle: Cl max is "not covered", a fail (Task 1 `test_cl_max_not_covered_fails`).
- Design with no SU2 set: it says "estimate only, not checked" and does not label any finalist as a RANS answer (Task 3 `test_design_without_su2_is_estimate_only`).
- RANS refinement where every RANS trial fails or separates: Design reports no confirmed design rather than an estimate pick as the answer (Task 3 `test_refine_all_failed_has_no_winner`).
- The least-drag goal with a downforce target no design reaches: every trial infeasible, summary has no best (Task 2 `test_least_drag_target_unreachable`).

---

### Task 1: Scorecard engine

**Files:**
- Create: `engine/src/aeroengine/scorecard.py`
- Modify: `engine/src/aeroengine/commands/validate.py` (add `scorecard` command)
- Test: `engine/tests/test_scorecard.py`
- Writes: `data/validation/scorecard.json`

**Interfaces:**
- Produces:
  - `LIFT, DRAG, CLMAX, STALL_DEG = 0.05, 0.20, 0.05, 1.5`
  - `score_polar(tunnel: list[tuple[float, float, float | None]], model: list[tuple[float, float, float, bool]]) -> dict` returns `{"points": [{"alpha", "tunnel_cl", "cl", "lift_err", "tunnel_cd", "cd", "drag_err", "pass"}], "cl_max": {"tunnel", "model", "err", "alpha_tunnel", "alpha_model", "pass"} | None, "lift_pass": bool, "drag_pass": bool | None, "pass": bool, "why": str | None}`. Attached range: tunnel angles up to the tunnel's Cl max angle; when the tunnel's highest Cl is at its last angle there is no stall to score (`cl_max` None). Model values at tunnel angles by linear interpolation between converged neighbours only, no extrapolation; a tunnel angle with no bracketing converged pair fails with `why`. Lift error against `max(|tunnel cl|, validation.LIFT_FLOOR)`. Drag `None` when the tunnel has none.
  - `score_points(name: str, points: list[dict]) -> dict` for single-angle cases (`{"alpha", "tunnel_cl", "tunnel_cd", "cl", "cd", "converged"}`), same output shape without `cl_max`.
  - `build() -> dict`: `{"date", "rule": {...}, "cases": [{"key", "name", "source", "regime": {"re", "elements", "ground_hc" | None}, "model": "sst-lm quick", ...score}], "limits": [...]}` from: published results_rans.json at the default model (30P30N polar against `data/30p30n/clalpha_exp.dat`, both NLR points), the newest UIUC run (`validation.results_view()` tunnel rows; missing download gives `why: "tunnel data not downloaded"` and `pass: False`), Zerihan as on the car against `CL_WING` (lift only).
  - `KNOWN_LIMITS: list[dict]` (`{"regime", "what", "evidence"}`), empty at first; `build()` copies it.
  - command `scorecard`: runs `build()`, writes the JSON, returns it.

- [ ] **Step 1: Write the failing tests** in `test_scorecard.py`:
  - `test_point_within_band_passes`: tunnel (6, 2.0, 0.01) vs model (4, 1.9, 0.0085, True), (8, 2.1, 0.0095, True) → lift_err 0.0, pass True.
  - `test_drag_21_percent_fails`: tunnel cd 0.01, model cd 0.0121 at the same angle → drag_pass False.
  - `test_unconverged_never_passes`: only unconverged model rows → pass False, why mentions "converged".
  - `test_cl_max_scored_at_stall`: tunnel peak 2.0 at 12° then 1.8 at 14°; model peak 2.08 at 13° → cl_max pass True; model peak 2.0 at 14° → pass False (2° off, over the 1.5° rule).
  - `test_cl_max_not_covered_fails`: tunnel stalls at 12°, model converged only to 10° → cl_max pass False.
  - `test_missing_tunnel_is_not_a_pass`: `build()` with `validation.results_view` monkeypatched to `tunnel_error` → every UIUC case pass False with that why.
- [ ] **Step 2: Run** `cd engine && uv run pytest tests/test_scorecard.py -q` → fail (module missing).
- [ ] **Step 3: Implement** `scorecard.py` and the command.
- [ ] **Step 4: Run** the tests → pass; run `uv run aeroengine scorecard` once (as a job: `uv run aeroengine run` the way other commands are run in tests/test_cli.py) and check `data/validation/scorecard.json` lists 30P30N, two NLR, ten UIUC, Zerihan.
- [ ] **Step 5: Commit** "Scorecard: every published case against the pass rule".

### Task 2: Least drag for a downforce, in car terms

**Files:**
- Modify: `engine/src/aeroengine/wing/optimise.py` (`OBJECTIVES`, `Spec.__post_init__`, `Spec.direction`, `CarScore`, `score`)
- Modify: `app/AeroBench/WingLabModel.swift` and the Design goal picker in `app/AeroBench/Views/WingLabView.swift` (or wherever the Design goal list lives) to offer it with a ClA target field
- Modify: `app/AeroBench/AppState+Design.swift` (pass `cla_target`)
- Modify: `engine/src/aeroengine/commands/wing.py` (`CarScore(..., cla_target=...)`)
- Test: `engine/tests/test_wing_optimise.py`

**Interfaces:**
- Produces: objective `"min_cda_cla_target"`, label "Least drag for a downforce"; `CarScore.cla_target: float | None = None`; score = car CdA (or wing CdA without base) + `PENALTY * max(0, 1 - cla / cla_target) * cda_scale`, feasible when cla ≥ target; direction minimize. Car ClA is the car's total when a base is set, as for `cda_cap`.

- [ ] **Step 1: Tests**: `test_least_drag_for_downforce_scores_cda` (feasible wing: value == its car CdA), `test_least_drag_short_of_target_penalised` (cla 10% short: infeasible, value above CdA), `test_least_drag_target_unreachable` (study whose every trial misses: `summary` has no best), `test_least_drag_needs_target` (Spec without target raises EngineError).
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5:** App: goal in Design's picker with a "Downforce target ClA" `SnellNumberInput` (m²) shown only for it; build passes.
- [ ] **Step 6: Commit** "Design: least drag for a downforce, in car terms".

### Task 3: Design's winner is a RANS answer

**Files:**
- Modify: `engine/src/aeroengine/wing/optimise.py` (add `refine`)
- Modify: `engine/src/aeroengine/commands/wing.py` (`wing_design`: after the estimate study, `refine` instead of `check` when SU2 is found; finalists from RANS only)
- Modify: `app/AeroBench/AppState+Design.swift`, Design results view: "estimate only, not checked" when no SU2; RANS time budget field (minutes, default 120)
- Test: `engine/tests/test_wing_optimise.py`, `engine/tests/test_wing_design.py`

**Interfaces:**
- Produces: `optimise.refine(base: Wing, spec: Spec, storage: Path, name: str, evaluate: Evaluate, workroot: Path, minutes: float, seeds: int = 3, shrink: float = 0.25, progress=..., log=...) -> dict`. Reads the estimate study `name`, picks its `seeds` best distinct feasible designs (the `check` picking rule), builds a RANS study `f"{name}-rans"` in the same storage over each variable's range shrunk to `shrink` of its span centred on the best (clipped to the original bounds; section variables keep only the seeds' choices), enqueues the seeds, and runs RANS trials until `minutes` pass (`Spec.trials` large, stopped by time). A trial counts only when converged and not separated (the `check` tests: skin friction or Cd over `SEPARATED_DRAG` times the estimate's). Returns the RANS study's summary plus `{"winner": trial | None, "estimate_best": value}`.
- `wing_design` result: every finalist has `from: "RANS"`; without SU2 `finalists` carry `from: "estimate"` and the result has `"checked": False`.

- [ ] **Step 1: Tests** (fake `evaluate`, no SU2):
  - `test_refine_bounds_shrink_around_best`: estimate best flap 28° on 15–45 → RANS study flap bounds 24.25–31.75.
  - `test_refine_seeds_are_run_first`: first `seeds` RANS trials equal the seeds' params.
  - `test_refine_skips_separated`: fake evaluate separates above 28° → winner below 28°.
  - `test_refine_all_failed_has_no_winner`: every evaluate raises → winner None.
  - `test_refine_stops_on_time`: `minutes=0` runs only the seeds.
  - `test_design_without_su2_is_estimate_only` (test_wing_design): `checked` False, no finalist `from == "RANS"`.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5:** App shows the RANS stage's progress and labels finalists; build passes.
- [ ] **Step 6: Commit** "Design: RANS refines the estimate's best and decides the winner".

### Task 4: The optimiser against the true RANS optimum

**Files:**
- Create: `docs/validation/optimiser/rans_truth.py` (done: grid over problem A, quick mesh, default model)
- Create: `docs/validation/optimiser/acceptance.py`
- Modify: `engine/src/aeroengine/scorecard.py` (`build()` reads `docs/validation/optimiser/acceptance.json` into an "optimiser" section)
- Modify: `docs/validation/optimiser/README.md`

**Interfaces:**
- Consumes: `optimise.refine` (Task 3), `rans_truth.json`.
- Produces: `acceptance.json`: `{"A": {"truth_best": {"flap", "gap", "cl"}, "pick": {...}, "shortfall": float, "pick_attached": bool, "pass": bool}}`; pass when the pick's RANS value is within 2% of the grid's best converged attached value (bilinear between grid points for the truth).

- [ ] **Step 1:** Run `acceptance.py` on problem A (estimate study 150 trials, `refine` 60 min quick mesh); write the JSON.
- [ ] **Step 2:** Scorecard shows it; add a test that `build()` includes the optimiser section when the file exists.
- [ ] **Step 3: Commit** "Optimiser acceptance: Design's pick against the true RANS optimum".

### Task 5: Scorecard in the Accuracy window, and true text

**Files:**
- Create: `app/AeroBenchKit/Sources/AeroBenchKit/Scorecard.swift` (Decodable of scorecard.json)
- Create: `app/AeroBench/Views/ScorecardSection.swift` (replaces `PublishedSection.swift`)
- Modify: `app/AeroBench/Views/AccuracyHelpView.swift` (scorecard first; fix the "5–10% low below 0.13" text to the vortex-lattice result: within 3% down to h/c 0.067 on Zerihan's wing)
- Modify: `README.md`, `docs/DECISIONS.md` (Ideas for later: approach B in full, approach C)
- Test: `app/AeroBenchKit/Tests/AeroBenchKitTests/ScorecardTests.swift`

**Interfaces:**
- Consumes: scorecard.json shape from Task 1.
- Produces: `Scorecard` with `cases: [Case]`, `Case.pass`, `Case.why`, points; the section lists each case (name, regime, worst lift and drag error, Cl max, PASS / FAIL / known limit in clay), grouped "Passes" / "Outside the band".

- [ ] **Step 1:** `testDecodesScorecard` with a fixture copied from the real file; fails, implement, passes.
- [ ] **Step 2:** View, bundled JSON (copied into the app bundle the way uiuc_results.json is); visual check in a second instance (`open -n ... --args -tool winglab`, Help → accuracy).
- [ ] **Step 3: Commit** "Accuracy window: the scorecard".

### Task 6: Iterate until the scorecard passes

Repeat until every case passes or is a written-down known limit:

- [ ] Run the scorecard; pick the worst failing case.
- [ ] Find the cause inside the solution (as docs/validation/published "Root causes" does) before changing anything.
- [ ] Fix it in RANS (model per regime, mesh, convergence near Cl max, a held-out low-Re drag correction), rerun the affected cases, rerun the scorecard.
- [ ] If it cannot pass after the fixes tried: add it to `KNOWN_LIMITS`, make single RANS and Design warn when a wing falls in that regime (Wing Lab verdict line), and write the attempts in DECISIONS.md.
- [ ] Commit each round: "Scorecard round N: <case> <error before> → <after>".

Known first candidates: 30P30N Cl max under SST-LM (+5.6% at 21.3°, 23.3° not converged; fully turbulent SST gets it within 1%), UIUC E423, S1223 and SD7037 lift and E423/S1223 drag.

### Later tasks (after the first rounds; each gets its own plan)

- Design chooses the element count (a range; one estimate study per count, best per count refined).
- Filters on every searched variable (bounds, allowed and excluded sections, fixed values) in the Design card.
- New low-Re cases: Zhang and Zerihan double element in ground effect; Jasinski and Selig UIUC700F–H; NCSU FSAE multi-element.
- Estimate screening fixes: gap and overlap response, ground effect.
- More optimiser truth problems: ground effect (height and flap), three elements (two flaps), the drag-capped goal.
