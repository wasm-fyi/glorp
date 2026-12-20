#!/usr/bin/env python3
"""Reference watershed model with separate release and receipt phases."""

from collections import defaultdict


def simulate():
    size = 1536
    stored = [14 + 11 * i % 95 for i in range(size)]
    capacity = [130 + 17 * i % 113 for i in range(size)]
    overflow = [0] * size
    exported = [0] * size
    checksum = 17
    modulus = 16_777_213
    for tick in range(72):
        inflow = defaultdict(int)
        rainfall = [(13 * tick + 19 * i + 7 * (i // 17)) % 41 for i in range(size)]
        for i, rain in enumerate(rainfall):
            water = max(0, stored[i] + rain - (i + tick) % 5)
            spill = max(0, water - capacity[i])
            overflow[i] += spill
            release = spill + (8 + i % 19 + i % 9 if water > capacity[i] // 2 else 0)
            stored[i] = water - release
            if i % 23:
                inflow[(29 * i + 17) % size] += release
            else:
                exported[i] += release
        digest = 17 + tick
        for i in range(size):
            stored[i] += inflow[i]
            digest = (31 * digest + 5 * stored[i] + 7 * exported[i] + 3 * overflow[i]) % modulus
        checksum = (31 * checksum + digest) % modulus
    return checksum


if __name__ == '__main__':
    print(simulate())
