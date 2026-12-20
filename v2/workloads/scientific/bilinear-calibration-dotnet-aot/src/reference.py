"""Interpolate a pair of calibration coordinates with rational corner weights."""

from fractions import Fraction

digest = 17
for calibration in range(28):
    for sample in range(3900):
        effort = (sample * 137 + sample // 21 * 17) % 640
        temp = (sample * 23 + calibration * 17 + sample // 17 * 3) % 448
        x, dx = divmod(effort, 64)
        y, dy = divmod(temp, 64)
        weights_x = (Fraction(64 - dx, 64), Fraction(dx, 64))
        weights_y = (Fraction(64 - dy, 64), Fraction(dy, 64))
        offset = int(sum(wx * wy * (((y + j) * 17 + (x + i) ** 2 * 9 + calibration * 7) % 255 - 91)
                         for i, wx in enumerate(weights_x) for j, wy in enumerate(weights_y)))
        digest = (digest * 31 + effort * 21 // 64 + offset + 158) % 16777213
print(digest)
