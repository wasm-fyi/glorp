from dataclasses import dataclass


@dataclass
class Shipment:
    cargo: int
    destination: int
    urgency: int
    lane: int
    distance: int
    fuel: int
    remaining: int
    rejects: int = 0

    def advance(self, tick):
        if not self.remaining:
            fuel_used = (self.cargo + 3 * self.lane + tick) % 13 + 1
            if fuel_used > self.fuel:
                self.fuel = 91 + self.cargo % 17
            else:
                self.fuel -= fuel_used
                crossing, self.distance = divmod(self.distance + self.urgency + 1, 120)
                self.lane = (self.lane + crossing * (1 + self.urgency % 3)) % 12
        if self.remaining:
            self.remaining -= 1
        elif self.lane == self.destination and self.distance < 16:
            ticket = (tick + self.fuel + self.urgency) % 7
            if ticket < 2:
                self.remaining = 2 + ticket
                self.rejects += 1
            else:
                self.destination = (self.destination + 5) % 12
                self.urgency = (self.urgency + 2) % 9
                self.cargo = (self.cargo * 11 + ticket) % 113 + 1
        return self.distance + 7 * self.lane + 11 * self.rejects + self.cargo + 5 * self.destination


fleet = [Shipment(i * 41 % 113 + 1, i // 7 % 12, i // 11 % 9, i % 12,
                  i * 11 % 111, 83 + i % 79, i % 5) for i in range(3072)]
checksum = 17
for t in range(72):
    phase = 17 + t
    for shipment in fleet:
        phase = (phase * 31 + shipment.advance(t)) % 16777213
    checksum = (checksum * 31 + phase) % 16777213
print(checksum)
