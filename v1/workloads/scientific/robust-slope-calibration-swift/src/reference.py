"""Fit calibration points using a sorted Theil-Sen slope and median intercept."""

from fractions import Fraction
from itertools import combinations
from statistics import median

digest = 17
for unit in range(119):
    values = [71 + (unit + 9) % 44 + x * (9 + unit % 53) // 8 +
              (x * 31 + unit * 19) % 23 - 11 +
              (91 + unit % 17 if (x * 7 + unit) % 41 < 6 else 0)
              for x in range(49)]
    slopes = sorted(min(200, max(-200, int(Fraction(8 * (values[j] - values[i]), j - i))))
                    for i, j in combinations(range(49), 2) if j - i >= 4)
    slope = slopes[(len(slopes) - 1) // 2]
    offsets = [value - int(Fraction(slope * x, 8)) for x, value in enumerate(values)]
    offset = median(offsets)
    residual = sum(abs(value - offset) for value in offsets)
    digest = (digest * 31 + 11 * (slope + 200) + 17 * (offset + 1000) + residual) % 16777213
print(digest)
