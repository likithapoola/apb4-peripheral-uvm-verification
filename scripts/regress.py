#!/usr/bin/env python3
"""Regression: every directed test (seed 1) + apb_random_test on each seed.
Writes <out>/results.json and <out>/summary.md, merges coverage into
<out>/merged_coverage.dat, exits nonzero on any failure or missing result."""
import argparse, json, shutil, subprocess, sys
from pathlib import Path
from run_test import run_one

DIRECTED = ["apb_smoke_test", "apb_strobe_test", "apb_b2b_test", "apb_error_test",
            "apb_irq_test", "apb_reset_test"]
MIN_RANDOM_SEEDS, MIN_TXNS_PER_SEED = 10, 100


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", required=True); ap.add_argument("--out", default="build/regress")
    ap.add_argument("--seeds", type=int, nargs="+", default=list(range(1, 11)))
    ap.add_argument("--num-txns", type=int, default=200)
    a = ap.parse_args()
    out = Path(a.out)
    if out.exists(): shutil.rmtree(out)
    plan = [(t, 1) for t in DIRECTED] + [("apb_random_test", s) for s in a.seeds]
    results = []
    for t, s in plan:
        r = run_one(a.sim, t, s, out / "runs", num_txns=a.num_txns)
        results.append(r)
        sb = r.get("sb", {}); rnd = r.get("random", {})
        extra = f" txns={rnd['attempted']} digest={rnd['digest']}" if rnd else ""
        print(f"{r['status']}  {t:17s} seed={s:<4d} checks={sb.get('checks', '-'):<6} xfers={sb.get('xfers', '-'):<4}{extra}")
        if r["status"] != "PASS": print("      " + "; ".join(r["fail_reasons"]) + "\n      " + (r["first_error"] or ""))

    problems = [f"{r['test']} seed {r['seed']}: FAIL" for r in results if r["status"] != "PASS"]
    if len(results) != len(plan): problems.append("missing results")
    if len(a.seeds) < MIN_RANDOM_SEEDS: problems.append(f"fewer than {MIN_RANDOM_SEEDS} random seeds (portfolio minimum)")
    if a.num_txns < MIN_TXNS_PER_SEED: problems.append(f"fewer than {MIN_TXNS_PER_SEED} transactions per seed")
    covs = [r["coverage"] for r in results if r["coverage"]]
    if len(covs) != len(results): problems.append("coverage.dat missing for some runs")
    if covs:
        subprocess.run(["verilator_coverage", "--write", str(out / "merged_coverage.dat")] + covs,
                       check=True, stdout=subprocess.DEVNULL)

    tot = lambda k: sum(r.get("sb", {}).get(k, 0) for r in results)
    rnd = [r for r in results if r["test"] == "apb_random_test"]
    summary = {"runs": len(results), "passed": sum(r["status"] == "PASS" for r in results),
               "random_seeds": [r["seed"] for r in rnd],
               "random_txns_attempted": sum(r.get("random", {}).get("attempted", 0) for r in rnd),
               "scoreboard_checks": tot("checks"), "scoreboard_errors": tot("errors"),
               "completed_transfers": tot("xfers"), "slverr_transfers": tot("slverr"),
               "problems": problems, "status": "PASS" if not problems else "FAIL"}
    (out / "results.json").write_text(json.dumps({"summary": summary, "runs": results}, indent=2))

    md = ["# Regression summary", "",
          f"Status: **{summary['status']}** — {summary['passed']}/{summary['runs']} runs passed", "",
          f"- Scoreboard checks: {summary['scoreboard_checks']} (errors: {summary['scoreboard_errors']})",
          f"- Completed APB transfers: {summary['completed_transfers']} (PSLVERR: {summary['slverr_transfers']})",
          f"- Random seeds: {' '.join(map(str, summary['random_seeds']))}; "
          f"attempted random transactions: {summary['random_txns_attempted']}", "",
          "| Test | Seed | Status | Checks | Transfers | Random txns | Stimulus digest | Wall s |",
          "|---|---|---|---|---|---|---|---|"]
    for r in results:
        sb, rd = r.get("sb", {}), r.get("random", {})
        md.append(f"| {r['test']} | {r['seed']} | {r['status']} | {sb.get('checks', '-')} | {sb.get('xfers', '-')} | "
                  f"{rd.get('attempted', '-')} | {rd.get('digest', '-')} | {r['wall_s']} |")
    if problems: md += ["", "Problems:", *[f"- {p}" for p in problems]]
    (out / "summary.md").write_text("\n".join(md) + "\n")
    print(f"REGRESSION {summary['status']}: {summary['passed']}/{summary['runs']} runs, "
          f"{summary['scoreboard_checks']} checks, {summary['completed_transfers']} transfers -> {out}/summary.md")
    for p in problems: print("  problem: " + p)
    sys.exit(0 if not problems else 1)


if __name__ == "__main__":
    main()
