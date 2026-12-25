#!/usr/bin/env python3
"""Touches for the keyboard comparison on screen: make_ui_taps.py <taps.tsv> <out.tsv> [--limit N]

Turns the touches of make_taps.py into `sentence<TAB>key,dx,dy key,dx,dy …`, with the distance from
the key's centre in key pitches, so the same hand can type on any keyboard with the German key grid.
Apple's has no comma or period next to the space bar: sentences with punctuation inside are left
out, and the closing period is dropped.
"""
import argparse

ap = argparse.ArgumentParser()
ap.add_argument("taps"); ap.add_argument("out"); ap.add_argument("--limit", type=int, default=200)
a = ap.parse_args()

UNIT = (384 - 60) / 11
PX, PY = UNIT + 6, (216 - 12 - 33) / 4 + 11
ROW_Y = [8 + i * PY + (PY - 11) / 2 for i in range(4)]
KEYS = {}
for row, letters in enumerate(["qwertzuiopü", "asdfghjklöä"]):
    for i, c in enumerate(letters): KEYS[c] = (3 + UNIT / 2 + i * PX, ROW_Y[row])
for i, c in enumerate("yxcvbnm"): KEYS[c] = (195 + (i - 3) * PX, ROW_Y[2])
KEYS["^"] = ((3 + KEYS["y"][0] - UNIT / 2 - 6) / 2, ROW_Y[2])
KEYS["_"] = ((3 + 1.5 * UNIT + 9 + UNIT + 6 + 387 - (2.2 * UNIT + 7.2) - 12 - UNIT) / 2, ROW_Y[3])

written = 0
with open(a.out, "w") as out:
    for line in open(a.taps):
        sentence, touches = line.rstrip("\n").split("\t")
        touches = [t.rsplit(",", 1) for t in touches.split(" ")]
        if touches[-1][1] == ".": touches.pop(); sentence = sentence.rstrip(".")
        if any(k in ",." for _, k in touches) or "." in sentence or written >= a.limit: continue
        moved = []
        for point, key in touches:
            x, y = map(float, point.split(","))
            cx, cy = KEYS.get(key, (x, y))
            moved.append(f"{key},{(x - cx) / PX:.3f},{(y - cy) / PY:.3f}")
        print(sentence, " ".join(moved), sep="\t", file=out)
        written += 1
print(f"{a.out}: {written} sentences")
