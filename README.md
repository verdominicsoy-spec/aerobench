# AeroBench

One native macOS app with four Formula Student aero tools, in the order you
would use them: Wing Lab (design a wing), Lap Sim (what it is worth on a lap),
CAD Viewer (check it on the car) and Flow Field Viewer (look at the flow from
STAR-CCM+). It is a quick sanity check before hours in STAR, not a
replacement for it. SwiftUI front end, Python compute engine. The
full brief is in [docs/AeroBench_spec.pdf](docs/AeroBench_spec.pdf), and every
judgement call made while building it is in [docs/DECISIONS.md](docs/DECISIONS.md).

**Status:** Phases 0–4 built and reviewed (foundations, Lap Sim, CAD Viewer, Flow Field Viewer, Wing Lab; the Wing Lab validated against NACA 0012, the 30P30N, a mesh study and an overnight optimisation, with the numbers in docs/DECISIONS.md). The improvement picks from the review are built too; DECISIONS.md lists them under Backlog picks.

## Setup on the Mac

You need Xcode 16 or later (for the project format) and [uv](https://docs.astral.sh/uv/).

```sh
# 1. uv, if you don't have it (either works)
brew install uv
# or: curl -LsSf https://astral.sh/uv/install.sh | sh

# 2. The engine. uv fetches Python 3.12 itself and builds engine/.venv
cd engine
uv sync
uv run pytest -q          # should be all green
cd ..

# 3. The app: double-click AeroBench.command in Finder
```

**`AeroBench.command` is the everyday way in.** Double-click it in Finder: it
pulls the latest version, updates the engine, rebuilds the app (only what
changed; the first build takes a minute or two) and opens it. If any step
fails it says why and opens the last build that worked. Drag it to the right
side of the Dock to launch from there. The built app lives in `build/` (not
committed).

The app checks too: launched from a git checkout, it fetches in the
background and, if there are commits newer than the build it is running (on
GitHub, or committed here but not yet built), shows a banner with Update &
Restart, which runs `AeroBench.command` in Terminal (the project is saved as
the app quits). `AeroBench.command` stamps each build with its commit; a build
from Xcode has no stamp and only looks at GitHub. Offline, or with nothing new,
it says nothing. A packaged app never checks.

The first time, macOS may say it cannot verify the script: right-click it,
choose Open, then Open again. After that a double-click is enough.

**A disk image instead.** `app/scripts/make_dmg.sh` builds `build/AeroBench.dmg`:
the app with the engine's source and the data folder inside it, to drag to
Applications. On its first launch (and the first after an update) the app
copies the engine to `~/Library/Application Support/AeroBench` and makes its
Python environment there with uv (a minute or two, once; it offers to install
uv if it is missing). The airfoil library and SU2 then live there too. The
image is signed ad hoc, so on another Mac the first open is right-click, Open;
`SIGN_IDENTITY="Developer ID Application: …"` signs it with a real
certificate, which needs an Apple developer account (notarising is a separate
step). A Settings engine folder pointing at a working git checkout is left
alone.

To work on the code itself, open `app/AeroBench.xcodeproj` in Xcode and Run
(⌘R) with the **AeroBench** scheme and **My Mac**. Signing is set to "Sign to
Run Locally", so no Apple developer team is needed.

On first launch the engine folder in Settings (⌘,) defaults to this repo's
`engine/` folder. If it shows "Engine not found", point it at `engine/` and make
sure `uv sync` has been run there. The app runs `engine/.venv/bin/aeroengine`
directly.

## SU2

Wing Lab's RANS runs use SU2 8.5. There is no Mac package, so it is built
from source once (10 to 20 minutes) into `build/su2` in the repo, where the
engine finds it by itself. Either press *Install SU2* in Wing Lab when it
asks, or:

```bash
xcode-select --install          # once, if you have not got the command line tools
./engine/scripts/install_su2.sh   # also installs Open MPI with Homebrew, for several cores
```

The *SU2 on a Mac* GitHub workflow builds it the same way on a Mac and runs a
two-element wing with it whenever the script changes. A different SU2 can be
set in Settings (the SU2_CFD binary or its folder).

## Projects and jobs

The tabs across the top hold the tools in working order (Wing Lab, Lap Sim,
CAD, Flow, Prism) and the engine's jobs; the project button sits in the
header, on the right. ⌘1 to ⌘7 switch between them.

A project is a folder:

```
My Project/
  project.json        name, dates, notes, per-tool state
  wing/ cad/ flow/ lapsim/
  jobs/<yyyyMMdd-HHmmss-xxxx>/
    job.json          what the app asked for (command, params, options)
    status.json       queued / running / succeeded / failed / cancelled
    result.json       written by the engine on success
    log.txt           everything the engine printed
```

A project is only needed to save. With no project open every tool still
runs: jobs and Wing Lab studies go to a scratch folder laid out like a
project, `~/Library/Application Support/AeroBench/Scratch` (`jobs/`,
`wing/studies/`). Save (⌘S) with no project open asks you to create one,
which keeps the work on screen and copies the scratch studies into it, or to
open one, which loads that project's own work instead. Jobs run without a
project stay in the scratch folder.
Intermediates (`scratch/`, `mesh/`) are deleted when a job ends; `mesh/` is kept
only if Keep mesh was ticked.

## Wing Lab

A multi-element wing in its own plane (not placed on the car), analysed by
the solver that suits the question.

**From an empty project to an optimised wing**: in Optimise (inspector)
pick *From scratch*, 2 to 5 elements and the thinnest section allowed, and
*Set Up From Scratch*. The engine ranks the library's sections by
NeuralFoil's maximum lift at your Reynolds number, lays the best few out as
a standard wing (inside the rules box if there is one), keeps the one the
quick estimate likes best and gives each element a shortlist of six sections
ranked at its own Reynolds number. The canvas gets the wing (Undo brings the
old one back) and Optimise gets every section, chord, angle, gap and overlap
ticked, quick-estimate trials, RANS checks that stop at the first design RANS
confirms, and the best put on the canvas at the end. Nothing runs until
*Start Study*, so anything can be changed first. On 4 cores the angles, gaps
and overlaps alone took 52 seconds of estimates and 5½ minutes for the one
RANS check (lap time within 0.02 s of the estimate's, lift 2.6% under, drag
0.6% over); the RANS check is most of it and scales with cores.

**Design** (a card in the inspector) fills the rules box from scratch, or
starts from the wing on the canvas. Goals: most downforce, best efficiency,
downforce under a drag limit, least drag for a downforce, a balance, or the
fastest lap. The quick estimate searches every section, chord, angle, gap,
overlap and place in the box for the promising region; then RANS decides.
A RANS study searches a window around the estimate's best designs, starting
from ones 2, 4 and 6 degrees clear of where the estimate says a flap
separates (its best sits right on that line, where RANS most often stalls),
for as long as the RANS chip says (2 hours by default). Every finalist is a
RANS answer that converged without massive separation; with no SU2 set, the
finalists are the estimate's and say so. More time resumes the same search.
On problem A of docs/validation/optimiser (a NACA 4412 main and flap) the
pick is scored against a grid of RANS runs over the same flap angles and
gaps.

**Library** (left; the toolbar's sidebar buttons hide or show it and the inspector). The NACA 4 and 5-digit set is always there; *Download the
Library* fetches the UIUC database (about 1,600 sections, not shipped with
AeroBench since UIUC gives no licence to redistribute it). Search, filter by
family, source, thickness and camber, star favourites, and *Import .dat…*
your own (Selig or Lednicer) into My Airfoils. Every section is normalised to
unit chord with the leading edge at the origin and its trailing edge
thickness recorded. *Compute Polars* runs NeuralFoil on every section at the
main element's Reynolds number (a few seconds for the whole library), shows
each one's maximum lift and best L/D in the list, and sorts by either; a
question mark marks a section where NeuralFoil is unsure or maximum lift is
past 24°. They are for each section alone, saved as
data/airfoils/polars.json.

**Canvas** (middle). Drag a section onto the canvas to add an element, or onto
an element to swap its shape and keep its chord, angle and place. Drag an
element to move it, its round handle to turn it, its square handle to change
its chord; *Snap* and the angle and chord locks help. Wings start inverted
for downforce (a bigger angle means more downforce either way up). Gap
(trailing edge of the element in front to this one's surface) and overlap
(along the main chord) can be typed and move the element. Overlapping or
too-close elements turn red; an optional rules box (typed as length ×
height and where its front and bottom edges sit, using
data/rules/fs2027_aero.json as the reference) turns them purple. With a base
car the box is the car's; turn off *Use the car's box* to type your own. ⌘Z / ⇧⌘Z
undo and redo.

**Removing things**: select an element and press Delete (or right-click it)
to take it off the wing. Right-click a section in the library to delete it
from My Airfoils (your imports) or to hide a built-in one.

**Flow** (inspector, right): the wing's angle to the flow, speed, air
density and viscosity (with each element's Reynolds number), and Ncrit for
how turbulent the oncoming air is. Every solver uses them. *Ground* puts a
front wing in ground effect at a ride height (from its lowest point): a
ground moving with the flow, as on track, drawn under the wing. The quick
solvers model it as an image wing (the panel method then matches a solve
with the mirrored wing as a real body to six figures), RANS as a slip wall
along the flow; the wing is turned by its angle instead of the flow. The
image overstates the lift the ground adds, so the quick estimate keeps three
quarters of it: against RANS on a NACA 6212 main and flap that puts its lift
within 3% at 300 and 150 mm ride height (drag within 9%), and at 60 mm both
have the main separating (the live preview shows the image's full gain).
Ride height can be an optimiser variable. A RANS angle sweep is not available
over a ground, as each angle needs its own mesh.

**Solvers** (inspector, under Flow): pick one; its settings and run button
appear under it, and the results below switch to its tab.

| Solver | For | Speed |
| --- | --- | --- |
| Inviscid preview (panel method) | lift trends and how the load splits between elements, live while dragging; no drag, no slot effects | under 50 ms |
| Quick viscous (NeuralFoil) | choosing sections: a whole polar with drag and where the boundary layer turns turbulent, one element in isolation | seconds |
| Quick estimate (panel method + NeuralFoil) | every element together, Cl and Cd against the wing angle: lift within about 2% of RANS on a main-and-flap wing until the flap nears separation, drag about 10% high; not for slats | seconds |
| RANS CFD (SU2) | the real thing: slot flow, separation, gap effects; Spalart–Allmaras, SST, or SST with Langtry–Menter transition | minutes |

The quick estimate's *Live while editing* keeps the engine loaded (a few
seconds, once) and re-runs the estimate on every change, so the Estimate tab
follows an element as you drag it.

The RANS mesh is zoned by the flow: structured quad wall layers on every
element (y+ about 1), finer flow-aligned wall cells where the quick viscous
solver says the flow is still laminar, unstructured triangles in the
turbulent regions and along the wakes, far field 50 chords out. (SU2 reads
triangles and quads in 2D, not polyhedra.) SU2 runs its JST central scheme;
on NACA 0012 at Re 6 million that matches Ladson's lift within 2% and drag
within about 15% up to 10° (docs/DECISIONS.md has the numbers). A run has
converged when the mean of its last 500 iterations of Cl and Cd moved less
than 1% over the 500 before (the forces decide, as STAR-CCM+'s asymptotic
monitors; the residual is reported, not required), and Cl and Cd are that
mean. Runs that do not converge are shown as not converged, not as results. A flow with no
steady answer (vortex shedding off a separated element) shows its mean,
labelled unsteady.

*As on the car (3D)* (needs span and endplate height): the section runs at
the angle the wing's own trailing vortices leave it. That angle comes from
a vortex lattice of the wing, its endplates and the gap under them, with the
ground as a mirror. The wing is solved again until
the angle and its lift agree, usually in one to three solves. Its Cl stands
for the whole wing, and induced drag is added. Zerihan's front wing
(Southampton, 2001) lands within 3% of the balance from h/c 0.45 down to
0.09, with separation within 0.03 chord of his oil flow at every height (at
0.067 the run does not settle yet). It reads 10% low in free air, about 4 points of that from his tunnel's walls
(docs/validation/ground-3d). On frontwing#1 it finds the main-element stall
STAR-CCM+ found. *Check it fully turbulent too* runs the wing again with
SST and says when transition decides the answer (lift differs by over 5%).
The verdict lists every bubble and separation, with skin friction along each
surface. Drag reads 5–34% high over a laminar bubble, from SST-LM's turbulent
layer behind it (docs/validation/uiuc-transition), so drag is shown with that
band.

The *Quick* mesh gives a multi-element answer in about 1½ minutes,
converged by the same rule (medium is the validated default). *Sweep the
wing angle* runs several angles on one mesh, each started from the one
before: *Quick* fits as many as it can in 5 minutes, *Through stall* goes
from the lowest angle up with no time limit.

*Help → How Accurate Is Each Solver?* (or the ? in the Wing Lab toolbar)
puts the same comparison in the app with the validation numbers, led by the
scorecard (`aeroengine scorecard`, aeroengine/scorecard.py): every published
case against one rule, below stall each attached angle within ±5% lift and
±20% drag of the tunnel, at stall Cl max within ±5% and 1.5 degrees, a run
that did not settle never passing. It lists the known limits too, and Wing
Lab's RANS panel says when a run falls in one.

**Against wind-tunnel data.** `aeroengine validate` runs the quick
estimate's viscous core (NeuralFoil, the whole estimate for one element)
against public measurements: NACA 0012 at Re 6 million (Ladson, NASA
TM-4074, in data/validation) and every clean run at Re 150,000 to 520,000 in
the University of Illinois low-speed tests, volumes 1 to 3 (171 runs, 52
sections, fetched from the source the first time and not committed). Today:

| | Lift, mean error (attached) | Drag, mean error |
| --- | --- | --- |
| NACA 0012, Re 6 million | 4.5% | 2.6% |
| E387, Re 200,000–300,000 | 3.8–4.1% | 28–37% (its laminar bubble) |
| FX 63-137, Re 200,000–300,000 | 3.9–4.5% | 11–15% |
| S1223, Re 200,000–300,000 | 11–15% | 5–24% |
| All 171 UIUC runs (median) | 4.8%, 55% of runs within 5% | 8.1%, 84% within 15% |

(Measured 29 November 2026, estimate version 7.) Below Re 2 million a single
section's lift is NeuralFoil's times 0.94, fitted on these runs, which takes
out its bias (median signed error +0.5%). The most cambered sections still
read high: S1223 by 8 to 13%, its lift slope off as well as its level. No public multi-element
or ground-effect tables were reachable, so those rest on the RANS
comparisons above.

**Results** (under the canvas; a strip across the top shows the latest preview, estimate and CFD numbers side by side and what the wing adds to the car, click one for its tab): inviscid Cp, the quick viscous polar (Cl–α,
Cl–Cd, transition points), and the CFD run (Cl and Cd per element,
convergence, surface Cp). The run's flow field is drawn on the canvas behind
the wing, like a scalar scene on a plane section: *Field* (top left of the
canvas) picks pressure, speed, total pressure Cp0 or eddy viscosity, or off,
with streamlines, a colour bar and the value under the pointer. It shows
only while the wing is the one that was run (each element within a
millimetre), so an edited wing never sits on an old flow; a run that did not
converge is drawn faded and labelled. *Show Flow Field* still opens the
run's flow.vtu in Finder for ParaView.

**Compare** (pin in the toolbar): pin the wing as A, then keep editing. A
stays on the canvas as a dashed cyan outline, its Cp and estimate curves
are drawn dashed beside the current wing's, and the results strip shows A's
numbers and the difference from the best solver both have (CFD, else the
estimate, else the preview). *Swap* puts A back on the canvas (undoable).

**Optimise** (inspector), starting from *This wing*: a grid with a row per
element and a box per variable: its *Section* (chosen from a shortlist of
library sections ranked by maximum lift at that element's Reynolds number,
its own first; *Find Sections Again* re-ranks after a change of chord or
speed), *Chord* (from the leading edge, the slots behind kept), *Angle*,
*Gap* and *Overlap* (flaps), *Camber* and *Thickness*; and *Ride height*
over a ground. *Preset* ticks the usual sets at once. Each box starts with a
sensible range (angles ±5°, gaps half to one and a half times, chords
±25%); *Advanced* has the exact ranges, the sampler (TPE, or CMA-ES, which
samples section choices at random) and the study's name. Pick an objective
(most downforce, best L/D, most downforce under a Cd cap, least drag for a
downforce target, or the fastest lap: each trial is a lap of the Lap Sim's
track in car A with this wing in place of the one it replaces, about 10 ms a
lap), how many trials (*Use N* suggests about 25 a variable), whether each
is a quick estimate (a few tenths of a second; it finds angles well, counts
a flap turned more than 25° past the element in front as separated, and sees
the gap only through the panel method) or a RANS run with the model and mesh
under Solvers (*Settings* sets how many run at once), how many of the best
RANS checks after an estimate study (stopping at the first it confirms, if
ticked; each next one differs from those before), and whether to put the
best on the canvas when done. With chords searched, every trial's
coefficients are on the starting wing's total chord, so a bigger wing shows
as more lift. Wings that break the minimum gap or the rules box are skipped
without a run; failed or unconverged runs are recorded as failed and the
study carries on. The *Study* results tab has a sortable table of trials,
the best so far, and Cl against Cd with the Pareto front; click a trial to
put its wing on the canvas; *Time-lapse* plays the trials back in the order they ran, each one's wing on the canvas over the drawn one as the charts fill in. Studies are saved in the project
(`wing/studies/`), so stopping is safe and *Resume Study* carries on.

Each element's *shape* can be searched too: *Camber* adds camber (a
parabola, most at mid-chord, none at the ends, in % of chord) and
*Thickness* scales the thickness about the camber line (in % of the section
as drawn; its lower bound is the structural limit). A trial's reshaped
sections show on the canvas, and applying it puts them on the wing as new
sections.

**Into the Lap Sim** (inspector): with the span and either an endplate
height (the 3D factor is then estimated: the aspect ratio raised by the
endplates, AR (1 + 1.9 h / b), through lifting-line theory, AR_eff / (AR_eff
+ 2), plus induced drag CL² / (π AR_eff)) or a 2D-to-3D factor you type, the
wing's ClA = −Cl × span × total chord × factor
(positive for downforce) and CdA, from converged CFD if there is one, else
the quick estimate, else the inviscid preview with a Cd you type in (the
same rule as the results strip). *Compare in the Lap Sim* makes car B car A
with this wing in place of the one it replaces.

**Export**: each element as a .dat (mm, wing frame), or the wing's points for
a CAD tool: CATIA (the default), Fusion 360 or Designcenter NX. The CATIA file
is in car axes (flow along −X, Z up) and goes into 3DEXPERIENCE with the
macro `AeroBenchWingSketch_3DX.catvbs` in iCloud Drive's
`Formula Student/Aero/Macros/CATIA`: one editable sketch with each element's
spline, rotation point, chord and extreme points constrained to it. CATIA runs
it through a small launcher macro created in its macro library, which reads the
file from that folder each time.
*Report as PDF* makes one A4 page for a design review: the wing, its
conditions, every solver's latest answer (with ClA and CdA on the car), Cp,
the estimate polar and the RANS flow field.

## Lap Sim

Quasi-steady point-mass lap sim. Pick a track (an estimated endurance or autocross lap, the default:
generated within the 2027 FS layout rules in data/rules/fs2027_tracks.json,
with straights under 80 m, a slalom at the rules' cone spacing, nothing
tighter than the 9 m turning diameter, about 1 km for endurance, and
corners like the real layouts but a little more open; each layout number
always gives the same track. Or real event layouts: FSG Hockenheim and FSI
Varano trackdrive, from AMZ's MIT-licensed fssim, see data/tracks; or the
built-in test track, skidpad, 75 m acceleration run, an imported
centreline CSV, or one you draw), set car A and
optionally car B, and Run (⌘R). Results show, in this order: lap time,
endurance time and energy; dt/dClA and dt/dCdA with the ClA-for-CdA exchange
rate; along the lap, the speed trace and the B minus A time delta; then on
the track map, speed and where B gains (green) or loses (red) time on A.

**Load transfer** (car values, on for a new car): with a CoG height,
wheelbase, track width and tyre load sensitivity, each axle has to hold its
own share of the cornering force with its own load (static weight, its share
of the downforce and the lateral load transfer), and each tyre's grip
coefficient falls as its load rises, μ (1 − k (Fz / Fz0 − 1)). The axle that
runs out first sets the cornering speed, so the downforce balance against
the weight split now changes lap time. The rear (driven) axle gains m a h / L
under acceleration. All four at 0 is the plain point mass, and projects from
before keep that.

The car values shipped are **placeholder estimates**, marked "est." until you
change them. Every value is editable and saved in the project's
`lapsim/setup.json` when you save.

Track CSVs: the first two numeric columns are taken as x and y; header and `#`
comment lines are skipped; commas, semicolons, tabs or spaces all work. Pick m
or mm in the app. Whether the loop is closed is detected from whether the ends
meet, or set it by hand. With a project open, imported CSVs are copied into
`lapsim/tracks/`.

**Drawn tracks**: *Edit a Copy…* under any track opens the track editor on
it, fitted with Bézier curves (a point every 25 m of straight or 35° of turn,
more where needed to stay within 0.1 m of the line; a copy laps within 1%
of a generated layout and 1.4% of FSG, inside FSG's own data noise). Drag a point to move it; click a point and drag its
handles to bend the line through it; click the line to add a point, Delete to
remove one; Reverse drives it the other way. Turns tighter than the rules'
9 m outside hairpin diameter allows (3 m on the centreline of a 3 m wide
track) show red, straights over 80 m orange, with where and how much in the
side panel; the Lap Sim still runs a track that breaks the rules. Done keeps
it as the *Drawn* track, saved in `lapsim/setup.json`; the engine gets it as
centreline points about a metre apart (`{"points": {"x": [...], "y": [...]},
"closed": true}`).

The engine side can be run by hand too:

```sh
cd engine
cat > /tmp/job.json <<'JSON'
{"params": {"track": {"builtin": "skidpad"},
  "car": {"mass": 280, "cla": 3.5, "cda": 1.3, "mu_lat": 1.5, "mu_long": 1.4,
          "power": 80000, "driven_axle_fraction": 0.55, "aero_balance_driven": 0.55,
          "crr": 0.015, "rho": 1.225, "v_max": 33}}}
JSON
uv run aeroengine lapsim --input /tmp/job.json --workdir "$(mktemp -d)"
```

## CAD Viewer

Drop a STEP, IGES, STL, OBJ or glb file on the window, or use Open. STL, OBJ
and glb load directly. STEP and IGES go through the engine, which tessellates
them with OpenCascade (coarse, medium or fine) into a .glb that keeps the
assembly tree and part names; the result is cached in
`~/Library/Caches/dev.aerobench.AeroBench/tessellations`, so reopening the same
file at the same preset is instant.

Drag to orbit; pinch (or a mouse wheel, or ⌘-scroll) zooms toward the point
under the cursor, as close as you like; two-finger scroll, option-drag or
right-drag pans; double-click a part to orbit around that point. Front/Back/Left/Right/Top/Bottom/Iso views
(keys 1–7 once you have clicked into the view), Fit (F),
and perspective or orthographic. Untick parts in the tree to hide them; the
bounds readout follows what is visible. Turn on Measure and click two points;
with Snap to vertex on, clicks snap to the nearest mesh vertex, so edges and
corners measure exactly. STL and OBJ carry no units, so pick mm, m or in.
*Head-tracked peek*: hold Shift over the CAD or Flow Field viewer and move your
head to look around a part or through the flow, as if the screen were a window
onto it (the first time, macOS asks for the camera). Where your head is when you press Shift counts as
straight on. It moves one to one with your head, leaning in included, and the
model sits behind the glass. Settings has an off switch. It works on
the built-in display only, ignores clicks while you peek, and is strongest
with one eye closed.
*Section* cuts the visible parts with a plane across x, y or z (shown in the
3D view) and draws the cut flat and to scale below it, with a slider for
where it cuts and the coordinates under the pointer, to see a wing or the
floor in section.

**Check Geometry** looks for duplicate vertices and faces, degenerate
faces, open edges and holes, non-manifold edges, flipped normals and pierced
faces (within a part and between parts); for STEP/IGES also OpenCascade's
B-rep validity, self-intersecting face boundaries, tiny edges and free edges.
Problems are listed with counts and shown as coloured markers on the model.
**Repair…** applies only the safe fixes (merge vertices, remove degenerate
and duplicate faces, consistent outward normals, close small holes; shape
fixing and sewing for STEP/IGES), saves the result where you choose and opens
it. Pierced faces and non-manifold edges are flagged, never guessed at.

`samples/sample_car.step` (and `.igs`, `.stl`, `.obj`) is a synthetic named
assembly with known dimensions for checking all of this: the chassis is a
1500 × 600 × 300 mm box with a corner at the origin, and the wheelbase is
1530 mm. For a frame-rate check at about a million triangles:

```sh
cd engine
uv run python scripts/make_sample_cad.py --dense   # writes samples/dense_1M.stl (~50 MB, gitignored)
```

Then open it and tick FPS.

## Flow Field Viewer

Rebuilds a 3D total pressure (Cp0) field from a video of section planes
stepping through the flow, such as a STAR-CCM+ plane sweep.

**Quick Setup** (the default, left panel, top to bottom):

1. *Open Video…* (or drop it on the window). The app looks at frames across
   the sweep and finds the plot, the legend (and reads its colours), the
   things drawn over the flow, the axis triad and the ground line.
2. *Legend*: type the numbers at the ends of the colour bar, shown zoomed.
3. *Axes*: the triad from the video sits next to a drawing of the axes as
   set; pick which arrow points right and which up until they match. They
   are read off the video, so usually they already do.
4. *Size*: find a frame where you can see something whose width you know
   (the track between tyre centres, a wing's span), press *Measure*, drag
   across it and type the width. Its middle is the centreline (y = 0) unless
   you say otherwise; in a side view type where along x it is. With the
   ground tracked, that one measurement sets every plane's scale.
5. *Plane positions*: where the plane was in the first and last frames.
6. *Build 3D*. The checklist above the button says what is still missing.
   The result says what camera view angle your plane positions imply, and
   warns if they look the wrong way round.

*All Settings* has every option, for videos the quick setup cannot handle
(no ground in view, a top view, plane positions from a CSV):

1. Open the video (mp4/mov) or a folder of frames, or drop the video on the window.
2. *Auto-detect* (or draw by hand): it looks at frames across the sweep and
   finds the plot region with a strip of ground below it, boxes over
   everything that stays put while the flow changes (legend, labels, axis
   triad), the legend's colour bar, and whether the ground is in view (then
   ground tracking is switched on). Check the boxes on the frame afterwards.
3. Pick the colour map, or *Sample the legend* and drag along the colour bar
   from its low end to its high end (Auto-detect does this when it finds the
   bar).
4. Enter the value range (the legend's ends, e.g. −1 and 1).
5. Scale. First say which world axis points right and which up in the
   frames, off STAR's axis triad: a rear view is +y / +z, a front view
   −y / +z, a side view +x / +z (or −x). The third axis is the one the planes
   step along, and the volume always comes out in world x, y, z. Then click
   two points whose positions you know on one frame (or, with *Crop size*,
   the width the crop spans; the height follows, as pixels are square).
   For a perspective camera (later planes look smaller, the ground line
   creeps up the screen), tick *Track the ground line*: the engine finds the
   ground in every frame, fits a pinhole camera to it and pins z = 0 there,
   so the planes cannot drift and one calibrated frame is enough. A second
   calibrated frame is still worth it if the camera is off the centreline (it
   fixes sideways drift). Without tracking, calibrate the first and last
   frames. Optionally limit the grid to a window around the region of interest.
6. Plane positions along the sweep axis at the first and last frame (even
   spacing), a CSV of one per frame in mm, or *from the camera's view angle*:
   with ground tracking each frame's scale gives its plane's distance from
   the camera, and STAR's view angle turns that into metres, so only the
   first plane's position is needed. Frame range and stride.
   With ground tracking the result also says what view angle your plane
   positions imply. If it does not match STAR's, the spacing is wrong and the
   volume is stretched or squashed along the sweep; it also warns when the
   positions run towards the camera (the wrong way round).
7. Mask colours (white geometry and background by default), colour-distance
   threshold, median filter, and detail: *Low*, *Medium* or *High* make the
   grid follow the video's own pixels (about 1.5 px a cell) up to 8, 30 or
   100 million voxels; *Fixed width* uses a set number of cells across.

*Check This Frame* runs one plane and shows the result with the median colour
distance (under about 5 ΔE means a good fit) and, with tracking on, how well
the ground line fits. *Reconstruct* builds the volume.
*Save Calibration* writes the setup as JSON to reuse on later videos; it is
also saved with the project in `flow/`.

**Explore**: the object (the no-fluid space where geometry was, from the mask
colours), isosurfaces (several at once, colours from the colour map, with
opacity), a value window that shows voxels between two values, and a slice
scrubber with the original frame beside the reconstructed plane, in mm.
*Car* shows the model open in the CAD Viewer inside the field, translucent,
in its own coordinates (they match the field when STAR used the CAD frame;
an offset in mm moves it if not), so isosurfaces and slices sit on the car.
Under the slice, hover for the value at a point (with its x, y, z in mm),
or drag across it to draw a line and plot Cp0 along it, for example behind a
wing at a given height; the line stays put as you scrub through slices.
Export isosurfaces as .glb or .obj (mm), the volume as .npz or .vti
(ParaView), and the slice on screen as a PNG with its scale bar and Cp0
colour bar for slides.

*Demo Sweep* generates a synthetic perspective sweep (rear, front or side
view) with a known answer and its calibration, to try the tool without real
data.

## For developers

### Layout

```
app/                  Xcode project (AeroBench.xcodeproj)
  AeroBench/          SwiftUI app sources
  AeroBenchKit/       Swift package: engine runner, project/job files, mesh loaders (AeroBenchKit)
                      and the shared 3D viewer core (AeroBench3D), unit tested
  scripts/            make_dmg.sh, the disk image
engine/               aeroengine Python package, managed with uv
  src/aeroengine/     CLI, job context, commands (wing/, lapsim/, cad/, flow/)
  tests/              pytest suite
  scripts/            install_su2.sh, fetch_airfoils.py, make_tracks.py, make_sample_cad.py
data/airfoils/        airfoil library and its polars, fetched not committed
data/rules/           the FS rule limits the Wing Lab's rules box comes from
data/validation/      public wind-tunnel data the quick methods are checked against
data/tracks/          event track centrelines (with their licence)
samples/              small test inputs, including a synthetic CAD assembly
docs/                 spec and DECISIONS.md
```

### The engine on its own

```sh
cd engine
uv run aeroengine list
uv run aeroengine ping --workdir "$(mktemp -d)"
```

Every command is `aeroengine <command> --input job.json --workdir <job folder>`.
stdout is JSON lines (`progress`, `log`, `result`, `error`), the result lands in
`<job folder>/result.json`, and exit codes are 0 done, 1 failed, 2 bad usage,
143 cancelled.

### Phase 0 checks

On the Project screen (no project needs to be open):

1. **Ping Engine** should show "pong from Python 3.12.x".
2. **Run** the dummy job at 10 s, open **Jobs** in the dock, watch the progress
   bar move, then press **Cancel**. It should end as cancelled within a second.
3. Run it again, and while it is running kill the engine from Terminal:
   `pkill -9 -f "aeroengine dummy"`. The job should show as failed with
   "Engine process was killed (signal 9)" and the app should keep running.

The same three behaviours are covered by automated tests in
`app/AeroBenchKit/Tests` that drive the real engine:

```sh
cd app/AeroBenchKit
AEROBENCH_ENGINE="$PWD/../../engine" swift test
```
