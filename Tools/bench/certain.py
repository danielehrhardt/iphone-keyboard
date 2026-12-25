#!/usr/bin/env python3
"""Could the lead be luck? certain.py <a> <b>: two results of the same sentences (score.py's files),
drawn again 5,000 times."""
import random, sys
from score import errors, words

def load(path): return dict((l.rstrip("\n").split("\t") + [""])[:2] for l in open(path))

a, b = load(sys.argv[1]), load(sys.argv[2])
rows = [(len(words(k)), *(errors(words(k.lower()), words(x[k].lower())) for x in (a, b))) for k in a if k in b]
def lead(r): return 100 * (sum(x[2] for x in r) - sum(x[1] for x in r)) / sum(x[0] for x in r)
random.seed(1)
draws = sorted(lead(random.choices(rows, k=len(rows))) for _ in range(5000))
print(f"{len(rows)} sentences: {lead(rows):.2f} points better, 95 % between {draws[125]:.2f} and {draws[4874]:.2f}, "
      f"better in {sum(d > 0 for d in draws) / 50:.1f} % of draws")
