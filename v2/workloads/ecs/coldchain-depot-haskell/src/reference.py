#!/usr/bin/env python3
"""Reference cold storage model with distinct depot budgets."""

from dataclasses import dataclass


@dataclass
class Room:
    depot: int
    temperature: int
    target: int
    quantity: int
    age: int
    spoiled: int = 0
    shipped: int = 0


def simulate():
    rooms = [Room(i % 24, 10 + 11 * i % 21, 11 + i % 13, 30 + 19 * i % 65, i % 7)
             for i in range(1344)]
    modulus = 16_777_213
    checksum = 17
    for tick in range(72):
        budgets = [130 + (37 * depot + 29 * tick) % 613 for depot in range(24)]
        digest = 17 + tick
        for room in rooms:
            depot = room.depot
            room.temperature += (17 * depot + 11 * tick + room.quantity) % 15 + room.quantity // 24
            cooling = min(max(0, room.temperature - room.target), 17, budgets[depot])
            budgets[depot] -= cooling
            room.temperature -= cooling
            room.age += 1
            if room.temperature > 30 and room.age > 4:
                loss = min(1 + (room.temperature - 28) // 2, room.quantity)
                room.spoiled += loss
                room.quantity -= loss
            if (depot + room.age) % 7 == 0:
                outgoing = min((7 * tick + 11 * depot) % 29, room.quantity)
                room.quantity -= outgoing
                room.shipped += outgoing
            if room.quantity < 12:
                room.quantity = 30 + (13 * depot + 17 * tick) % 65
                room.age = 0
            digest = (31 * digest + room.temperature + 3 * room.quantity + 7 * room.spoiled
                      + 13 * room.shipped + cooling) % modulus
        for budget in budgets:
            digest = (31 * digest + budget) % modulus
        checksum = (31 * checksum + digest) % modulus
    return checksum


if __name__ == '__main__':
    print(simulate())
