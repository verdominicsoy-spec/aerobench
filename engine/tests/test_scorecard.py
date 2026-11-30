from aeroengine import scorecard, validation


def test_point_within_band_passes():
    s = scorecard.score_polar([(6.0, 2.0, 0.01)], [(4.0, 1.9, 0.0085, True), (8.0, 2.1, 0.0095, True)])
    p = s["points"][0]
    assert abs(p["lift_err"]) < 1e-9 and abs(p["drag_err"] + 0.1) < 1e-9
    assert s["lift_pass"] and s["drag_pass"] and s["pass"]


def test_drag_21_percent_fails():
    s = scorecard.score_polar([(6.0, 2.0, 0.01)], [(4.0, 2.0, 0.0121, True), (8.0, 2.0, 0.0121, True)])
    assert s["lift_pass"] and not s["drag_pass"] and not s["pass"]


def test_unconverged_never_passes():
    s = scorecard.score_polar([(6.0, 2.0, 0.01)], [(4.0, 2.0, 0.01, False), (8.0, 2.0, 0.01, False)])
    assert not s["pass"] and "converged" in s["why"]


TUNNEL_STALL = [(0.0, 1.0, 0.01), (4.0, 1.4, 0.011), (8.0, 1.8, 0.013), (12.0, 2.0, 0.016), (14.0, 1.8, 0.03)]


def test_cl_max_scored_at_stall():
    near = [(0.0, 1.0, 0.01, True), (4.0, 1.4, 0.011, True), (8.0, 1.8, 0.013, True), (10.0, 1.95, 0.014, True),
            (13.0, 2.08, 0.017, True), (15.0, 1.9, 0.04, True)]
    s = scorecard.score_polar(TUNNEL_STALL, near)
    assert s["cl_max"]["pass"] and s["pass"]
    late = [r if r[0] < 13 else (14.0, 2.0, 0.017, True) for r in near[:-1]] + [(16.0, 1.9, 0.04, True)]
    assert not scorecard.score_polar(TUNNEL_STALL, late)["cl_max"]["pass"]


def test_cl_max_not_covered_fails():
    short = [(0.0, 1.0, 0.01, True), (4.0, 1.4, 0.011, True), (8.0, 1.8, 0.013, True), (10.0, 1.95, 0.014, True)]
    s = scorecard.score_polar(TUNNEL_STALL, short)
    assert not s["cl_max"]["pass"] and not s["pass"]


def test_no_stall_in_tunnel_scores_every_point():
    tunnel = [(0.0, 1.0, 0.01), (4.0, 1.4, 0.011)]
    s = scorecard.score_polar(tunnel, [(0.0, 1.0, 0.01, True), (4.0, 1.4, 0.011, True)])
    assert s["cl_max"] is None and len(s["points"]) == 2 and s["pass"]


def test_single_points_case():
    s = scorecard.score_points([{"alpha": 6.0, "tunnel_cl": 2.0, "tunnel_cd": 0.02, "cl": 2.2, "cd": 0.02,
                                 "converged": True}])
    assert not s["lift_pass"] and s["drag_pass"] and not s["pass"]


def test_missing_tunnel_is_not_a_pass(monkeypatch):
    monkeypatch.setattr(validation, "results_view", lambda: {"runs": [{"settings": {"model": "sst-lm", "mesh": "fine"},
                                                                       "cases": [{"key": "e387", "name": "E387",
                                                                                  "re": 3e5, "rans": []}]}],
                                                             "tunnel": {}, "tunnel_error": "no download"})
    monkeypatch.setattr(scorecard, "LIKE_FOR_LIKE", scorecard.DOCS / "missing.json")
    uiuc = [c for c in scorecard.build()["cases"] if c["source"] == "UIUC"]
    assert uiuc and all(not c["pass"] and "no download" in c["why"] for c in uiuc)


def test_unsteady_mean_counts_but_unsettled_does_not(tmp_path, monkeypatch):
    import json
    d = tmp_path / "ground-3d"
    d.mkdir()
    (d / "results.json").write_text(json.dumps({
        "0.448": {"on_car": {"cl": 0.95, "converged": False, "reason": "unsteady: no steady answer"}},
        "0.067": {"on_car": {"cl": 1.71, "converged": False, "reason": "residual fell 1.6 orders"}}}))
    monkeypatch.setattr(scorecard, "DOCS", tmp_path)
    cases = {c["key"]: c for c in scorecard._zerihan()}
    assert cases["zerihan-0.448"]["pass"] and not cases["zerihan-0.067"]["pass"]


def test_double_element_wing_is_scored_by_height(tmp_path, monkeypatch):
    import json
    d = tmp_path / "ground-double"
    d.mkdir()
    (d / "results.json").write_text(json.dumps({
        "low 0.263": {"flap": "low", "hc": 0.263, "cl": 1.70, "cd": 0.105, "converged": True,
                      "measured": {"cl": 1.75, "cd": 0.12}},
        "low 0.0655": {"flap": "low", "hc": 0.0655, "cl": 2.30, "cd": 0.17, "converged": True,
                       "measured": {"cl": 2.588, "cd": 0.1716}}}))
    monkeypatch.setattr(scorecard, "DOCS", tmp_path)
    (c,) = scorecard._zerihan_double()
    assert [p["pass"] for p in c["points"]] == [True, False] and not c["pass"]


def test_build_includes_the_optimiser_acceptance(tmp_path, monkeypatch):
    import json
    d = tmp_path / "optimiser"
    d.mkdir()
    (d / "acceptance.json").write_text(json.dumps({"A": {
        "truth_best": {"flap": 29.0, "gap": 0.009, "cl": 2.05}, "pick": {"flap": 29.6, "gap": 0.0106, "cl": 2.08},
        "shortfall": -0.015, "pass": True}}))
    monkeypatch.setattr(scorecard, "DOCS", tmp_path)
    (o,) = scorecard.build()["optimiser"]
    assert o["pass"] and o["pick"]["cl"] == 2.08 and o["truth"]["cl"] == 2.05


def test_a_case_outside_the_band_says_where():
    s = scorecard.score_polar([(0.0, 0.5, 0.01), (4.0, 1.0, 0.012)],
                              [(0.0, 0.57, 0.01, True), (4.0, 1.0, 0.0125, True)])
    assert not s["pass"] and "lift" in s["why"] and "+14" in s["why"] and "0 deg" in s["why"]


def test_build_says_its_runs_were_judged_by_the_old_convergence_rule():
    # The 500-iteration mean rule (30 Nov 2026) came after these runs: until they run again, the card says so.
    note = scorecard.build()["convergence_note"]
    assert "500" in note and "before" in note
