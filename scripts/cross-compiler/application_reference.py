"""Independent result models for application benchmark fixtures."""

def district_hot_water_recirculation():
    for weather in range(30):
        supply = [520 + (13 * node + 31 * weather) % 270 for node in range(192)]
        demand = [8 + (11 * node + 5 * (weather // 3)) % 83 for node in range(192)]
        returned = [0] * 192
        for _ in range(22):
            for i, request in enumerate(demand):
                supply[i] = (3 * supply[i] + supply[i - 1] + 4 * (780 - request)) // 8
                returned[i] = (3 * supply[i] + returned[(i + 1) % len(returned)]) // 4
        yield from (sent - back + 900 for sent, back in zip(supply, returned))


def piano_damper_release_energy():
    for performance in range(45):
        amplitudes, deadlines = [0] * 88, [0] * 88
        for tick in range(240):
            attack = (17 * tick + 11 * performance) % 88
            amplitudes[attack] = 370 + (19 * tick + 17 * performance) % 600
            deadlines[attack] = tick + 3 + tick % 17
            pedal = (tick // 7 + performance) % 5
            amplitudes = [
                (level * (7 + pedal) // 13 if tick >= deadline else level * 17 // 19)
                + (amplitudes[i - 12] // 19 if i >= 12 and pedal >= 3 else 0)
                for i, (level, deadline) in enumerate(zip(amplitudes, deadlines))
            ]
            if tick % 6 == 5:
                yield sum(a * (1 + n % 7) for n, a in enumerate(amplitudes))


def elevator_bank_directional_dispatch():
    for shift in range(37):
        fleet = [(0, (19 * car + shift) % 46, False) for car in range(12)]
        for request in range(950):
            time = request // 8
            start = (29 * request + request // 11 + 13 * shift) % 46
            stop = (11 * request + 5 * (request // 7) + shift) % 46
            direction = stop > start
            offers = []
            for index, (ready, floor, previous) in enumerate(fleet):
                empty = abs(start - floor)
                boarding = max(ready, time) + empty
                offers.append((5 * boarding + 2 * empty + 11 * (previous != direction), index, boarding))
            _, chosen, boarding = min(offers)
            fleet[chosen] = (boarding + abs(stop - start) + 3, stop, direction)
            yield boarding - time + 73 * chosen


def pigment_separation_halftone():
    for plate in range(16):
        errors = [0] * 100
        for row in range(86):
            following = [0] * 100
            direction = -1 if row & 1 else 1
            columns = range(97, 1, -1) if direction < 0 else range(2, 98)
            density = 0
            for column in columns:
                tone = 172 + (103 * column + 131 * row + 97 * plate + column * row) % 682
                diff = errors[column]
                adjusted = tone + (diff // 16 if diff >= 0 else -(-diff // 16))
                high = adjusted > 500
                if high:
                    density += 1 + column % 7
                residue = adjusted - (1000 if high else 0)
                errors[column + direction] += 7 * residue
                for shift, weight in ((-1, 3), (0, 5), (1, 1)):
                    following[column + direction * shift] += weight * residue
            errors = following
            yield density


def greenhouse_window_shading():
    for day in range(30):
        curtain = [0] * 96
        minutes = [0] * 96
        for hour in range(112):
            raw = 48 + (hour * 31 + day * 11) % 137
            observed = []
            for bay in range(96):
                shadow = (37 * bay + 7 * (hour // 5) + day * 19) % 77
                measured = raw * (23 + shadow) // 63 if shadow < 28 else raw
                target = (bay + 3 * day) % 37 + 101
                adjustment = int(measured > target + 19) - int(measured < target - 12)
                curtain[bay] = min(4, max(0, curtain[bay] + adjustment))
                observed.append(measured * (8 - curtain[bay]) // 8)
            for bay, center in enumerate(observed):
                if 6 * center + observed[bay - 1] + observed[(bay + 1) % 96] >= 8 * 96:
                    minutes[bay] += 5
        yield from (3 * time + setting for time, setting in zip(minutes, curtain))


def railway_siding_block_occupation():
    for dispatch in range(48):
        clear = [0] * 64
        for train in range(96):
            start = (23 * train + 11 * dispatch) % 61
            arrival = (19 * train + 7 * dispatch) % 37 + train // 7
            reservation = 1 + (29 * train + 5 * dispatch) % 23
            length = 2 + (13 * train + dispatch) % 17
            for block in ((start + p * (1 + train % 4)) % 64 for p in range(length)):
                arrival = max(clear[block], arrival) + 1 + reservation % 4
                clear[block] = arrival + 2 + reservation
            yield arrival
        yield from clear


def courier_depot_shift_gating():
    for cycle in range(33):
        for_depot = []
        for depot in range(64):
            waiting = staff = shipped = 0
            for minute in range(360):
                waiting += (31 * depot + 29 * minute + minute // 17 * cycle) % 91
                staff = max(0, min(6, staff + (waiting > 81) - (waiting < 29)))
                sent = min(waiting, 14 + staff * 6 + depot % 11)
                waiting = min(waiting - sent, 137)
                shipped += sent
            for_depot.append(shipped + 91 * waiting + staff)
        yield from for_depot


def ice_rink_compressor_defrost():
    for week in range(46):
        active = [False] * 32
        throttle = [0] * 32
        thermal = [190 + (17 * i + 11 * week) % 79 for i in range(32)]
        for clock in range(1320):
            power = 0
            baseline = 9 * (clock // 11) + 7 * week
            for circuit, temp in enumerate(thermal):
                if (clock + 23 * circuit) % 137 == 0:
                    throttle[circuit] = 4 + circuit % 7
                if throttle[circuit]:
                    active[circuit] = False
                    throttle[circuit] -= 1
                elif temp > 211 + circuit % 11:
                    active[circuit] = True
                elif temp < 174 + circuit % 7:
                    active[circuit] = False
                thermal[circuit] = temp + 1 + (baseline + circuit) % 7 - active[circuit] * (5 + circuit % 6)
                power += active[circuit] * (83 + circuit) + throttle[circuit] * 9
            if clock % 13 == 12:
                yield power


def warehouse_elevator_pallet_repacking():
    for run in range(36):
        current, rejected, transfer = [0] * 90, [0] * 90, [0] * 90
        capacity = [1078 + (61 * bay + 19 * run) % 642 for bay in range(90)]
        for cargo in range(3810):
            start = (13 * cargo + 19 * (cargo // 7) + 23 * run) % 90
            remaining = 24 + (5 * cargo + 11 * run) % 263
            visits = 0
            for attempt in range(4):
                if not remaining:
                    break
                bay = (start + 11 * attempt) % 90
                accepted = min(remaining, capacity[bay] - current[bay])
                current[bay] += accepted
                transfer[bay] += attempt * accepted
                remaining -= accepted
                visits += 1
            rejected[(start + 11 * visits) % 90] += remaining
            if cargo % 7 == 6:
                current[(37 * cargo + run) % 90] //= 4
        yield from (mass + 5 * overflow + moved for mass, overflow, moved in zip(current, rejected, transfer))


def publisher_serial_pagination_reserve():
    for issue in range(71):
        sales = [0] * 8
        pages = [(17 * page + 13 * issue) % 40 for page in range(64)]
        sections = [(3 * page + 11 * issue) % 8 for page in range(64)]
        for order in range(243):
            section = (67 * order + 19 * issue) % 8
            extent = 7 + (29 * order + 7 * issue) % 37
            bid = 47 + (31 * order + 13 * issue) % 204
            selected = max(
                ((pages[i], i) for i, space in enumerate(sections) if space == section and pages[i] + extent <= 100),
                default=None,
            )
            if selected:
                pages[selected[1]] += extent
                sales[section] += extent * bid
            else:
                sales[section] += bid // 3
        yield from sales


def streetlight_branch_energy_limits():
    for city in range(26):
        loads, levels = [0] * 128, [0] * 128
        reading = [36 + (31 * i + 79 * city) % 144 for i in range(128)]
        for tick in range(217):
            for unit in range(16):
                load = 0
                for i in range(8 * unit, 8 * unit + 8):
                    desired = (reading[i - 1] + reading[i]) // 2
                    up = desired < 100 and load < 182
                    down = desired > 110 or load > 194
                    levels[i] = min(7, max(0, levels[i] + up - down))
                    power = 3 + 5 * levels[i]
                    loads[i] = (7 * loads[i] + 16 * power) // 8
                    load += power
            reading = [36 + (31 * i + 79 * city + 13 * (tick + 1)) % 144 for i in range(128)]
        yield from (9 * amount + level for amount, level in zip(loads, levels))


def airfield_baggage_carousel_batching():
    for schedule in range(31):
        storage, routed, failures = [0] * 85, [0] * 85, [0] * 85
        for flight in range(1910):
            primary = (17 * flight + 5 * (flight // 13) + 11 * schedule) % 85
            backup = (primary + 23) % 85
            packages = 7 + (31 * flight + 13 * schedule) % 147
            if storage[primary] + packages <= 161:
                storage[primary] += packages
            elif storage[backup] + packages <= 161:
                storage[backup] += packages
                routed[primary] += packages
            else:
                failures[primary] += packages
            if flight % 3 == 2:
                storage[(31 * flight + schedule) % 85] //= 3
        yield from (boxes + 3 * reroute + 11 * lost for boxes, reroute, lost in zip(storage, routed, failures))


def rotating_magazine_tool_wear():
    for batch in range(34):
        state, jobs = [0] * 72, [0] * 72
        replaced = [0] * 12
        current, time = batch % 72, 0
        for op in range(2550):
            band = (29 * op + 7 * (op // 11) + 5 * batch) % 12
            depth = 2 + (31 * op + 3 * batch) % 35
            distances = range((band - current) % 12, 72, 12)
            for distance in distances:
                tool = (current + distance) % 72
                if state[tool] + depth < 210:
                    state[tool] += depth
                    jobs[tool] += 1
                    current = tool
                    time += distance + depth
                    break
                state[tool] = 0
                replaced[band] += 1
                time += 23 + distance
        yield from replaced
        yield from (used + age for used, age in zip(jobs, state))
        yield time


def orchard_irrigation_timing():
    for weather in range(36):
        for sector in range(128):
            moisture, valve, water = (19 * sector + 23 * weather) % 213 + 310, 0, 0
            for tick in range(218):
                rain = 17 if (7 * tick + 19 * weather) % 89 < 9 else 0
                valve = max(0, min(5, valve + (moisture < 290) - (moisture > 431)))
                supplied = valve * (3 + sector % 4)
                water += supplied
                moisture += rain + supplied - 2 - (17 * sector + 11 * tick + 5 * weather) % 14
            yield moisture + water * 3 + valve


models = (
    district_hot_water_recirculation,
    piano_damper_release_energy,
    elevator_bank_directional_dispatch,
    pigment_separation_halftone,
    greenhouse_window_shading,
    railway_siding_block_occupation,
    courier_depot_shift_gating,
    ice_rink_compressor_defrost,
    warehouse_elevator_pallet_repacking,
    publisher_serial_pagination_reserve,
    streetlight_branch_energy_limits,
    airfield_baggage_carousel_batching,
    rotating_magazine_tool_wear,
    orchard_irrigation_timing,
)
