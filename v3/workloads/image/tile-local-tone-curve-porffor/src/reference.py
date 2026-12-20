#!/usr/bin/env python3
"""Array-of-rows reference for local contrast adjustment."""

from collections import Counter
from itertools import accumulate


def tone_curve():
    checksum = 17
    for frame in range(28):
        rows = [[(111 + 3 * x + 7 * y - (17 * (x // 11) * (y // 9) + 23 * frame) % 89
                  + (19 * x * y + 71 * frame) % 29) % 256 for x in range(64)] for y in range(64)]
        curves = {}
        for tiles_y in range(4):
            for tiles_x in range(4):
                histogram = Counter(v for row in rows[16 * tiles_y:16 * (tiles_y + 1)]
                                    for v in row[16 * tiles_x:16 * (tiles_x + 1)])
                limit = 2 + (4 * tiles_y + tiles_x + frame) % 5
                units = [min(limit, histogram[level]) for level in range(256)]
                overflow = 256 - sum(units)
                curves[tiles_x, tiles_y] = [255 * count // 256 for count in
                                            accumulate(n + (i < overflow) for i, n in enumerate(units))]
        for y, row in enumerate(rows):
            by, dy = divmod(y, 16)
            for x, value in enumerate(row):
                bx, dx = divmod(x, 16)
                weighted = sum(curves[min(3, bx + i), min(3, by + j)][value] * wx * wy
                               for i, wx in enumerate((16 - dx, dx))
                               for j, wy in enumerate((16 - dy, dy)))
                checksum = (31 * checksum + (weighted + 128) // 256) % 16_777_213
    return checksum


if __name__ == '__main__':
    print(tone_curve())
