"""Strict scalar-only reducer and 14 offline acceptance checks."""
import json
import sys

TOP = {"disposition", "internalPaint", "samples"}
ROW = {"arm", "phase", "nonce", "scale", "width", "height", "appKitAndMetal",
       "webBackdrop", "foreground", "issued", "returned", "checked"}
ARMS = ["A0", "B", "A1"]
OUTCOMES = {
    ("absent", "shown", "absent"): "guest_capture_style_sensitive",
    ("absent", "absent", "absent"): "both_missing_unresolved",
    ("shown", "shown", "shown"): "baseline_not_reproduced",
}


def classify(r):
    if (type(r) is not dict or r.keys() != TOP or r["disposition"] != "complete"
            or r["internalPaint"] is not True or type(r["samples"]) is not list
            or len(r["samples"]) != 3):
        return "inconclusive"
    previous = 0
    scale = None
    states = []
    for arm, s in zip(ARMS, r["samples"]):
        if type(s) is not dict or s.keys() != ROW or s["arm"] != arm:
            return "inconclusive"
        if any(type(s[k]) is not int for k in
               ("phase", "nonce", "scale", "width", "height", "issued", "returned", "checked")):
            return "inconclusive"
        if (s["phase"] != 2 or s["nonce"] != 0 or s["scale"] not in (1, 2)
                or s["width"] != 640 * s["scale"] or s["height"] != 392 * s["scale"]
                or scale not in (None, s["scale"]) or s["appKitAndMetal"] is not True
                or s["webBackdrop"] is not True or s["foreground"] not in ("shown", "absent")
                or not (previous < s["issued"] < s["returned"] < s["checked"] < 2**64)):
            return "inconclusive"
        previous = s["checked"]
        scale = s["scale"]
        states.append(s["foreground"])
    return OUTCOMES.get(tuple(states), "inconclusive")


def fixture(b="shown", **top):
    rows = [dict(arm=arm, phase=2, nonce=0, scale=2, width=1280, height=784,
                 appKitAndMetal=True, webBackdrop=True, foreground=state,
                 issued=3*i+1, returned=3*i+2, checked=3*i+3)
            for i, (arm, state) in enumerate(zip(ARMS, ("absent", b, "absent")))]
    return dict(disposition="complete", internalPaint=True, samples=rows) | top


def changed(**kw):
    r = fixture()
    r["samples"][1].update(kw)
    return r


def main():
    if sys.argv[1:] != ["--self-test"]:
        raise SystemExit("Offline self-test only; no diagnostic runner in this patch.")
    fresh = fixture()
    all_shown = fixture(samples=[dict(s, foreground="shown") for s in fresh["samples"]])
    cases = [
        (fresh, "guest_capture_style_sensitive"),
        (fixture("absent"), "both_missing_unresolved"),
        (all_shown, "baseline_not_reproduced"),
        (fixture("ambiguous"), "inconclusive"),
        (fixture(disposition="ownedWindowUnavailable"), "inconclusive"),
        (changed(appKitAndMetal=False), "inconclusive"),
        (fixture(disposition="captureAccessUnavailable"), "inconclusive"),
        (changed(scale=1, width=640, height=392), "inconclusive"),
        (changed(phase=1), "inconclusive"),
        (changed(issued=3), "inconclusive"),
        (changed(arm="A1"), "inconclusive"),
        (fixture(internalPaint=False), "inconclusive"),
        (fixture(samples=fresh["samples"][:2]), "inconclusive"),
        (changed(foreground="absent", unexpected=True), "inconclusive"),
    ]
    for n, (observed, expected) in enumerate(cases, 1):
        got = classify(json.loads(json.dumps(observed)))
        if got != expected:
            raise AssertionError((n, got, expected))
    print(f"{len(cases)}/{len(cases)} scalar acceptance controls passed")


if __name__ == "__main__":
    main()
