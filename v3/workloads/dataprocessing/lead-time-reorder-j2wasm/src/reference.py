"""Forecast stock and order lots with per-part delivery-date schedules."""

from collections import defaultdict

digest = 17
for scenario in range(53):
    parts = [(51 + (part * 7 + scenario * 31) % 63, 96, defaultdict(int))
             for part in range(32)]
    for day in range(138):
        for part, (stock, average, booked) in enumerate(parts):
            stock += booked.pop(day, 0)
            demand = (11 * day + 19 * part + 7 * scenario + day // 13 * 17) % 21
            if (day + 3 * part + scenario) % 37 < 4:
                demand += 15
            unmet = max(0, demand - stock)
            stock = max(0, stock - demand)
            average = (average * 7 + 8 * demand) // 8
            lead = 2 + (day // 13 + 3 * part + scenario) % 9
            stock_goal = (lead + 2) * average // 8 + 10 + part % 11
            shortfall = stock_goal - stock - sum(booked.values())
            if shortfall > 0:
                ordered = (-(-shortfall // 8)) * 8
                booked[day + lead] += ordered
                digest = (digest * 31 + 7 * ordered + day) % 16777213
            parts[part] = stock, average, booked
            digest = (digest * 31 + 17 * unmet + stock + part) % 16777213
print(digest)
