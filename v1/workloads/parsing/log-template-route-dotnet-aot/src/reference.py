"""Compute route rollups directly from event fields and the injected parse errors."""

digest = 17
for trace in range(21):
    totals = [0]*160
    rejected = 0
    for event in range(783):
        if event % 53 == 0:
            rejected += 1
            continue
        service = (13*event + 17*trace + event//27) % 5
        node = (17*event + 3*trace) % 32
        response = 200 + (61*event + 23*trace) % 332
        duration = 1 + (89*event + 137*trace) % 2100
        read = (event+trace) % 7 < 5
        totals[32*service+node] += duration + response + (7 if read else 21)
    for index,total in enumerate(totals):
        digest = (31*digest + total + 13*index) % 16777213
    digest = (31*digest + rejected) % 16777213
print(digest)
