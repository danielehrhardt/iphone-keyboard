#!/usr/bin/env python3
"""Real glides of whole sentences for any German keyboard: glides.py <swipe-5 folder> <keyboard.keys> <out-glides> [--half tune|test]

The folder holds the swipe-5 set of swipe.futo.org (MIT, not in this repository): swipe5.jsonl and
german.json, its German key grid. Every path moves from that grid to the centres in the .keys file.
Sessions are split in two halves by their hash; Umlaut's weights were tuned on "tune" only.
"""
import argparse, collections, hashlib, json, os

ap = argparse.ArgumentParser()
ap.add_argument("folder"); ap.add_argument("keys"); ap.add_argument("out"); ap.add_argument("--half", default="test")
a = ap.parse_args()

ROWS = ["qwertzuiopü", "asdfghjklöä", "yxcvbnm"]
source = {k["letter"]: (k["cx"], k["cy"]) for k in json.load(open(os.path.join(a.folder, "german.json")))["keys"]}
target = {}
for l in open(a.keys):
    key, x, y = l.rstrip("\n").split("\t")
    target[key] = (float(x), float(y))

def half(session): return "tune" if hashlib.md5(session.encode()).digest()[0] & 1 else "test"

def line(v, a, b):
    """Piecewise linear from the points a to the points b, going on straight outside."""
    i = max(0, min(len(a) - 2, next((i for i in range(len(a) - 1) if v < a[i + 1]), len(a) - 2)))
    return b[i] + (v - a[i]) * (b[i + 1] - b[i]) / (a[i + 1] - a[i])

def moved(x, y):
    sy = [source[r[0]][1] for r in ROWS]; ty = [target[r[0]][1] for r in ROWS]
    xs = [line(x, [source[c][0] for c in r], [target[c][0] for c in r]) for r in ROWS]
    return line(min(max(y, sy[0]), sy[2]), sy, xs), line(y, sy, ty)

sentences = collections.defaultdict(dict)
for l in open(os.path.join(a.folder, "swipe5.jsonl")):
    r = json.loads(l)
    if r["language"] == "de" and r["layout"] == "german" and not r["dual_finger"] and half(r["session"]) == a.half \
            and r.get("sentence") and r["orientation"].startswith("portrait"):
        sentences[(r["session"], r["sentence"])][r["word_idx"]] = r

n = w = 0
with open(a.out, "w") as out:
    for (_, sentence), glides in sentences.items():
        words = sentence.split(" ")
        if sorted(glides) != list(range(len(words))) or any(len(g["data"]) < 4 for g in glides.values()): continue
        paths = []
        for i in range(len(words)):
            points = glides[i]["data"]
            paths.append(" ".join("%.1f,%.1f,%d" % (*moved(q["x"], q["y"]), q["t"] - points[0]["t"]) for q in points))
        print(" ".join(x.strip('.,;:!?"„“”«»()–…') for x in words), "|".join(paths), sep="\t", file=out)
        n += 1; w += len(words)
print(f"{a.out}: {n} sentences, {w} words")
