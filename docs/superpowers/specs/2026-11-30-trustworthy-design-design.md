# A wing you can trust: Design, the optimiser and single RANS

30 November 2026. Dominic's request, his calls and the approach he picked.

## Intent

Dominic wants to type a containment box and his criteria into Wing Lab's
Design and get back a very good wing setup he can build without
second-guessing it. Design chooses how many elements, the sections, chords,
angles, gaps, overlaps and where the wing sits in the box. The optimiser
that does the search and a single RANS run must both be trustworthy on
their own too: if Design works, putting his own wing in and optimising it
will work.

His proof is published data: "if it matches published data it will
probably match STAR-CCM+ runs". STAR-CCM+ stays his final check, outside
the app.

## What "trust" means (his numbers)

A wing that really makes Cl 2 and Cd 1 is good enough if AeroBench says
Cl 1.9 to 2.1 and Cd 0.8 to 1.2: **lift within ±5%, drag within ±20%**.

It must hold for "basically anything someone would encounter in FS":
wings in ground effect at any realistic ride height, free air, one to five
elements, Reynolds numbers of about 0.2 to 1 million.

**Pass rule per case (his call).** Below stall, every attached angle
within ±5% lift and ±20% drag of the tunnel's nominal value. At stall, Cl
max within ±5% and the stall angle within 1.5°. Points past stall are not
scored one by one. "Not converged" is never a pass.

**What is compared (builder's call).** A section in a 2D tunnel against
2D RANS. A finite wing (Zerihan, Jasinski and Selig) against RANS as on the
car, whose Cl and Cd stand for the whole wing, against the balance's CL and
CD. Ground effect is scored the same way, at the tested height.

**When a case will not pass (his call).** After the fixes have been tried
and written down, the case and its regime are marked a known limit: the
Accuracy window shows it outside the trusted band, and Design and single
RANS warn when a wing falls in that regime. Work moves on to the other
cases. The claim of trust is then "everywhere except the marked regimes".

## Goals

1. **The scorecard.** One command (and the Accuracy window) runs every
   published case and marks each against ±5% lift and ±20% drag. Done means
   every case passes, including the hard ones: near Cl max, close to the
   ground, laminar bubbles at low Re. Cases:
   - NLR 7301 main and flap, both gaps (have).
   - 30P30N three elements, through Cl max (have).
   - UIUC ten sections at Re 0.3 million, lift and drag (have).
   - Zerihan's Tyrrell main element in ground effect, h/c free air to 0.067
     (have; lift only so far, add drag if the thesis has it).
   - Low-Re multi-element and ground-effect data in the FS range, to add.
     Found so far (30 Nov): Zhang and Zerihan, "Aerodynamics of a
     double-element wing in ground effect", AIAA J 41(6) 2003, open PDF at
     eprints.soton.ac.uk/22605, and the same wing in Zerihan's thesis
     (Re about 0.75 million); Jasinski and Selig, SAE 983042 (1998), two-
     element front wings UIUC700F to H in ground effect, open PDF on the
     Selig group site; an NCSU Formula SAE multi-element thesis with tunnel
     forces and pressures. Each needs geometry precise enough to rebuild;
     if a paper gives only figures, digitise them and say so. Without at
     least one multi-element case at FS Reynolds number, done cannot be
     claimed; if none of these can be rebuilt, ask Dominic.
2. **Single RANS passes the scorecard.** The run Wing Lab does on one
   wing, 2D and as on the car. Fix what fails, in RANS itself.
3. **Design's winner is a RANS answer.** The estimate screens; a search
   driven by RANS refines; the winner and every number shown for it come
   from RANS. An estimate-only answer is never shown as the answer.
4. **The optimiser is trustworthy.** On test problems where the true RANS
   optimum is known (a dense RANS grid, small enough to run), Design's pick
   scores within 2% of that optimum and is attached in RANS. Problem A of
   docs/validation/optimiser (NACA 4412 main and flap: RANS's best is flap
   26.9°, gap 9.1 mm, Cl 1.977) is the first; more to cover ground effect,
   3+ elements and the drag-capped goal.
5. **Goals and filters.**
   - Most downforce under a drag limit (exists; make it trustworthy).
   - Least drag for a given downforce, in car terms (new).
   - Design chooses the number of elements (a range he can set) instead of
     taking it fixed.
   - Filters he can set on anything searched: bounds on each element's
     chord, angle, gap and overlap, allowed or excluded sections, minimum
     thickness, minimum gap, fixed values. Defaults stay sensible, so the box
     and a goal alone still work.
6. **The estimate screens the right way.** Two cheap fixes so the screening
   points where RANS would: it should respond to gap and overlap, and its
   ground effect should not read up to 47% low.
7. **Honest docs and app text.** Every accuracy claim in README, DECISIONS
   and the Accuracy window matches the latest measured numbers (for one:
   the app still says RANS reads 5–10% low below h/c 0.13, which the vortex
   lattice fixed on 14 November).

## Non-goals

- Running STAR-CCM+ from the app, 3D CFD of the whole car, unsteady CFD.
- Making Design fast. Hours per Design run are acceptable; he has let
  four-hour runs go before.

## Anti-goals

- A number fitted to the same data it is checked against. Any correction
  fitted on published data is fitted on part of it and scored on the rest,
  and the docs say which is which (as docs/validation/published already
  does for its three fitted constants).
- A green scorecard that hides a weak case: every case shows, with its
  error, and "not converged" never counts as a pass.
- An estimate-only number presented as Design's answer.

## Constraints

- One Mac, 12 cores, SU2 2D incompressible (build/su2), gmsh mesher.
- Tunnel data under GPL is fetched, never committed; only AeroBench's own
  numbers are stored.
- The app is in the Snell look (app/AeroBench/Snell.swift); new UI follows it.
- Existing validation scripts (docs/validation/*) and `aeroengine validate`
  / `validate-uiuc` are the base to build on.

## Approaches

- **A. RANS decides the winner (picked).** The estimate screens for the
  promising region, a RANS-driven search refines inside it, and the final
  number is RANS. Trust comes from proving RANS on the scorecard. Costs
  Design run time (about 1 to 3 hours). Picked because every number he sees
  is from the solver that is proven against the tunnel.
- **B. Make the estimate trustworthy everywhere.** Gaps, ground, soft stall
  and drag fitted to many RANS runs; Design stays in minutes. Not picked:
  it approximates RANS, so its errors stack on RANS's, and the audit shows
  it is worst exactly where the optimiser lands. Its two cheap fixes (gap
  response, ground effect) are kept, for screening only.
- **C. A learned surrogate on a large RANS database.** A NeuralFoil-like
  model for multi-element wings in ground effect. Fast and accurate inside
  its data; days to weeks of compute and its own validation project. Not
  picked now.

B in full and C go under "Ideas for later" in docs/DECISIONS.md.

## His calls

- Approach A, with B's cheap fixes; B and C kept as ideas.
- "Redesign and rebuild whatever you need to to make the app good": the
  builder may rework Design, the optimiser, RANS and their UI, not just
  patch them.
- Keep iterating until the scorecard passes: run it, fix the worst
  failure, run again. Each round is written down (case, error before and
  after, what changed).

## Calls made by the builder (for Dominic to check)

- Held-out fitting: any new correction is fitted on half the UIUC
  sections (alternate by camber) and scored on the other half and every
  other case. The three constants already fitted on 30P30N and NLR
  (docs/validation/published) stay marked as in-sample.
- Optimiser test problems beyond A have two or three variables each, so a
  dense RANS grid is affordable overnight: one in ground effect (ride
  height and flap angle), one with three elements (two flap angles), one
  with the drag-capped goal.
- Design's run time is set by the user, defaulting to about 2 hours, with
  progress shown and finalists usable as they land.
- "Least drag for a given downforce" uses the same car terms as the
  existing goals (`optimise.CarScore`: span, endplate, typed factor, base
  car): least car CdA with car ClA at or above the target.

## Left to the builder

- How the RANS-driven refinement works (trust region on the estimate with
  a RANS correction, a Gaussian-process surrogate, or Optuna on RANS
  seeded from the estimate's best), as long as Goal 4 passes.
- How element count is searched (separate studies per count, or one study
  with count as a variable).
- How each RANS failure is fixed (model choice per regime, mesh, a held-out
  calibration of low-Re drag, convergence handling near Cl max).
- The scorecard's place in the Accuracy window and its file format.
- The order of work, as long as each step leaves the app working and the
  docs true.
