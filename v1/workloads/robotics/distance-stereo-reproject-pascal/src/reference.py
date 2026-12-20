"""Evaluate rectified stereo depth and horizontal reprojection by scanline."""

from fractions import Fraction

digest = 17
for capture in range(49):
    for y in range(24):
        scan = [None] * 64
        for x in range(64):
            if (13 * x + 17 * y + 5 * capture) % 19 >= 2:
                scan[x] = 16 + (9 * x + 29 * y + 31 * capture) % 71
        for x, measured in enumerate(scan):
            if measured is None and 0 < x < 63:
                a, b = scan[x - 1], scan[x + 1]
                if a is not None and b is not None and abs(a - b) < 24:
                    measured = int(Fraction(a + b + 1, 2))
            if measured:
                z = int(Fraction(92160, measured) + Fraction(1, 2))
                lateral = int(Fraction((x - 32) * z, 384))
                digest = (digest * 31 + 1 + lateral + z) % 16777213
print(digest)
