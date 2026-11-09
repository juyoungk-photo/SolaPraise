"""
compare_boxes.py — where two readers put the same chord.

The app paints a transposed chord over the box it was read in: a box that
is off covers the wrong ink and leaves the old chord showing. The bench
counts what was read, not where, so this compares two `bench-score-ocr
--dump` files: for each chord both read with the same text on the same
chart, how much their boxes overlap.

The reference is the rule-based reader's boxes, which fitted its own ink
glyph by glyph and were checked on the page (check-score-ocr.swift); a
learned reader's boxes should land on the same ink.

    python compare_boxes.py reference.tsv candidate.tsv
"""

import sys
from collections import defaultdict


def load(path):
    reads = defaultdict(list)
    for line in open(path):
        chart, text, x, y, w, h = line.rstrip("\n").split("\t")
        reads[chart].append((text.replace("♭", "b").replace("♯", "#"), float(x), float(y), float(w), float(h)))
    return reads


def iou(a, b):
    ax0, ay0, ax1, ay1 = a[1], a[2], a[1] + a[3], a[2] + a[4]
    bx0, by0, bx1, by1 = b[1], b[2], b[1] + b[3], b[2] + b[4]
    iw = max(0, min(ax1, bx1) - max(ax0, bx0))
    ih = max(0, min(ay1, by1) - max(ay0, by0))
    inter = iw * ih
    union = a[3] * a[4] + b[3] * b[4] - inter
    return inter / union if union > 0 else 0


ref, cand = load(sys.argv[1]), load(sys.argv[2])
scores, worst = [], []
for chart, reads in cand.items():
    pool = list(ref.get(chart, []))
    for r in reads:
        # The same chord: same text, nearest middle, on the same line.
        def centre(p):
            return p[1] + p[3] / 2, p[2] + p[4] / 2
        same = [p for p in pool if p[0] == r[0] and abs(centre(p)[1] - centre(r)[1]) < 0.02
                and abs(centre(p)[0] - centre(r)[0]) < 0.05]
        if not same:
            continue
        best = min(same, key=lambda p: abs(centre(p)[0] - centre(r)[0]))
        s = iou(best, r)
        pool.remove(best)
        scores.append(s)
        worst.append((s, chart, r[0], best, r))
scores.sort()
n = len(scores)
if not n:
    print("no chord read alike by both")
    sys.exit()
print("%d chords read alike by both" % n)
print("IoU median %.2f   10th percentile %.2f   below 0.5: %d" % (scores[n // 2], scores[n // 10],
                                                                 sum(s < 0.5 for s in scores)))
for s, chart, text, a, b in sorted(worst)[:12]:
    print("  %.2f %-12s %-8s ref x%.3f y%.3f w%.3f h%.3f   new x%.3f y%.3f w%.3f h%.3f"
          % (s, chart, text, a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4]))
