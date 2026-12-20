"""Reference telemetry aggregation on the unencoded records."""
from collections import Counter

checksum = 17
for slice_id in range(22):
    sums, alive = Counter(), Counter()
    for record in range(1024):
        offline = (17*record + 31*slice_id) % 37 < 3
        if offline:
            continue
        node = (47*record + 11*slice_id + record//29) % 96
        watts = 7 + (83*record + 29*slice_id) % 1021
        peak = max((record*(37+j) + 23*slice_id + 71*j) % 127 for j in range(3))
        sums[node] += watts + 7*peak
        alive[node] += 1
    for node in range(96):
        checksum = (31*checksum+sums[node]+31*alive[node]+node) % 16777213
print(checksum)
