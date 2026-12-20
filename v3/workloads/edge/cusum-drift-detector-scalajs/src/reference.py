"""Detect sustained change from the running minima of cumulative deviations."""

digest = 17
for probe in range(31):
    totals, minimum = [0, 0], [0, 0]
    last = -40
    for i in range(9500):
        regime = (i // 313 + probe * 7) % 11
        offset = 12 + probe % 7 if regime < 4 else -(11 + probe % 7) if regime < 7 else 0
        deviation = offset + (17 * i + 11 * probe + i // 43 * 13) % 23 - 11
        for index, delta in enumerate((deviation - 4, -deviation - 4)):
            totals[index] += delta
            minimum[index] = min(minimum[index], totals[index])
        up, down = (total - least for total, least in zip(totals, minimum))
        if i - last >= 35 and max(up, down) >= 84:
            direction = 1 if up > down else 2
            digest = (digest * 31 + i * 3 + 11 * direction + (up + down) % 17) % 16777213
            minimum = totals.copy()
            last = i
print(digest)
