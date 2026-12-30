#!/usr/bin/env python3
"""Render selected VCD signals over a time window as a static SVG.

  wave_svg.py WAVES.vcd OUT.svg --from 530 --to 600 --title "..." \
      --sig PCLK --sig PADDR ... [--mark 575:label]
Signals are matched by dotted-path suffix (first match wins). Times in ns.
"""
import argparse, re
from html import escape


def parse_vcd(path, wanted):
    ids, scope, scale, matched = {}, [], 1.0, set()
    changes, t = {}, 0
    with open(path) as f:
        it = iter(f.read().split())
    for tok in it:
        if tok == "$timescale":
            v = next(it); m = re.match(r"(\d+)(\w+)", v)
            if not m: m = re.match(r"(\d+)", v); unit = next(it)
            else: unit = m.group(2)
            scale = int(m.group(1)) * {"s": 1e9, "ms": 1e6, "us": 1e3, "ns": 1, "ps": 1e-3, "fs": 1e-6}[unit]
            while next(it) != "$end": pass
        elif tok == "$scope":
            next(it); scope.append(next(it)); next(it)
        elif tok == "$upscope":
            scope.pop(); next(it)
        elif tok == "$var":
            _, width, code, name = next(it), int(next(it)), next(it), next(it)
            tok2 = next(it)
            while tok2 != "$end": tok2 = next(it)
            full = ".".join(scope + [name])
            for w in wanted:
                if w not in matched and (full == w or full.endswith("." + w)):
                    matched.add(w); ids.setdefault(code, []).append((w, width))
        elif tok.startswith("#"):
            t = int(tok[1:]) * scale
        elif tok[0] in "01xzXZ" and len(tok) > 1 and tok[1:] in ids:
            for w, _ in ids[tok[1:]]: changes.setdefault(w, []).append((t, tok[0]))
        elif tok[0] in "bB":
            code = next(it)
            for w, _ in ids.get(code, []): changes.setdefault(w, []).append((t, tok[1:]))
    widths = {w: wd for v in ids.values() for w, wd in v}
    return changes, widths


def value_at(ch, t):
    v = "x"
    for tt, vv in ch:
        if tt > t: break
        v = vv
    return v


def fmt(v, width):
    if width == 1: return v
    if any(c in "xz" for c in v.lower()): return "x"
    return f"{int(v, 2):X}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("vcd"); ap.add_argument("out")
    ap.add_argument("--from", dest="t0", type=float, required=True)
    ap.add_argument("--to", dest="t1", type=float, required=True)
    ap.add_argument("--sig", action="append", required=True)
    ap.add_argument("--mark", action="append", default=[])
    ap.add_argument("--title", default="")
    a = ap.parse_args()
    ch, widths = parse_vcd(a.vcd, a.sig)
    L, W, RH, TOP = 130, 760, 30, 40
    sx = lambda t: L + (t - a.t0) / (a.t1 - a.t0) * W
    BOT = TOP + RH * len(a.sig)
    H = BOT + 18 * len(a.mark) + 16
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{L + W + 20}" height="{H}" font-family="monospace" font-size="12">',
         f'<rect width="100%" height="100%" fill="#ffffff"/>',
         f'<text x="10" y="20" font-size="13" font-weight="bold" fill="#111">{escape(a.title)}</text>']
    for i, s in enumerate(a.sig):
        y = TOP + i * RH; hi, lo = y + 5, y + RH - 8
        o.append(f'<text x="10" y="{y + RH / 2 + 2}" fill="#111">{escape(s.split(".")[-1])}</text>')
        o.append(f'<line x1="{L}" y1="{y + RH - 2}" x2="{L + W}" y2="{y + RH - 2}" stroke="#eee"/>')
        evs = [(a.t0, value_at(ch.get(s, []), a.t0))] + [(t, v) for t, v in ch.get(s, []) if a.t0 < t < a.t1]
        evs.append((a.t1, None))
        wd = widths.get(s, 1)
        for (t, v), (tn, _) in zip(evs, evs[1:]):
            x0, x1 = sx(t), sx(tn)
            if wd == 1:
                yy = hi if v == "1" else lo
                col = "#c0392b" if v in "xz" else "#1f5fbf"
                o.append(f'<line x1="{x0}" y1="{yy}" x2="{x1}" y2="{yy}" stroke="{col}" stroke-width="2"/>')
                if t != a.t0: o.append(f'<line x1="{x0}" y1="{hi}" x2="{x0}" y2="{lo}" stroke="#1f5fbf" stroke-width="1"/>')
            else:
                o.append(f'<polygon points="{x0 + 2},{(hi + lo) / 2} {x0 + 5},{hi} {x1 - 5},{hi} {x1 - 2},{(hi + lo) / 2} '
                         f'{x1 - 5},{lo} {x0 + 5},{lo}" fill="#eef3fb" stroke="#1f5fbf"/>')
                if x1 - x0 > 30:
                    o.append(f'<text x="{(x0 + x1) / 2}" y="{(hi + lo) / 2 + 4}" text-anchor="middle" fill="#111">{fmt(v, wd)}</text>')
    for i, m in enumerate(a.mark):
        t, _, label = m.partition(":")
        x, y = sx(float(t)), BOT + 16 + 18 * i
        right = x > L + 0.6 * W
        o.append(f'<line x1="{x}" y1="{TOP - 6}" x2="{x}" y2="{y - 10}" stroke="#d35400" stroke-dasharray="4,3"/>')
        o.append(f'<text x="{x - 4 if right else x + 4}" y="{y}" text-anchor="{"end" if right else "start"}" '
                 f'fill="#d35400">{escape(label)}</text>')
    o.append("</svg>")
    open(a.out, "w").write("\n".join(o))
    print(f"wrote {a.out}")


if __name__ == "__main__":
    main()
