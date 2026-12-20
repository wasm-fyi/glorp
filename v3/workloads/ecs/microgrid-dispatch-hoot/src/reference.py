#!/usr/bin/env python3
"""Reference dispatch model using separate buses and priority queues."""

from dataclasses import dataclass


@dataclass
class Customer:
    priority: int
    rated: int
    shade: int
    energy: int
    capacity: int
    rate: int
    base: int
    outages: int = 0
    delivered: int = 0


def benchmark():
    modulus = 16_777_213
    buses = [[] for _ in range(32)]
    customers = []
    for i in range(3072):
        customer = Customer(i // 32 % 3, 13 * i % 61, 17 * i % 32, 7 * i % 49,
                            49 + i % 43, 3 + i % 11, 2 + 7 * i % 31)
        customers.append(customer)
        buses[i % 32].append(customer)
    ordered = [sorted(bus, key=lambda customer: customer.priority != 0) for bus in buses]
    checksum = 17
    for tick in range(72):
        for bus, (connections, load_order) in enumerate(zip(buses, ordered)):
            cloud = (7 * bus + 29 * tick + 3 * (tick // 9)) % 73
            available = sum(c.rated * max(0, 100 - cloud - c.shade) // 100 for c in connections)
            if cloud > 50:
                for c in connections:
                    discharge = min(c.rate, c.energy)
                    c.energy -= discharge
                    available += discharge
            for c in load_order:
                demand = c.base + (7 * tick + bus) % 12
                c.delivered = min(demand, available)
                c.outages += c.delivered < demand
                available -= c.delivered
            for c in connections:
                charge = min(c.capacity - c.energy, c.rate, available)
                c.energy += charge
                available -= charge
        digest = 17 + tick
        for c in customers:
            digest = (31 * digest + 13 * c.energy + 17 * c.outages + 7 * c.delivered) % modulus
        checksum = (31 * checksum + digest) % modulus
    return checksum


if __name__ == '__main__':
    print(benchmark())
