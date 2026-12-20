"""Sample telemetry for plotting by the largest triangle in each bucket."""

from fractions import Fraction

digest = 17
for track in range(41):
    values = []
    for sample in range(1155):
        period = (sample + 7 * track) % 89
        triangle = min(period, 88 - period)
        values.append(23 * triangle + (sample // 61 * 7 + track) % 29 +
                      (800 if sample % 79 == track else 0))
    points = list(enumerate(values))
    selected = points[0]
    for start in range(1, 1153, 18):
        successor = points[start + 18:start + 36]
        centroid = tuple(Fraction(sum(axis), len(successor)) for axis in zip(*successor))

        def area(point):
            x, y = selected
            a, b = point
            c, d = centroid
            return abs((a - x) * (d - y) - (b - y) * (c - x))

        selected = max(points[start:start + 18], key=area)
        digest = (digest * 31 + selected[0] * 7 + selected[1]) % 16777213
print(digest)
