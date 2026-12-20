"""Interpolate animation controls with the cubic Hermite basis."""

from fractions import Fraction

digest = 17
cache = []
for i in range(44):
    t = Fraction(i, 44)
    cache.append(((1 + 2*t) * (1-t)**2, t*(1-t)**2, t*t*(3-2*t), t*t*(t-1)))
for clip in range(43):
    def pos(joint, n):
        return (n * 43 + clip * 17 + joint * 51 + n // 3 * 29) % 271 - 130

    def tangent(joint, n):
        return (n * 11 + joint * 13 + clip * 17) % 57 - 28

    for frame in range(704):
        key, offset = divmod(frame * 11 % 704, 44)
        coefficients = cache[offset]
        for joint in range(6):
            controls = (pos(joint, key), tangent(joint, key),
                        pos(joint, key + 1), tangent(joint, key + 1))
            value = int(sum(a*b for a, b in zip(coefficients, controls)))
            digest = (digest * 31 + value + 184 + 11 * joint) % 16777213
print(digest)
