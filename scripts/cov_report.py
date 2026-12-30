#!/usr/bin/env python3
"""Coverage report from the regression's merged Verilator coverage.dat.

Functional coverage (the v1 goal):  native covergroup bins + SVA cover
properties. Every planned bin must be hit unless listed in
docs/coverage_exclusions.json with a justification; otherwise exit 1.
RTL code coverage (informational): Verilator line + toggle points in rtl/.
"""
import argparse, json, re, subprocess, sys
from collections import defaultdict
from pathlib import Path


def parse(path):
    pts = []
    for line in Path(path).read_text(errors="replace").splitlines():
        m = re.match(r"C '(.*)' (\d+)$", line)
        if not m: continue
        kv = dict(f.split("\x02", 1) for f in m.group(1).split("\x01") if "\x02" in f)
        kv["count"] = int(m.group(2))
        pts.append(kv)
    return pts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--regress", default="build/regress"); ap.add_argument("--out", default="build/coverage")
    ap.add_argument("--exclusions", default="docs/coverage_exclusions.json")
    a = ap.parse_args()
    dat = Path(a.regress) / "merged_coverage.dat"
    if not dat.exists():
        print(f"COVERAGE FAIL: {dat} missing (run make regress first)"); sys.exit(1)
    out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    excl = json.loads(Path(a.exclusions).read_text()) if Path(a.exclusions).exists() else {}
    pts = parse(dat)

    groups = defaultdict(list)
    for p in pts:
        if p.get("t") == "covergroup" and p.get("Bt") != "ignore":
            cg = p["page"].split("::")[-1]
            item = p["h"].split(cg + ".", 1)[1]         # coverpoint/cross.bin
            groups[cg].append((item, p["count"]))
        elif p.get("t") == "user":
            groups["sva_cover"].append((p["o"], p["count"]))

    func, gaps = {}, []
    for g in sorted(groups):
        bins = sorted(groups[g])
        func[g] = [{"bin": b, "hits": c, "excluded": excl.get(f"{g}.{b}")} for b, c in bins]
        gaps += [f"{g}.{b}" for b, c in bins if c == 0 and f"{g}.{b}" not in excl]
    total = sum(len(v) for v in func.values())
    hit = sum(1 for v in func.values() for b in v if b["hits"] > 0)

    code = {}
    for kind in ("line", "toggle"):
        rtl = [p for p in pts if p.get("t") == kind and p.get("f", "").startswith("rtl/")]
        code[kind] = {"points": len(rtl), "hit": sum(p["count"] > 0 for p in rtl),
                      "missed": sorted({f"{p['f']}:{p['l']} {p.get('o', '')}" for p in rtl if p["count"] == 0})}
    subprocess.run(["verilator_coverage", "--annotate", str(out / "annotated_rtl"), "--annotate-min", "1",
                    "--filter-type", "line", str(dat)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    report = {"functional": {"mechanism": "native SystemVerilog covergroups + SVA cover property "
                                           "(Verilator --coverage-user), merged over all regression runs",
                             "bins_total": total, "bins_hit": hit, "gaps": gaps, "groups": func},
              "rtl_code_coverage": {"mechanism": "Verilator --coverage-line --coverage-toggle, rtl/ only "
                                                 "(tb/ and third_party/ excluded via scripts/coverage.vlt)",
                                    **code}}
    (out / "coverage.json").write_text(json.dumps(report, indent=2))

    md = ["# Coverage report", "", f"Source: `{dat}` (merged over every regression run).", "",
          "## Functional coverage (v1 goal: all planned bins hit)", "",
          f"Mechanism: {report['functional']['mechanism']}.", "",
          f"**{hit}/{total} bins hit** — gaps: {', '.join(gaps) if gaps else 'none'}", ""]
    for g, bins in func.items():
        md += [f"### {g}", "", "| Bin | Hits |", "|---|---|"]
        md += [f"| `{b['bin']}` | {b['hits']}{' (excluded: ' + b['excluded'] + ')' if b['excluded'] else ''} |" for b in bins]
        md.append("")
    md += ["## RTL code coverage (informational, separate from the functional goal)", "",
           f"Mechanism: {report['rtl_code_coverage']['mechanism']}.", ""]
    for k, v in code.items():
        pct = 100.0 * v["hit"] / v["points"] if v["points"] else 0.0
        md.append(f"- {k}: {v['hit']}/{v['points']} points ({pct:.1f}%)")
        md += [f"  - not hit: `{x}`" for x in v["missed"][:40]]
    (out / "coverage_report.md").write_text("\n".join(md) + "\n")

    print(f"FUNCTIONAL COVERAGE: {hit}/{total} bins hit; gaps: {gaps if gaps else 'none'}")
    for k, v in code.items():
        print(f"RTL CODE COVERAGE ({k}, rtl/ only): {v['hit']}/{v['points']}")
    print(f"report: {out / 'coverage_report.md'}")
    sys.exit(1 if gaps else 0)


if __name__ == "__main__":
    main()
