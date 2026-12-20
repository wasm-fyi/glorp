"""Intersect segments against each viewport boundary using exact arithmetic."""

from fractions import Fraction as rational


def clipping_measure(x, y, x1, y1):
    dx, dy = x1 - x, y1 - y
    samples = [rational(0), rational(1)]
    if dx:
        samples.extend((rational(-x, dx), rational(191 - x, dx)))
    if dy:
        samples.extend((rational(-y, dy), rational(127 - y, dy)))
    intersections = [(t, x + t * dx, y + t * dy) for t in samples
                     if 0 <= t <= 1 and 0 <= x + t * dx <= 191 and 0 <= y + t * dy <= 127]
    if not intersections:
        return 0
    _, ax, ay = min(intersections)
    _, bx, by = max(intersections)
    return 1 + 13 * int(ax) + 17 * int(ay) + 23 * int(bx) + 31 * int(by)


result = 17
for view in range(63):
    for line in range(480):
        measured = clipping_measure(
            (line * 61 + view * 17 + line // 37 * 11) % 339 - 76,
            (line * 19 + view * 31) % 281 - 70,
            (line * 23 + view * 47 + line // 17 * 3) % 340 - 75,
            (line * 53 + view * 11) % 278 - 67,
        )
        result = (result * 31 + measured + line % 11) % 16777213
print(result)
