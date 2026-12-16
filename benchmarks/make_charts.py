#!/usr/bin/env python3
"""Builds summary.svg and RESULTS.md from results.json (lower is better on every chart)."""
import json, os
HERE = os.path.dirname(os.path.abspath(__file__))
R = json.load(open(os.path.join(HERE, "results.json")))
ORDER = ["Cam", "Chrome", "Arc"]
CAM, OTHER, INK, INK2, GRID = "#257de0", "#a3a3a3", "#191919", "#666666", "#e6e6e6"
METRICS = [
    ("memoryMB", "Memory with 10 tabs", "MB", lambda v: f"{v/1024:.2f} GB" if v >= 1024 else f"{v:.0f} MB"),
    ("idleCpuPct", "CPU right after the tabs loaded", "%", lambda v: f"{v:.1f}%"),
    ("appSizeMB", "App size on disk", "MB", lambda v: f"{v:.1f} MB" if v < 10 else f"{v:.0f} MB"),
    ("launchSec", "Launch time", "s", lambda v: f"{v:.2f} s"),
    ("processes", "Processes with 10 tabs", "", lambda v: f"{v:.0f}"),
    ("wakeupsPerSec", "CPU wake-ups per second", "", lambda v: f"{v:.0f}"),
]
W, CW, CH, PAD = 1200, 570, 190, 20
rows = (len(METRICS) + 1) // 2
H = 120 + rows * (CH + 30) + 40
out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" font-family="-apple-system, BlinkMacSystemFont, Helvetica, Arial, sans-serif">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
       f'<text x="{PAD+10}" y="52" font-size="30" font-weight="700" fill="{INK}">Cam vs Chrome vs Arc</text>',
       f'<text x="{PAD+10}" y="84" font-size="16" fill="{INK2}">Same 10 websites, fresh installs, MacBook Air M2 8 GB, macOS 27. Shorter bars are better.</text>']
for i, (key, title, unit, fmt) in enumerate(METRICS):
    cx, cy = PAD + (i % 2) * (CW + 10), 120 + (i // 2) * (CH + 30)
    vals = {b: R[b][key] for b in ORDER}
    mx = max(vals.values())
    out.append(f'<text x="{cx+10}" y="{cy+22}" font-size="17" font-weight="600" fill="{INK}">{title}</text>')
    bx, bw, bh = cx + 90, CW - 210, 26
    for j, b in enumerate(ORDER):
        y = cy + 48 + j * 44
        v = vals[b]; w = max(3, bw * v / mx)
        col = CAM if b == "Cam" else OTHER
        out.append(f'<text x="{cx+10}" y="{y+18}" font-size="15" fill="{INK}" font-weight="{700 if b=="Cam" else 400}">{b}</text>')
        out.append(f'<rect x="{bx}" y="{y}" width="{w:.1f}" height="{bh}" rx="4" fill="{col}"><title>{b}: {fmt(v)}</title></rect>')
        out.append(f'<text x="{bx+w+8:.1f}" y="{y+18}" font-size="15" fill="{INK}" font-weight="{700 if b=="Cam" else 400}">{fmt(v)}</text>')
out.append(f'<text x="{PAD+10}" y="{H-22}" font-size="13" fill="{INK2}">Measured {R["_meta"]["date"]} with benchmarks/run_bench.py . One short run each, Cam 0.1.0 (app size: 0.2.1). Method and caveats: benchmarks/RESULTS.md.</text>')
out.append('</svg>')
open(os.path.join(HERE, "summary.svg"), "w").write("\n".join(out))
print("ok")
