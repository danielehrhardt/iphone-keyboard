#!/usr/bin/env python3
"""Word accuracy of typed text: score.py <results.tsv> (intended<TAB>typed per line)."""
import sys

def errors(a, b):
    """Edit distance over words, and the wrong words themselves."""
    d = [[i + j if i * j == 0 else 0 for j in range(len(b) + 1)] for i in range(len(a) + 1)]
    for i in range(1, len(a) + 1):
        for j in range(1, len(b) + 1):
            d[i][j] = min(d[i-1][j] + 1, d[i][j-1] + 1, d[i-1][j-1] + (a[i-1] != b[j-1]))
    return d[len(a)][len(b)]

def words(s): return s.replace(",", " ").replace(".", " ").replace("ß", "ss").split()

if __name__ == "__main__":
    total = wrong = wrong_any_case = perfect = lines = 0
    for line in open(sys.argv[1]):
        want, got = (line.rstrip("\n").split("\t") + [""])[:2]
        w, g = words(want), words(got)
        total += len(w); lines += 1
        e = errors(w, g)
        wrong += e; perfect += e == 0
        wrong_any_case += errors([x.lower() for x in w], [x.lower() for x in g])
    print(f"SCORE {sys.argv[1].split('/')[-1]}: words right {1 - wrong_any_case/total:.4f}, with capitals {1 - wrong/total:.4f}, "
          f"sentences perfect {perfect/lines:.3f}, words {total}")
