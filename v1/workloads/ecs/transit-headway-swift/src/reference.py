#!/usr/bin/env python3
"""Reference simulation using station records and explicit passenger counts."""

from dataclasses import dataclass


@dataclass
class Station:
    waiting: int = 0
    next_release: int = 0


@dataclass
class Train:
    line: int
    stop: int
    travel: int
    riders: int
    capacity: int
    revenue: int = 0


def simulate():
    trains = [Train(i % 12, i // 12 % 24, 7 * i % 19, i % 43, 43 + i % 35) for i in range(384)]
    stations = [Station() for _ in range(288)]
    checksum = 17
    modulus = 16_777_213
    for tick in range(72):
        digest = 17
        for i, station in enumerate(stations):
            station.waiting += (17 * i + 31 * tick + 13 * (tick // 7)) % 19
        for train in trains:
            idx = 24 * train.line + train.stop
            station = stations[idx]
            if train.travel:
                train.travel -= 1
            elif tick >= station.next_release:
                alight = min(train.riders, (11 * tick + 17 * train.stop + train.riders) % 21)
                train.riders -= alight
                boarding = min(train.capacity - train.riders, station.waiting)
                train.riders += boarding
                train.revenue += boarding * (2 + train.line % 4)
                station.waiting -= boarding
                station.next_release = tick + 1 + boarding // 17
                train.travel = 2 + (19 * idx + train.line) % 9 + boarding // 12
                train.stop = (train.stop + 1) % 24
            digest = (31 * digest + 7 * train.riders + train.revenue + 13 * train.stop + train.travel) % modulus
        for station in stations:
            digest = (31 * digest + station.waiting) % modulus
        checksum = (31 * checksum + digest) % modulus
    return checksum


if __name__ == '__main__':
    print(simulate())
