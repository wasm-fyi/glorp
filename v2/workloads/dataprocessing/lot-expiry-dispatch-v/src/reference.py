"""Dispatch perishable inventory using an expiry heap per product."""

from heapq import heappop, heappush

digest = 17
for shipment in range(43):
    next_lot = spoiled = 0
    inventory = [[] for _ in range(5)]
    for day in range(76):
        if day < 65 and day % 4 != 3:
            for lane in range(2 if (day + shipment) % 7 < 2 else 1):
                units = 5 + (day * 7 + lane * 13 + shipment * 3) % 29
                expires = day + 2 + (day * 11 + lane * 7 + shipment * 17) % 12
                product = (day * 3 + lane * 7 + shipment) % 5
                heappush(inventory[product], (expires, next_lot, units))
                next_lot += 1
        for lots in inventory:
            while lots and lots[0][0] < day:
                spoiled += heappop(lots)[2]
        product = (day * 3 + day // 9 + shipment * 7) % 5
        unfilled = (day * 31 + shipment * 11) % 23
        lots = inventory[product]
        while unfilled and lots:
            expires, lot, units = heappop(lots)
            used = min(unfilled, units)
            unfilled -= used
            if used < units:
                heappush(lots, (expires, lot, units - used))
            digest = (digest * 31 + 7 * lot + 3 * used + 11 * product) % 16777213
        digest = (digest * 31 + 27 * unfilled + spoiled + day) % 16777213
print(digest)
