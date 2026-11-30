# A double-element wing in ground effect: Zerihan's main and flap

The one published multi-element wing at Formula Student Reynolds number found with geometry, a moving
ground and both forces: J. Zerihan, PhD thesis, University of Southampton, 2001, chapter 8 (the user's
PDF). Tyrrell 026 front-wing main (223.4 mm) and flap (165.7 mm), combined chord 380 mm, span 1100 mm
(AR 2.89), endplates 400 x 170 mm, 30 m/s, Re 0.735-0.765 million, transition free, moving belt.

- `measured.json`: Tables 3 and 4 (coordinates at the datum, 14.1 deg true incidence) and Figures 36b and
  38a (balance CL and CD against h/c, datum and -8.5 deg flap), digitised by AeroBench, checked against the
  text's peaks (2.588 at h/c 0.066, 3.028 at 0.079; read 2.588 and 3.024).
- `run.py`: RANS as on the car (rans.solve_finite, SST-LM fine mesh, the app's defaults) at given heights;
  `results.json` holds what ran.

## Results (30 Nov 2026)

Low flap (-8.5 deg), RANS as on the car against the balance:

| h/c | RANS CL | balance CL | error | RANS CD | balance CD | error |
|---|---|---|---|---|---|---|
| 0.592 | 1.411 (loop not settled) | 1.296 | +9% | 0.133 | 0.093 | +43% |
| 0.263 | 2.204 | 1.751 | +26% | 0.229 | 0.120 | +91% |
| 0.106 | 3.555 (not converged) | 2.418 | +47% | 0.356 | 0.160 | +122% |

Datum flap:

| h/c | RANS CL | balance CL | error | RANS CD | balance CD | error |
|---|---|---|---|---|---|---|
| 0.394 | 2.310 | 2.091 | +10% | 0.294 | 0.200 | +47% |
| 0.184 | 3.134 | 2.712 | +16% | 0.374 | 0.253 | +48% |
| 0.119 | 3.912 (not converged) | 2.921 | +34% | 0.501 | 0.261 | +92% |

Where it comes from, at h/c 0.263 (low flap):

- 2D RANS at the full angle: Cl 2.92 (main 2.38, flap 0.54). The thesis's integrated pressures at mid-span
  (Figure 49a): about 2.04 (main 1.59, flap 0.45), with the wing's own downwash in them.
- The run as on the car lands near the mid-span value (2.20, +8%) but reports it for the whole wing. On a
  wing this short the tips carry much less: the thesis has about 1.47 near the tip, and the balance 1.75.
- Spanwise strips (finite.couple_strips on vlm.Lattice.strips, the two RANS points as the section's polar,
  no new solves): wing CL 1.96 (+12%), mid-span 2.25 (+10%), tip 1.47 (as measured). So the spanwise shape
  is right, reporting the span average instead of mid-span takes the error from +26% to +12%, and the rest
  is the section reading about 10% high this near the ground.
- The same strips on the single-element wing (AR 4.9, ../ground-3d/strips.json) read 1 to 5% low from
  h/c 0.448 to 0.134, against +2% for the mid-span number used now: both inside ±5%.

The strips at all three low-flap heights (`strips.json`; 2D runs at 0.592 and 0.106 did not fully settle):

| h/c | strips CL | on car | balance | 2D at the full angle |
|---|---|---|---|---|
| 0.592 | 1.424 (+10%) | 1.411 (+9%) | 1.296 | 2.207 (main 1.764, flap 0.443) |
| 0.263 | 1.956 (+12%) | 2.204 (+26%) | 1.751 | 2.916 (main 2.378, flap 0.538) |
| 0.106 | 3.552 (+47%) | 3.555 (+47%) | 2.418 | 3.566 (main 3.039, flap 0.527) |

So strips are only part of it. Close to the ground the section itself reads far too high: at h/c 0.106
the 2D run and the run at +2.9 deg give the same Cl (3.57 and 3.56), neither settled, against about 3.0
at mid-span in the thesis. That is the main element (3.04 in 2D against about 2.45 measured at mid-span).
Why is open. The thesis finds separation on the double element less widespread than on the single, and
puts its change of flow below h/c 0.171 (low flap; "type b") down to three-dimensional effects: the tip
vortex weakening and turning highly unsteady (around h/c 0.158). A 2D section, or one section at the
mid-span's angle, cannot carry that. A known limit until a check on the main element alone in ground
effect, or a 3D run, says which part is the section and which the tips.

Not changed yet: making the run as on the car report the strips' span average shifts every on-car number
by 5 to 15% on short wings, so it waits for Dominic's call. Until then the accuracy window lists it as a
known limit and Wing Lab's RANS panel warns on a multi-element wing of aspect ratio under 4 over a ground.
