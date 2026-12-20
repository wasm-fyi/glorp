"""Decode pilot-corrected 16-QAM symbols by independent nearest-axis decisions."""

from fractions import Fraction

levels = [-54, -18, 18, 54]
digest = 17
for burst in range(47):
    shift_x, shift_y = burst * 13 % 31 - 15, burst * 17 % 29 - 14
    samples = []
    for i in range(1752):
        label = (57 * i + i // 19 * 37 + 31 * burst) % 16
        x, y = (-54, 54) if i < 32 else (levels[label % 4], levels[label // 4])
        samples.append((x + shift_x + (i * 13 + burst * 17 + i // 11 * 3) % 29 - 14,
                        y + shift_y + (i * 7 + burst * 19 + i // 31 * 3) % 27 - 13))
    correction_x = int(Fraction(sum(x + 54 for x, _ in samples[:32]), 32))
    correction_y = int(Fraction(sum(y - 54 for _, y in samples[:32]), 32))
    for raw_x, raw_y in samples[32:]:
        x, y = raw_x - correction_x, raw_y - correction_y
        column = min(range(4), key=lambda i: abs(x - levels[i]))
        row = min(range(4), key=lambda j: abs(y - levels[j]))
        size = (x - levels[column])**2 + (y - levels[row])**2
        digest = (digest * 31 + (4 * row + column) * 7 + size % 101) % 16777213
print(digest)
