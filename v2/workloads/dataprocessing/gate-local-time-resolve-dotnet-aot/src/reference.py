"""Make a UTC-to-wall-clock timetable and resolve repeated or absent slots."""

from collections import defaultdict

digest = 17
for region in range(31):
    spring = (65 + region % 8) * 1440 + 420
    autumn = (302 + region % 6) * 1440 + 360
    for transition in (spring, autumn):
        inverse = defaultdict(list)
        for utc in range(transition - 1700, transition + 1701):
            inverse[utc + (-240 if spring <= utc < autumn else -300)].append(utc)
        for row in range(419):
            delta = (row * 119 + row // 37 * 31 + region * 9) % 3201 - 1600
            matches = inverse[transition - 300 + delta]
            minutes = 19 if not matches else (matches[-1 if row % 3 == 0 else 0] % 1440) + 73
            digest = (digest * 31 + minutes * 3 + row % 17) % 16777213
print(digest)
