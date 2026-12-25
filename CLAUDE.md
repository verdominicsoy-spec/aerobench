# AeroBench

Native macOS app with Formula Student aero tools. SwiftUI front end in `app/`, Python compute engine in `engine/`. The spec is `docs/AeroBench_spec.pdf`. Read `docs/DECISIONS.md` before changing how something works, and add a short entry there when you make a new judgement call.

## Check your work

Run the checks for whatever you touched, and show the output before saying it's done.

```bash
# Engine
cd engine && uv sync && uv run pytest -q

# One engine test file
cd engine && uv run pytest -q tests/test_wing_rans.py

# Swift package, driving the real engine (run from the repo root)
(cd app/AeroBenchKit && AEROBENCH_ENGINE="$(git rev-parse --show-toplevel)/engine" swift test)

# Full app build, without pulling or launching
./AeroBench.command --no-pull --no-launch
```

If the app build fails, read `build/last-build.log`.

## Gotchas

- The RANS tests need SU2. If they skip, say so. A skipped test is not a pass.
- `AeroBench.command` without `--no-pull` pulls from GitHub and opens the app.
- The app runs `engine/.venv/bin/aeroengine` directly, so run `uv sync` after changing engine dependencies.
- New Swift files in `app/AeroBench/` are picked up by the Xcode project on their own. Don't edit `project.pbxproj` to add them.
- Anything that doesn't need SwiftUI goes in `app/AeroBenchKit`, so `swift test` can reach it.
- SU2, the built app and logs live in `build/`, which isn't committed. Don't delete it to clean up, because rebuilding SU2 takes 10 to 20 minutes.

## Rules

- Fix the cause, not the symptom. No fudge factors to make a result match.
- AeroBench is a quick check before STAR-CCM+, not a replacement. Never present a quick estimate as a RANS result.
- When a session's work is merged, remove its worktree. Each one takes about 1.6 GB.
- Reports are short and in plain English. Say what works, what wasn't tested, and what needs a decision.
