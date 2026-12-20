#!/usr/bin/env python3
"""Row-oriented reference for nullable event filtering and dictionary aggregation."""


def rollup():
    checksum = 17
    for page in range(36):
        sums = [0] * 32
        accepted = 0
        for row in range(16384):
            tag = (41 * row + 13 * (row // 31) + 19 * page) % 97
            if not 11 <= tag < 90:
                continue
            family = (97 * row + 13 * (row // 29) + 71 * page) % 32
            amount = (137 * row + 83 * (row // 11) + 41 * page) % 1543
            if family % 7 == 2 or amount % 47 + tag <= 72:
                continue
            accepted += 1
            sums[family] += amount
        for value in [accepted, *sums]:
            checksum = (31 * checksum + value) % 16_777_213
    return checksum


if __name__ == '__main__':
    print(rollup())
