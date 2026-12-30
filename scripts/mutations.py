#!/usr/bin/env python3
"""Negative controls: build deliberately broken RTL copies and prove the
checkers fail for the *expected* diagnostic.

Each mutation is a single exact text substitution applied to a copy of
rtl/apb4_regs.sv under build/mut_<name>/ (the real RTL is never edited).
It is run twice:
  sva : assertions on   -> expected SVA property
  sb  : +no_sva         -> expected scoreboard check
For each mode the first error line must match the first expected pattern and
every expected pattern must appear in the error lines. A compile failure, an
unrelated first error, or a generic timeout counts as an unexpected outcome. The clean design is re-run on the same tests afterwards.
"""
import argparse, json, re, subprocess, sys
from pathlib import Path
from run_test import run_one

MUTATIONS = {
    "strobe_ignored": {
        "what": "DATA write ignores PSTRB (all four byte lanes written)",
        "find": "if (PSTRB[b]) data_q[8*b +: 8] <= PWDATA[8*b +: 8];",
        "repl": "data_q[8*b +: 8] <= PWDATA[8*b +: 8];",
        "test": "apb_strobe_test",
        "expect": {"sva": [r"SVA PER_DATA_LANE_KEEP"], "sb": [r"\[SB_RDATA\]"]},
    },
    "w1c_priority": {
        "what": "W1C clear wins over a same-edge qualifying event",
        "find": "if (capture)        pending_q <= 1'b1;\n      else if (w1c_clear) pending_q <= 1'b0;",
        "repl": "if (w1c_clear)      pending_q <= 1'b0;\n      else if (capture)   pending_q <= 1'b1;",
        "test": "apb_irq_test",
        "expect": {"sva": [r"SVA PER_EVENT_WINS"], "sb": [r"\[SB_IRQ\]"]},
    },
    # Extra control (beyond the two required RTL defects): shows a hung
    # handshake is caught by the scoreboard, the driver watchdog and SVA.
    "pready_stuck_data": {
        "what": "PREADY never asserts for DATA (hung handshake)",
        "find": "assign done   = access && (wait_cnt_q == waits);",
        "repl": "assign done   = access && (wait_cnt_q == waits) && !sel_data;",
        "test": "apb_smoke_test",
        "expect": {"sva": [r"SVA PER_NO_HANG"], "sb": [r"\[SB_WAIT\]", r"\[WATCHDOG\]"]},
    },
}
DISQUALIFY = re.compile(r"PH_TIMEOUT|TIMOUT|timeout", re.I)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", default="build"); ap.add_argument("--make", default="make")
    ap.add_argument("--waves", action="store_true", help="also dump a VCD for each failing run")
    ap.add_argument("--only", nargs="*", help="run only these mutations")
    a = ap.parse_args()
    root = Path(__file__).resolve().parent.parent
    build = Path(a.build)
    rtl = (root / "rtl/apb4_regs.sv").read_text()
    results, ok = [], True

    for name, m in MUTATIONS.items():
        if a.only and name not in a.only: continue
        d = build / f"mut_{name}"
        d.mkdir(parents=True, exist_ok=True)
        n = rtl.count(m["find"])
        if n != 1:
            print(f"UNEXPECTED {name}: mutation text found {n} times in rtl/apb4_regs.sv (stale mutation?)")
            ok = False; continue
        (d / "apb4_regs.sv").write_text(rtl.replace(m["find"], m["repl"]))
        sim_dir = d / ("sim_waves" if a.waves else "sim")
        b = subprocess.run(a.make.split() + ["-s", "build", f"SIM_DIR={sim_dir}", f"RTL_DUT={d / 'apb4_regs.sv'}"]
                           + (["WAVES=1"] if a.waves else []), cwd=root)
        if b.returncode != 0:
            print(f"UNEXPECTED {name}: mutant failed to compile (does not count as a detection)")
            ok = False; continue
        for mode, pats in m["expect"].items():
            r = run_one(sim_dir / "simv", m["test"], 1, d / f"runs_{mode}",
                        extra=["+no_sva"] if mode == "sb" else [], waves=a.waves)
            first = r["first_error"] or ""
            good = (r["status"] == "FAIL" and re.search(pats[0], first) is not None
                    and not DISQUALIFY.search(first)
                    and all(any(re.search(p, l) for l in r["error_lines"]) for p in pats))
            ok &= good
            results.append({"mutation": name, "what": m["what"], "mode": mode, "test": m["test"],
                            "expected": pats, "error_lines": r["error_lines"][:6], "observed_first_error": first,
                            "status": r["status"], "outcome": "DETECTED" if good else "UNEXPECTED",
                            "log": r["log"], "reproduce": r["cmd"]})
            print(f"{'DETECTED  ' if good else 'UNEXPECTED'} {name:15s} [{mode}] {m['test']}: {first[:150]}")

    # Clean design afterwards, same tests, both modes.
    clean_sim = build / "sim" / "simv"
    if subprocess.run(a.make.split() + ["-s", "build"], cwd=root).returncode != 0:
        print("UNEXPECTED clean build failed"); sys.exit(1)
    for t in sorted({m["test"] for n, m in MUTATIONS.items() if not a.only or n in a.only}):
        for mode in ("sva", "sb"):
            r = run_one(clean_sim, t, 1, build / "mut_clean" / mode,
                        extra=["+no_sva"] if mode == "sb" else [])
            ok &= r["status"] == "PASS"
            results.append({"mutation": "clean", "mode": mode, "test": t, "status": r["status"],
                            "outcome": "PASS" if r["status"] == "PASS" else "UNEXPECTED", "log": r["log"]})
            print(f"{'CLEAN PASS' if r['status'] == 'PASS' else 'UNEXPECTED'} {t} [{mode}]")

    out = build / ("mutations_partial.json" if a.only else "mutations.json")
    out.write_text(json.dumps(results, indent=2))
    print(f"{'MUTATIONS PASS' if ok else 'MUTATIONS FAIL'}: results in {out}")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
