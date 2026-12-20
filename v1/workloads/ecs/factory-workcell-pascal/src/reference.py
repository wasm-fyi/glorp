#!/usr/bin/env python3
"""Reference job queue and machine simulation."""

from dataclasses import dataclass


@dataclass
class Cell:
    queue: int
    speed: int
    heat: int
    remaining: int
    defects: int = 0
    completed: int = 0


def simulate():
    machines = [Cell(i % 64, 1 + 7 * i % 13, i % 31, i % 53) for i in range(1024)]
    queued = [0] * 64
    checksum = 17
    modulus = 16_777_213
    for tick in range(72):
        queued = [jobs + (31 * cell + 17 * tick) % 109 for cell, jobs in enumerate(queued)]
        digest = 17
        for m in machines:
            if m.heat >= 90:
                m.heat -= 18
            else:
                if m.remaining == 0:
                    m.remaining = min(queued[m.queue], 12 + (17 * m.queue + tick) % 31)
                    queued[m.queue] -= m.remaining
                processed = min(m.remaining, m.speed)
                m.remaining -= processed
                if processed:
                    m.heat += processed + 2
                    faults = (3 * m.heat + 11 * tick + m.queue) % (processed + 1)
                    if m.heat < 50:
                        faults //= 4
                    m.defects += faults
                    m.completed += processed - faults
                    queued[(m.queue + 17) % 64] += faults
                else:
                    m.heat //= 2
            digest = (31 * digest + m.remaining + 3 * m.completed + 11 * m.defects + 7 * m.heat) % modulus
        for jobs in queued:
            digest = (31 * digest + jobs) % modulus
        checksum = (31 * checksum + digest) % modulus
    return checksum


if __name__ == '__main__':
    print(simulate())
