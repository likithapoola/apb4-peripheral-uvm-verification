#!/usr/bin/env python3
"""Run one UVM test with one seed and judge the log.

PASS requires all of: exit code 0, a UVM report summary with zero
UVM_ERROR/UVM_FATAL, no Verilator %Error (assertion failure / $stop), and a
scoreboard summary with errors=0 and at least one completed transfer.
Verilator exits 0 after UVM_FATAL, so the log is always parsed.
"""
import argparse, json, re, subprocess, sys, time
from pathlib import Path


def parse_log(text, num_txns=None):
    r = {"uvm_errors": None, "uvm_fatals": None, "first_error": None}
    m = re.search(r"^UVM_ERROR :\s*(\d+)", text, re.M)
    if m: r["uvm_errors"] = int(m.group(1))
    m = re.search(r"^UVM_FATAL :\s*(\d+)", text, re.M)
    if m: r["uvm_fatals"] = int(m.group(1))
    errs = [l for l in text.splitlines()
            if re.match(r"^(UVM_ERROR|UVM_FATAL) (?!:)", l) or "%Error" in l]
    r["error_lines"] = errs[:20]
    r["first_error"] = errs[0] if errs else None
    m = re.search(r"\[SB_SUMMARY\] checks=(\d+) errors=(\d+) xfers=(\d+) \(reads=(\d+) writes=(\d+) slverr=(\d+)\)", text)
    if m:
        r["sb"] = dict(zip(["checks", "errors", "xfers", "reads", "writes", "slverr"], map(int, m.groups())))
    m = re.search(r"\[RANDOM_SUMMARY\] attempted=(\d+) completed=(\d+) aborted=(\d+) slverr=(\d+) digest=(\w+)", text)
    if m:
        r["random"] = {"attempted": int(m.group(1)), "completed": int(m.group(2)),
                       "aborted": int(m.group(3)), "slverr": int(m.group(4)), "digest": m.group(5)}
    reasons = []
    if r["uvm_errors"] is None: reasons.append("no UVM report summary")
    if r["uvm_errors"]: reasons.append(f"UVM_ERROR={r['uvm_errors']}")
    if r["uvm_fatals"]: reasons.append(f"UVM_FATAL={r['uvm_fatals']}")
    if any("%Error" in l for l in errs): reasons.append("Verilator %Error (assertion or $stop)")
    sb = r.get("sb")
    if not sb: reasons.append("no scoreboard summary")
    elif sb["errors"] or sb["xfers"] == 0: reasons.append(f"scoreboard errors={sb['errors']} xfers={sb['xfers']}")
    if num_txns is not None and "random" in r and r["random"]["attempted"] < num_txns:
        reasons.append("random test attempted fewer transactions than requested")
    r["fail_reasons"] = reasons
    return r


def run_one(sim, test, seed, out, verbosity="UVM_LOW", num_txns=200, waves=False, extra=()):
    d = Path(out) / f"{test}_s{seed}"
    d.mkdir(parents=True, exist_ok=True)
    cov = d / "coverage.dat"
    if cov.exists(): cov.unlink()
    cmd = [str(sim), f"+UVM_TESTNAME={test}", f"+verilator+seed+{seed}",
           f"+UVM_VERBOSITY={verbosity}", f"+NUM_TXNS={num_txns}",
           f"+verilator+coverage+file+{cov}"] + list(extra)
    if waves: cmd.append(f"+wavefile={d / 'waves.vcd'}")
    t0 = time.time()
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    wall = time.time() - t0
    (d / "sim.log").write_text(" ".join(cmd) + "\n" + p.stdout)
    r = parse_log(p.stdout, num_txns if test == "apb_random_test" else None)
    if p.returncode != 0: r["fail_reasons"].insert(0, f"exit code {p.returncode}")
    r.update(test=test, seed=seed, exit_code=p.returncode, wall_s=round(wall, 2),
             log=str(d / "sim.log"), coverage=str(cov) if cov.exists() else None,
             status="PASS" if not r["fail_reasons"] else "FAIL", cmd=" ".join(cmd))
    (d / "result.json").write_text(json.dumps(r, indent=2))
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", required=True); ap.add_argument("--test", required=True)
    ap.add_argument("--seed", type=int, default=1); ap.add_argument("--out", default="build/runs")
    ap.add_argument("--verbosity", default="UVM_LOW"); ap.add_argument("--num-txns", type=int, default=200)
    ap.add_argument("--waves", action="store_true")
    a = ap.parse_args()
    r = run_one(a.sim, a.test, a.seed, a.out, a.verbosity, a.num_txns, a.waves)
    sb = r.get("sb", {})
    print(f"{r['status']}  {a.test} seed={a.seed}  checks={sb.get('checks')} xfers={sb.get('xfers')}  "
          f"{r['wall_s']}s  log={r['log']}")
    if r["status"] != "PASS":
        print("  reasons: " + "; ".join(r["fail_reasons"]))
        for l in r["error_lines"][:5]: print("  " + l)
    if a.waves: print(f"  waves: {Path(r['log']).parent / 'waves.vcd'}")
    sys.exit(0 if r["status"] == "PASS" else 1)


if __name__ == "__main__":
    main()
