#!/usr/bin/env python3
"""Reads the output of the Typer tests: report.py <xcodebuild.log>… Writes <set>.<keyboard> next to
the first log for score.py, and prints how fast the keyboards were."""
import collections, os, re, statistics as st, sys

rows, lag, opening = collections.defaultdict(list), collections.defaultdict(list), collections.defaultdict(list)
for path in sys.argv[1:]:
    for l in open(path, errors="replace"):
        f = l.rstrip("\n").split("\t")
        if f[0] == "ROW": rows[(f[2], f[1])].append("\t".join((f[3:] + [""])[:2]))
        if f[0] not in ("LAG", "OPEN"): continue
        events = [(m[0], float(m[1])) for m in re.findall(r"([duft])([\d.]+)", f[2] if len(f) > 2 else "")]
        if f[0] == "OPEN":
            start = next((t for k, t in events if k == "f"), None); first = next((t for k, t in events if k == "t"), None)
            if start and first: opening[f[1]].append(first - start)
            continue
        ups = [t for k, t in events if k == "u"]
        for i, up in enumerate(ups):
            end = ups[i + 1] - 50 if i + 1 < len(ups) else up + 1000
            change = next((t for k, t in events if k == "t" and up - 50 <= t < end), None)
            if change is not None: lag[f[1]].append(change - up)

for (s, k), lines in rows.items():
    open(os.path.join(os.path.dirname(sys.argv[1]) or ".", f"{s}.{k}"), "w").write("\n".join(lines) + "\n")
def show(title, table):
    for k, v in sorted(table.items(), key=lambda x: st.median(x[1])):
        v = sorted(v); print(f"{title} {k}: median {st.median(v):.1f} ms, 90 % within {v[int(len(v) * 0.9)]:.1f}, slowest {v[-1]:.1f}, n {len(v)}")
show("RESPONSE", lag); show("OPENING", opening)
