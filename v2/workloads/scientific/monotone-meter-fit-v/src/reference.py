"""Compute weighted isotonic regression via the interval min-max formula."""

from fractions import Fraction

digest = 17
for meter in range(57):
    weights = [0]
    integral = [0]
    for i in range(40):
        val = 70 + i * (5 + meter % 17) + (37 * i + 13 * meter) % 47 - 23
        count = 1 + (13 * i + 7 * meter) % 12
        weights.append(weights[-1] + count)
        integral.append(integral[-1] + val * count)
    for index in range(40):
        fitted = max(min(Fraction(integral[end] - integral[start], weights[end] - weights[start])
                         for end in range(index + 1, 41)) for start in range(index + 1))
        digest = (digest * 31 + 7 * int(128 * fitted) + 11 * index) % 16777213
print(digest)
