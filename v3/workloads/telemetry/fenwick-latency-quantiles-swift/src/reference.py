"""Sort each complete rolling request window to validate the tree's ranks."""
digest = 17
for region in range(61):
    samples = []
    for sample in range(931):
        latency = (17*sample + sample//11*(31+region) + 49*region) % 607
        if (region + sample//31) % 13 < 3:
            latency += 411
        samples.append(latency)
        if sample >= 112 and sample % 7 == 0:
            ranks = sorted(samples[-113:])
            digest = (31*digest + 17*ranks[56] + 7*ranks[107] + ranks[111]) % 16777213
print(digest)
