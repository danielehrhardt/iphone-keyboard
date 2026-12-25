#!/usr/bin/env python3
"""Simulated typing for the benchmarks: sentences in, touches out.

Usage: make_taps.py <sentences.txt> <out.tsv> [--sigma 0.24] [--shift] [--limit N] [--seed 1]

A line is `sentence<TAB>x,y,key x,y,key …` in points on the 390 x 216 German key grid; `key` is what
was meant (`_` = space, `^` = shift). The typist never looks and never deletes. Per sentence the
hand has an offset; every touch scatters around the key centre with `sigma` key pitches; 1 % of the
letters are skipped, 0.5 % doubled, 0.8 % swapped with the next, 0.7 % of the spaces missed.
Punctuation is hit cleanly. Without --shift the typist leaves capitals to the keyboard.
"""
import argparse, random

ap = argparse.ArgumentParser()
ap.add_argument("sentences"); ap.add_argument("out")
ap.add_argument("--sigma", type=float, default=0.24)
ap.add_argument("--shift", action="store_true")
ap.add_argument("--limit", type=int, default=10**9)
ap.add_argument("--seed", type=int, default=1)
a = ap.parse_args()

UNIT = (384 - 60) / 11
PITCH_X, PITCH_Y = UNIT + 6, (216 - 12 - 33) / 4 + 11
ROW_Y = [8 + i * PITCH_Y + (PITCH_Y - 11) / 2 for i in range(4)]
KEYS = {}
for row, letters in enumerate(["qwertzuiopü", "asdfghjklöä"]):
    for i, c in enumerate(letters): KEYS[c] = (3 + UNIT / 2 + i * PITCH_X, ROW_Y[row])
for i, c in enumerate("yxcvbnm"): KEYS[c] = (195 + (i - 3) * PITCH_X, ROW_Y[2])
SPACE_LEFT = 3 + 1.5 * UNIT + 3 + 6 + UNIT + 6
SPACE_RIGHT = 387 - (2.2 * UNIT + 7.2) - 6 - UNIT - 6
KEYS["_"] = ((SPACE_LEFT + SPACE_RIGHT) / 2, ROW_Y[3])
KEYS[","] = (SPACE_LEFT - 6 - UNIT / 2, ROW_Y[3])
KEYS["."] = (SPACE_RIGHT + 6 + UNIT / 2, ROW_Y[3])
KEYS["^"] = ((3 + KEYS["y"][0] - UNIT / 2 - 6) / 2, ROW_Y[2])
EXACT = {",", "."}

rng = random.Random(a.seed)
# Shift scatters like a letter, by dice of its own: the other touches are the same with and without it.
shift_rng = random.Random(a.seed)

def keys_for(sentence):
    out, start = [], True
    for ch in sentence:
        if ch == " ": out.append("_"); continue
        low = "s" if ch == "ß" else ch.lower()
        if a.shift and ch.isupper() and not start: out.append("^")
        if ch.isalpha(): start = False
        if ch == "ß": out += ["s", "s"]
        elif low in KEYS: out.append(low)
        else: return None
        if ch == ".": start = True
    return out

def noisy(keys):
    out, i = [], 0
    while i < len(keys):
        k = keys[i]
        letter = k not in EXACT and k not in "_^"
        r = rng.random()
        if k == "_" and r < 0.007: i += 1; continue
        if letter and r < 0.010: i += 1; continue
        if letter and r < 0.015: out += [k, k]; i += 1; continue
        if letter and r < 0.023 and i + 1 < len(keys) and keys[i + 1] not in EXACT and keys[i + 1] not in "_^":
            out += [keys[i + 1], k]; i += 2; continue
        out.append(k); i += 1
    return out

written = 0
with open(a.out, "w") as f:
    for line in open(a.sentences):
        s = " ".join(line.split()).rstrip("!?")
        keys = keys_for(s)
        if not keys or written >= a.limit: continue
        hx, hy = rng.gauss(0, 0.06), rng.gauss(0.05, 0.05)
        touches = []
        for k in noisy(keys):
            x, y = KEYS[k]
            if k not in EXACT:
                dice = shift_rng if k == "^" else rng
                spread = a.sigma * PITCH_X * (1.6 if k == "_" else 1)
                x += hx * PITCH_X + dice.gauss(0, spread)
                y += hy * PITCH_Y + dice.gauss(0, a.sigma * PITCH_Y * 0.85)
            touches.append(f"{min(389, max(1, x)):.1f},{min(215, max(1, y)):.1f},{k}")
        f.write(s + "\t" + " ".join(touches) + "\n")
        written += 1
print(f"{a.out}: {written} sentences")
