#!/usr/bin/env python3
"""Independent result model for glorp's cross-compiler fixtures."""

from bisect import bisect_right
from collections import defaultdict, deque
from functools import lru_cache
from heapq import heappop, heappush
import json


def checksum(values):
    result = 17
    for value in values:
        result = (31 * result + value) % 16_777_213
    return result


def route_grid():
    for batch in range(8):
        distances = [100_000] * 768
        start = batch * 91
        distances[start] = 0
        queue = [(0, start)]
        while queue:
            distance, p = heappop(queue)
            if distance != distances[p]:
                continue
            cost = (97 * p + 11 * batch) % 31
            edges = (
                (p - 1, cost + 1, p % 32 > 0 and cost != 5),
                (p + 1, cost + 3, p % 32 < 31 and cost != 7),
                (p - 32, 3 * cost % 19 + 2, p >= 32 and cost != 11),
                (p + 32, 7 * cost % 23 + 1, p < 736 and cost != 13),
            )
            for other, weight, exists in edges:
                if exists and distance + weight < distances[other]:
                    distances[other] = distance + weight
                    heappush(queue, (distances[other], other))
        yield from distances


def document_edit_path():
    for revision in range(12):
        left = [(8191 * (i // 7) + 131 * i + revision * (i % 43)) % 79 for i in range(320)]
        right = [left[j + 3 * (j // 63)] for j in range(301)]
        right = [(v + j) % 79 if (j + revision) % 11 == 0 else v for j, v in enumerate(right)]
        previous = [(j * 4, b'\x02' * j) for j in range(302)]
        for i, char in enumerate(left, 1):
            row = [(i * 3, b'\x01' * i)]
            for j, other in enumerate(right, 1):
                candidates = (
                    (previous[j - 1], 0 if char == other else 6, 0),
                    (previous[j], 3, 1),
                    (row[-1], 4, 2),
                )
                (cost, script), extra, move = min(candidates, key=lambda c: c[0][0] + c[1])
                row.append((cost + extra, script + bytes([move])))
            previous = row
        cost, script = previous[-1]
        yield cost
        yield from reversed(script)


def telemetry_lzss():
    for batch in range(10):
        data = bytes(
            (199 * i + 143 * batch) % 251 if i % 277 < 11
            else (59 * (i % 19) + 41 * ((i // 19) % 6) + batch) % 251
            for i in range(4096)
        )
        pos = 0
        decoded = bytearray()
        while pos < len(data):
            for length in range(min(31, len(data) - pos), 3, -1):
                match = data.rfind(data[pos:pos + length], max(0, pos - 256), pos + length - 1)
                if match >= 0:
                    yield 256 + length
                    yield pos - match
                    for index in range(match, match + length):
                        decoded.append(decoded[index])
                    pos += length
                    break
            else:
                yield data[pos]
                decoded.append(data[pos])
                pos += 1
        assert decoded == data
        yield from decoded


def image_edge_histogram():
    gx_kernel = (-1, 0, 1, -2, 0, 2, -1, 0, 1)
    gy_kernel = (-1, -2, -1, 0, 0, 0, 1, 2, 1)
    offsets = (1, 128, 129, 127)
    for frame in range(14):
        bitmap = [(x * x + 9 * y + 21 * frame + 71 * (x // 23) * (y // 14)) % 256
                  for y in range(96) for x in range(128)]
        gradient = [0] * len(bitmap)
        orientation = [0] * len(bitmap)
        for y in range(1, 95):
            for x in range(1, 127):
                patch = [bitmap[(y + dy) * 128 + x + dx] for dy in (-1, 0, 1) for dx in (-1, 0, 1)]
                gx = sum(a * b for a, b in zip(patch, gx_kernel))
                gy = sum(a * b for a, b in zip(patch, gy_kernel))
                ax, ay = abs(gx), abs(gy)
                gradient[y * 128 + x] = ax + ay
                orientation[y * 128 + x] = (0 if 2 * ay < ax else 1 if 2 * ax < ay else 2 if gx * gy >= 0 else 3)
        histogram = [0] * 192
        for p, (direction, strength) in enumerate(zip(orientation, gradient)):
            offset = offsets[direction]
            if strength and gradient[p - offset] < strength >= gradient[p + offset]:
                y, x = divmod(p, 128)
                histogram[32 * (y // 16) + 4 * (x // 16) + direction] += strength
        yield from histogram


def warehouse_hash_join():
    for week in range(18):
        dimension = defaultdict(list)
        for row in range(3072):
            key = (853 * row + 149 * (row // 9) + 67 * week) % 2707
            dimension[key].append(((11 * row + week) % 8, (557 * row + 17 * week) % 1909 + 1))
        joined = defaultdict(list)
        for row in range(8192):
            key = (619 * row + 411 * (row // 21) + 107 * week) % 3019
            for grp, price in dimension[key]:
                joined[((row // 63) % 12, grp)].append(price * (17 * row % 23 + 1))
        for region in range(12):
            for grp in range(8):
                values = joined[(region, grp)]
                yield sum(values)
                yield len(values)


def weighted_calendar():
    for calendar in range(60):
        jobs = []
        for row in range(384):
            start = (941 * row + 53 * (row // 17) + 829 * calendar) % 4096
            finish = start + (row * row + 23 * calendar) % 127 + 1
            reward = (127 * row + calendar * (row % 19)) % 281 + 1
            jobs.append((start, finish, reward))
        jobs.sort(key=lambda job: job[1])
        finishes = [job[1] for job in jobs]

        @lru_cache(None)
        def best(count):
            if count == 0:
                return 0, ()
            start, finish, reward = jobs[count - 1]
            skip = best(count - 1)
            subtotal, scheduled = best(bisect_right(finishes, start, hi=count - 1))
            if subtotal + reward > skip[0]:
                return subtotal + reward, (start, finish) + scheduled
            return skip

        value, scheduled = best(len(jobs))
        yield value
        yield from scheduled


def stream_signatures():
    for dictionary in range(16):
        words = [bytes((37 * (word // (offset + 1)) + 53 * (word % (offset + 3)) + offset * dictionary) % 16
                       for offset in range(2 + (word + dictionary) % 8)) for word in range(96)]
        stream = bytearray()
        for segment in range(565):
            prefix = words[(37 * segment + 13 * dictionary) % 96]
            stream.extend(prefix)
            stream.extend(((893 * i + 71 * (i // 7)) // 13) % 16
                          for i in range(segment * 29 + len(prefix), segment * 29 + 29))
        stream = stream[:16384]
        weights = [0] * len(stream)
        for word, pattern in enumerate(words, 1):
            pos = stream.find(pattern)
            while pos >= 0:
                weights[pos + len(pattern) - 1] += word
                pos = stream.find(pattern, pos + 1)
        yield from weights


def terrain_components():
    for season in range(30):
        terrain = [((5 * (x // 9) * (y // 7) + (79 * x + 43 * y + 37 * season) % 53) % 37) // 17
                   for y in range(80) for x in range(120)]
        seen = set()
        for pos, altitude in enumerate(terrain):
            if not altitude or pos in seen:
                continue
            group = {pos}
            queue = deque([pos])
            while queue:
                here = queue.popleft()
                y, x = divmod(here, 120)
                for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                    other = (y + dy) * 120 + x + dx
                    if 0 <= x + dx < 120 and 0 <= y + dy < 80 and terrain[other] == altitude and other not in group:
                        group.add(other)
                        queue.append(other)
            seen.update(group)
            yield pos
            yield len(group)
            yield max(group)


def parcel_radix_dispatch():
    from itertools import groupby
    for depot in range(24):
        parcels = []
        for index in range(2048):
            destination = (index ** 2 + 13 * depot + 17 * (index // 19)) % 113
            service = (13 * index + 7 * depot + index // 37) % 6
            weight = (31 * index + 17 * (index // 13) + 13 * depot) % 983 + 17
            parcels.append(((service, destination), weight))
        parcels.sort(key=lambda parcel: parcel[0])
        for (service, destination), group in groupby(parcels, key=lambda parcel: parcel[0]):
            weights = [weight for _, weight in group]
            yield from weights
            yield 128 * service + destination
            yield sum(weights)


def panorama_seam_carve():
    for frame in range(8):
        grid = [[(x ** 2 + 31 * y + 3 * x * y + 17 * (x // 11) * (y // 9)
                  + frame * (101 + x)) % 256 for x in range(80)] for y in range(64)]
        for width in range(80, 74, -1):
            paths = [(0, ())] * width
            for y, row in enumerate(grid):
                above, below = grid[max(0, y - 1)], grid[min(63, y + 1)]
                next_paths = []
                for x in range(width):
                    energy = (row[min(width - 1, x + 1)] - row[max(0, x - 1)]) ** 2
                    energy += (below[x] - above[x]) ** 2
                    cost, path = min(paths[max(0, x - 1):x + 2], key=lambda item: item[0])
                    next_paths.append((cost + energy, path + (x,)))
                paths = next_paths
            cost, path = min(paths, key=lambda item: item[0])
            yield cost % 16_777_213
            yield from path
            for row, x in zip(grid, path):
                del row[x]
        for row in grid:
            yield from row


def link_graph_rank():
    for crawl in range(8):
        outgoing = [
            [(page // 24) * 24 + (7 * page + 5 * edge + crawl) % 24 if edge < 3
             else (13 * page + 31 * edge ** 2 + edge * (crawl + 47) + 11 * crawl) % 768
             for edge in range((7 * page + page // 11 + 3 * crawl) % 10)]
            for page in range(768)
        ]
        sinks = [page for page, links in enumerate(outgoing) if not links]
        incoming = [[] for _ in outgoing]
        for source, links in enumerate(outgoing):
            for destination in links:
                incoming[destination].append((source, len(links)))
        scores = [10_000] * 768
        for _ in range(36):
            dangling = sum(scores[page] for page in sinks)
            scores = [1300 + (sum(scores[source] // degree for source, degree in edges)
                              + dangling // 768) * 87 // 100 for edges in incoming]
            yield dangling
        yield from scores


def sensor_viterbi():
    for session in range(16):
        states = [(17 * ((state + session) % 8), b'') for state in range(8)]
        for tick in range(1536):
            hidden = (tick // 21 + session + 5 * (tick // 93)) % 8
            observed = (13 * hidden + 5 + (19 * tick + 7 * session) % 11) % 37
            if tick % 19 < 3:
                observed = (31 * tick + 13 * session) % 37
            updated = []
            for state in range(8):
                alternatives = []
                for prior, (cost, path) in enumerate(states):
                    change = (state - prior) % 8
                    alternatives.append((cost + (6 if change == 7 else change ** 2 + 3), path))
                cost, path = min(alternatives, key=lambda entry: entry[0])
                updated.append((cost + (observed - (13 * state + 10) % 37) ** 2, path + bytes([state])))
            states = updated
        cost, path = min(states, key=lambda entry: entry[0])
        yield cost
        yield from reversed(path)


def room_sweep_allocation():
    for day in range(24):
        changes = [0] * 850
        for event in range(1, 2048):
            start = (101 * event + 13 * (event % 17) * day) % 720
            if event % 5 < 2:
                start = 220 + event % 96
            duration = 5 + (19 * event + 11 * day) % 125
            changes[start] += 1
            changes[start + duration] -= 1
        active = 0
        peak = 0
        for delta in changes[:720]:
            active += delta
            peak = max(peak, active)
            yield active
        yield peak


def tile_haar_denoise():
    def truncate_half(value):
        return value // 2 if value >= 0 else -(-value // 2)

    def forward(values):
        pairs = list(zip(values[::2], values[1::2]))
        return ([a + truncate_half(b - a) for a, b in pairs] +
                [b - a for a, b in pairs])

    def inverse(values):
        size = len(values) // 2
        recovered = []
        for average, detail in zip(values[:size], values[size:]):
            first = average - truncate_half(detail)
            recovered.extend((first, first + detail))
        return recovered

    for tile in range(28):
        grid = [[(13 * x + 17 * y + 71 * (x // 9) * (y // 13) + 19 * tile) % 257
                 + (31 * x * y + tile) % 23 for x in range(64)] for y in range(64)]
        for size in (64, 32, 16):
            for row in grid[:size]:
                row[:size] = forward(row[:size])
            for x in range(size):
                transformed = forward([row[x] for row in grid[:size]])
                for y, value in enumerate(transformed):
                    grid[y][x] = value
        for y, row in enumerate(grid):
            for x, value in enumerate(row):
                if max(x, y) >= 8 and abs(value) < 13:
                    row[x] = 0
        for size in (16, 32, 64):
            for x in range(size):
                transformed = inverse([row[x] for row in grid[:size]])
                for y, value in enumerate(transformed):
                    grid[y][x] = value
            for row in grid[:size]:
                row[:size] = inverse(row[:size])
        yield from (value + 1024 for row in grid for value in row)


def inventory_quantiles():
    from bisect import bisect_left, insort
    for region in range(14):
        stock = [1 + (23 * item + 69 * (item // 11) + 7 * region) % 1024 for item in range(3072)]
        ordered = sorted(stock)
        for order in range(3072):
            item = (19 * order + 7 * region) % 3072
            price = stock[item]
            updated = 1 + (5 * price + 39 * (order % 17) + region) % 1024
            stock[item] = updated
            del ordered[bisect_left(ordered, price)]
            insort(ordered, updated)
            if order % 13 == 0:
                yield ordered[(179 * order + 7 * region) % 3072]


def timetable_min_plus():
    def edge(start, stop, snapshot):
        if start == stop:
            return 0
        if (17 * start + 31 * stop + 13 * snapshot) % 97 < 10:
            return 1 + (29 * (64 * start + stop) + 43 * snapshot) % 149
        if stop == (start + 1) % 64:
            return 8 + (start + snapshot) % 23
        return None

    for snapshot in range(16):
        network = [[(stop, cost) for stop in range(64)
                    if (cost := edge(start, stop, snapshot)) is not None]
                   for start in range(64)]
        for start in range(64):
            distances = [8192] * 64
            queue = [(0, start)]
            distances[start] = 0
            while queue:
                distance, stop = heappop(queue)
                if distance != distances[stop]:
                    continue
                for other, cost in network[stop]:
                    if distance + cost < distances[other]:
                        distances[other] = distance + cost
                        heappush(queue, (distances[other], other))
            yield from distances


def label_collation_trie():
    from collections import Counter
    for depot in range(12):
        occurrences = Counter()
        for item in range(512):
            length = 5 + (17 * item + depot) % 8
            label = bytes(
                ((item // 19) * (pos + 7) + 3 * depot) % 16 if pos < 3
                else ((item // 11) * (pos + 7) * 13 + item * (19 + pos) + 5 * depot) % 16
                for pos in range(length)
            )
            prefixes = [label[:size] for size in range(1, length + 1)]
            occurrences.update(prefixes)
            yield from (occurrences[prefix] for prefix in prefixes[:-2])
        yield len(occurrences) + 1


def antenna_beam_calibration():
    for group in range(20):
        targets = [900 + (193 * cell + (cell // 19) * 37 + 79 * group) % 2800 for cell in range(288)]
        diagonals = [15 + (11 * cell + group) % 8 for cell in range(288)]
        neighbors = [[(cell + offset, weight) for offset, weight, condition
                      in ((-1, 2, cell % 24 > 0), (1, 1, cell % 24 < 23),
                          (-24, 3, cell >= 24), (24, 2, cell < 264)) if condition]
                     for cell in range(288)]
        solution = [0] * 288
        for _ in range(40):
            for cell, links in enumerate(neighbors):
                solution[cell] = (32 * targets[cell] + sum(solution[other] * weight for other, weight in links)) // diagonals[cell]
        for cell, links in enumerate(neighbors):
            yield solution[cell]
            yield 256 + 32 * targets[cell] + sum(solution[other] * weight for other, weight in links) - diagonals[cell] * solution[cell]


def font_contour_coverage():
    from fractions import Fraction
    for glyph in range(48):
        points = []
        for vertex in range(20):
            x = 18 + (37 * vertex + 17 * glyph) % 29
            if vertex % 10 >= 5:
                x = 102 - x
            points.append((x, 8 + (73 * vertex + 23 * glyph) % 112))
        edges = [sorted((p, q), key=lambda point: point[1])
                 for contour in (points[:10], points[10:])
                 for p, q in zip(contour, contour[1:] + contour[:1])]
        for row in range(64):
            accum = [0] * 64
            for y in (2 * row, 2 * row + 1):
                crossings = sorted(int(x1 + Fraction((x2 - x1) * (y - y1), y2 - y1))
                                   for (x1, y1), (x2, y2) in edges if y1 <= y < y2)
                for left, right in zip(crossings[::2], crossings[1::2]):
                    for sample in range(left, right):
                        accum[sample // 2] += 1
            yield from accum


def sparse_normal_projection():
    from collections import defaultdict
    for frame in range(18):
        rows = []
        for r in range(640):
            entries = defaultdict(int)
            for j in range(2 + (19 * r + 11 * frame) % 7):
                entries[(17 * r + 23 * j ** 2 + 7 * frame) % 512] += 1 + (13 * r + 29 * j + frame) % 11
            rows.append(entries)
        transpose = [dict() for _ in range(512)]
        for r, entries in enumerate(rows):
            for c, weight in entries.items():
                transpose[c][r] = weight
        estimates = [(97 * c + 19 * frame) % 251 for c in range(512)]
        for _ in range(24):
            measurements = [(1 + r % 5) * sum(weight * estimates[c] for c, weight in entries.items())
                            for r, entries in enumerate(rows)]
            estimates = [((97 * estimates[c] + sum(weight * measurements[r] for r, weight in contributions.items()))
                          // 37 + 17 * c) % 251
                         for c, contributions in enumerate(transpose)]
        yield from estimates
        yield from measurements


def scan_adaptive_threshold():
    from itertools import groupby
    for scan in range(32):
        raster = []
        for y in range(64):
            row = []
            for x in range(96):
                value = 126 + (13 * x + 19 * (y // 11) + 7 * scan) % 113
                if (x + 7 * y + 13 * (scan // 2)) % 31 < 8:
                    value = value // 3 + x * y % 19
                row.append(value)
            raster.append(row)
        for y, row in enumerate(raster):
            classified = []
            for x, pixel in enumerate(row):
                pixels = [value for nearby in raster[max(0, y - 4):y + 5]
                          for value in nearby[max(0, x - 5):x + 6]]
                average = sum(pixels) // len(pixels)
                spread = sum(value * value for value in pixels) // len(pixels) - average ** 2
                classified.append(pixel < average - (18 if spread > 2600 else 9))
            x = 0
            for ink, group in groupby(classified):
                width = sum(1 for _ in group)
                if ink:
                    yield 128 * x + width
                x += width
            yield 16384 + y


def floorplan_box_sweep():
    for floor in range(24):
        boxes = []
        for box in range(1, 1025):
            x = (37 * box + 43 * floor + 17 * (box // 13)) % 256
            y = (79 * box + 11 * floor + 7 * (box % 17)) % 512
            boxes.append((x, -box, y, x + 2 + (13 * box + floor) % 35,
                          y + 2 + (11 * box + 17 * floor) % 50))
        seen = []
        for x, _, y, right, top in sorted(boxes):
            seen = [b for b in seen if b[1] > x]
            overlaps = [(min(right, end) - x) * (min(top, upper) - max(y, bottom))
                        for bottom, end, upper in seen if min(top, upper) > max(y, bottom)]
            yield len(overlaps)
            yield sum(overlaps)
            seen.append((y, right, top))


def device_bin_assignment():
    size = 64
    sink = 2 * size + 1
    for shift in range(22):
        graph = [[] for _ in range(sink + 1)]

        def connect(left, right, fare):
            graph[left].append([right, len(graph[right]), 1, fare])
            graph[right].append([left, len(graph[left]) - 1, 0, -fare])

        for row in range(1, size + 1):
            connect(0, row, 0)
            for col in range(1, size + 1):
                cost = (row - col) ** 2 + (19 * row + 31 * col + 13 * shift) % 103 + (row * col + shift) % 127
                connect(row, size + col, cost)
        for col in range(1, size + 1):
            connect(size + col, sink, 0)

        potentials = [0] * len(graph)
        total = 0
        for _ in range(size):
            queue = [(0, 0)]
            distances = [10 ** 9] * len(graph)
            distances[0] = 0
            parents = [None] * len(graph)
            while queue:
                distance, node = heappop(queue)
                if distance != distances[node]:
                    continue
                for idx, (neighbor, _, capacity, fare) in enumerate(graph[node]):
                    proposal = distance + fare + potentials[node] - potentials[neighbor]
                    if capacity and proposal < distances[neighbor]:
                        distances[neighbor] = proposal
                        parents[neighbor] = node, idx
                        heappush(queue, (proposal, neighbor))
            assert parents[sink] is not None
            for node, distance in enumerate(distances):
                if distance < 10 ** 9:
                    potentials[node] += distance
            node = sink
            while node:
                previous, idx = parents[node]
                _, reverse, _, fare = graph[previous][idx]
                graph[previous][idx][2] = 0
                graph[node][reverse][2] = 1
                total += fare
                node = previous
        yield total


def rainflow_fatigue():
    for sensor in range(32):
        trace = []
        for sample in range(3072):
            phase = sample * (3 + sensor % 5) % 190
            trace.append(768 + min(phase, 190 - phase) * (5 + sample // 317 % 5)
                         + (19 * sample + 71 * sensor) % 143)
        distinct = [trace[0]]
        distinct.extend(value for previous, value in zip(trace, trace[1:]) if value != previous)
        reversals = [distinct[0]] + [b for a, b, c in zip(distinct, distinct[1:], distinct[2:])
                                      if (b - a) * (c - b) < 0]
        stack = []
        histogram = [0] * 144
        for point in reversals:
            stack.append(point)
            while len(stack) >= 4:
                a, b, c, d = stack[-4:]
                count_range = abs(b - c)
                if count_range > min(abs(a - b), abs(c - d)):
                    break
                del stack[-3:-1]
                histogram[count_range // 8] += 2
        if distinct[-1] != stack[-1]:
            stack.append(distinct[-1])
        for a, b in zip(stack, stack[1:]):
            histogram[abs(b - a) // 8] += 1
        yield from histogram


def telemetry_rice_coder():
    for record in range(24):
        samples = [960 + 7 * (i // 48) + i % 48 * (1 + (record + i // 193) % 5)
                   + (11 * i + 31 * record) % (3 + i // 128 % 17) for i in range(1536)]
        encoded_sizes = 0
        deltas = [b - a for a, b in zip([1024] + samples, samples)]
        residuals = [2 * delta if delta >= 0 else -2 * delta - 1 for delta in deltas]
        for start in range(0, len(samples), 48):
            block = residuals[start:start + 48]
            k = 0
            while 96 << k < sum(block):
                k += 1
            encoded_sizes += sum((residual >> k) + 1 + k for residual in block) + 1
        yield encoded_sizes
        yield from (2 * value for value in samples)


def rolling_origin_regression():
    def quot(value, divisor):
        return value // divisor if value >= 0 else -(-value // divisor)

    for channel in range(32):
        window = deque(maxlen=89)
        for t in range(8192):
            x = (37 * t + 13 * channel + 17 * (t // 41)) % 128
            y = 160 + x * (4 + (t // 641 + channel) % 5) + (113 * t + 31 * channel) % 61
            if len(window) > 4:
                n = len(window)
                sx = sum(prior for prior, _ in window)
                sy = sum(measured for _, measured in window)
                variance = n * sum(prior ** 2 for prior, _ in window) - sx ** 2
                covary = n * sum(prior * measured for prior, measured in window) - sx * sy
                slope = quot(4 * covary, variance) if variance else 0
                forecast = sy // n + quot(slope * (x - sx // n), 4)
                yield 31 * abs(y - forecast) + 4 * forecast + 8192
            window.append((x, y))


def road_boundary_hull():
    def cross(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    def distance(a, b):
        return (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2

    for parcel in range(26):
        points = [((89 * point + 31 * parcel) % 1024,
                   (83 * point + 59 * (point // 17) + 23 * parcel) % 1024)
                  for point in range(1, 769)]
        start = min(points)
        hull = [start]
        while True:
            last = hull[-1]
            candidate = points[0] if points[0] != last else points[1]
            for point in points:
                direction = cross(last, candidate, point)
                if direction < 0 or (direction == 0 and distance(last, point) > distance(last, candidate)):
                    candidate = point
            if candidate == start:
                break
            hull.append(candidate)
        yield len(hull)
        yield abs(sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(hull, hull[1:] + hull[:1])))


def elevation_water_retention():
    width, height = 56, 32
    for storm in range(16):
        terrain = [30 + (37 * x + 19 * y + 31 * storm) % 35
                   + (19 * (x // 7) * (y // 5) + 13 * storm) % 107
                   for y in range(height) for x in range(width)]
        levels = [1000] * len(terrain)
        queue = []
        for cell, land in enumerate(terrain):
            y, x = divmod(cell, width)
            if x in (0, width - 1) or y in (0, height - 1):
                levels[cell] = land
                heappush(queue, (land, cell))
        while queue:
            spill, cell = heappop(queue)
            if spill != levels[cell]:
                continue
            y, x = divmod(cell, width)
            for i, j in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if 0 <= i < width and 0 <= j < height:
                    adjacent = j * width + i
                    proposal = max(spill, terrain[adjacent])
                    if proposal < levels[adjacent]:
                        levels[adjacent] = proposal
                        heappush(queue, (proposal, adjacent))
        yield from (level - land for level, land in zip(levels, terrain))


def catalog_heavy_hitters():
    from collections import Counter
    for market in range(24):
        exact = Counter()
        for order in range(19200):
            channel = (31 * order + 9 * (order // 41) + 11 * market) % 89
            if channel < 35:
                sku = (11 * market + 79 * (channel % 3)) % 8192
            elif channel < 51:
                sku = (13 * market + 7 * (channel % 5)) % 8192
            else:
                sku = (83 * order + 31 * (order // 91) + 37 * market) % 8192
            exact[sku] += 1
        for sku, count in sorted(exact.items()):
            if count > 1200:
                yield sku
                yield count
        yield market


def multiplex_walsh_spectrum():
    def walsh(values):
        if len(values) == 1:
            return values
        even = walsh(values[::2])
        odd = walsh(values[1::2])
        return [out for a, b in zip(even, odd) for out in (a + b, a - b)]

    for instrument in range(32):
        power = [0] * 256
        for frame in range(24):
            carriers = [((37 * instrument + 11 * frame + 53 * lane) % 256, 13 + lane ** 2 + frame % 7)
                        for lane in range(1, 9)]
            noise = [(31 * sample + 13 * instrument + 17 * frame) % 61 - 30
                     for sample in range(256)]
            coefficients = walsh(noise)
            for bin_id, amplitude in carriers:
                coefficients[bin_id] += 256 * amplitude
            for bin_id, coefficient in enumerate(coefficients):
                power[bin_id] += abs(coefficient)
        for bin_id in sorted(range(256), key=lambda bin_id: (-power[bin_id], bin_id))[:12]:
            yield bin_id
            yield power[bin_id]


def spares_package_planning():
    for center in range(28):
        plans = {0: (0, ())}
        for pack_kind in range(5):
            size = 11 + (23 * pack_kind + 7 * center) % 43
            fee = size * (4 + pack_kind) + (31 * center + 19 * pack_kind) % 53
            stock = 6 + (17 * center + 23 * pack_kind) % 12
            expanded = {}
            for units, (cost, purchase) in plans.items():
                for count in range(min(stock, (768 - units) // size) + 1):
                    target = units + size * count
                    candidate = (cost + count * fee, (count,) + purchase)
                    if target not in expanded or candidate < expanded[target]:
                        expanded[target] = candidate
            plans = expanded
        for index in range(80):
            requested = 60 + (17 * index + 13 * center) % 654
            found = min((plans[units][0] + 13 * (units - requested), units)
                        for units in range(requested, requested + 25) if units in plans)
            yield from found
            yield from plans[found[1]][1]


def paragraph_line_breaking():
    for document in range(40):
        count = 300 + 47 * document % 85
        margin = 92 + document % 41
        words = [2 + (13 * pos + 7 * document + 19 * (pos // 11)) % 19 for pos in range(count)]
        fees = [(19 * pos + 17 * document) % 79 for pos in range(count)]

        @lru_cache(None)
        def solve(start):
            if start == count:
                return 0, ()
            width = -2
            best = (100_000_000, ())
            for stop in range(start, count):
                width += 2 + words[stop]
                if width > margin:
                    break
                rest, plan = solve(stop + 1)
                score = rest + ((margin - width) ** 3 + fees[stop] if stop + 1 < count else 0)
                if score < best[0]:
                    best = score, (stop + 1 - start,) + plan
            return best

        cost, lines = solve(0)
        yield cost
        yield from lines


def dependency_cycle_index():
    for repository in range(24):
        graph = []
        for vertex in range(512):
            graph.append([(vertex // 32) * 32 + (vertex * (j + 3) + 17 * j + 11 * repository) % 32
                          + (32 if j == 3 and vertex < 480 and (vertex + repository) % 19 == 0 else 0)
                          for j in range(4)])

        stack = []
        active = set()
        discovery = {}
        groups = []

        def visit(vertex):
            discovery[vertex] = low = len(discovery)
            stack.append(vertex)
            active.add(vertex)
            for neighbor in graph[vertex]:
                if neighbor not in discovery:
                    reachable = visit(neighbor)
                    low = min(low, reachable)
                elif neighbor in active:
                    low = min(low, discovery[neighbor])
            if low == discovery[vertex]:
                component = []
                while True:
                    last = stack.pop()
                    active.remove(last)
                    component.append(last)
                    if last == vertex:
                        break
                groups.append((min(component), len(component)))
            return low

        for vertex in range(512):
            if vertex not in discovery:
                visit(vertex)
        for first, size in sorted(groups):
            yield first
            yield size


def snapshot_merge_reconcile():
    for shard in range(32):
        state = {}
        for replica in range(3):
            key = 0
            for index in range(1024):
                key += (29 * index + 13 * shard + 7 * replica) % 4
                revision = 1 + (17 * key + 37 * index + 13 * shard + 23 * replica) % 213
                entry = (13 * key + 19 * index + 31 * replica) % 107
                if (key + 7 * replica + index) % 11 == 0:
                    entry = 0
                if key not in state or revision >= state[key][0]:
                    state[key] = revision, entry
        for key, (revision, entry) in sorted(state.items()):
            if entry:
                yield key
                yield 113 * revision + entry
        yield shard


def point_grid_radius_search():
    for survey in range(28):
        points = [((109 * point + 43 * (point // 37) * survey + 71 * survey) % 1024,
                   (157 * point + 31 * (point // 19) + 37 * survey) % 1024)
                  for point in range(1, 2049)]
        for request in range(160):
            x = (71 * request + 37 * (request // 11) * survey + 17 * survey) % 1024
            y = (193 * request + 47 * (request // 17) + 53 * survey) % 1024
            threshold = (14 + (13 * request + 17 * survey) % 119) ** 2
            matching = [d for a, b in points if (d := (x - a) ** 2 + (y - b) ** 2) <= threshold]
            yield len(matching)
            yield min(matching, default=threshold + 1)


def facility_skyline_envelope():
    for facility in range(30):
        obstruction = [0] * 513
        for item in range(768):
            left = (131 * item + 17 * (item // 29) + 67 * facility) % 512
            right = min(512, left + 2 + (17 * item + 23 * facility) % 57)
            height = 1 + (31 * item + 7 * (item // 17) + 43 * facility) % 256
            for x in range(left, right):
                obstruction[x] = max(obstruction[x], height)
        last = 0
        for x, height in enumerate(obstruction):
            if height != last:
                yield x
                yield height
            last = height
        yield sum(obstruction)


def kinematic_trajectory_resample():
    from bisect import bisect_right
    from itertools import accumulate

    def quot(value, divisor):
        return value // divisor if value >= 0 else -(-value // divisor)

    for shaft in range(36):
        time = list(accumulate(4 + (41 * point + 29 * shaft + 11 * (point // 17)) % 17 for point in range(192)))
        position = [2048 + value for value in accumulate((17 * point + 31 * shaft + 7 * (point // 23)) % 71 - 30
                                                         for point in range(192))]
        changes = [b - a for a, b in zip(position, position[1:])]
        intervals = [b - a for a, b in zip(time, time[1:])]
        tangents = [0]
        for left, right, elapsed, next_elapsed in zip(changes, changes[1:], intervals, intervals[1:]):
            limit = 2 * min(abs(quot(64 * left, elapsed)), abs(quot(64 * right, next_elapsed)))
            guess = quot(64 * (left + right), elapsed + next_elapsed) if left * right > 0 else 0
            tangents.append(max(-limit, min(limit, guess)))
        tangents.append(0)
        filtered = position[0]
        rate = 0
        for tick in range(time[0], time[-1], 3):
            i = bisect_right(time, tick) - 1
            elapsed = intervals[i]
            t = 64 * (tick - time[i]) // elapsed
            square = t ** 2 // 64
            cube = square * t // 64
            coefficients = (64 - 3 * square + 2 * cube, t - 2 * square + cube,
                            3 * square - 2 * cube, cube - square)
            values = (position[i], quot(tangents[i] * elapsed, 64),
                      position[i + 1], quot(tangents[i + 1] * elapsed, 64))
            sample = quot(sum(a * b for a, b in zip(coefficients, values)), 64)
            new_filtered = quot(3 * filtered + sample, 4)
            new_rate = new_filtered - filtered
            yield 8192 + 2 * new_filtered + new_rate - rate
            filtered, rate = new_filtered, new_rate


def mesh_polygon_clip():
    from fractions import Fraction
    for tile in range(28):
        for triangle in range(576):
            polygon = [((173 * triangle + (triangle // 17) * i * 31 + 13 * tile + 137 * i) % 384,
                        (131 * triangle + (triangle // 19) * i * 17 + 43 * tile + 163 * i) % 384)
                       for i in range(3)]
            for axis, cutoff, sign in ((0, 64, 1), (1, 64, 1), (0, 320, -1), (1, 320, -1)):
                edge = []
                for a, b in zip(polygon[-1:] + polygon[:-1], polygon):
                    inside_a = sign * (a[axis] - cutoff) >= 0
                    inside_b = sign * (b[axis] - cutoff) >= 0
                    if inside_a != inside_b:
                        orthogonal = 1 - axis
                        ratio = Fraction(cutoff - a[axis], b[axis] - a[axis])
                        value = a[orthogonal] + int(ratio * (b[orthogonal] - a[orthogonal]))
                        edge.append((cutoff, value) if axis == 0 else (value, cutoff))
                    if inside_b:
                        edge.append(b)
                polygon = edge
            yield len(polygon)
            yield abs(sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(polygon, polygon[1:] + polygon[:1])))


def crew_skill_cover():
    for project in range(48):
        scores = {0: 0}
        for worker in range(57):
            skills = (53 * worker + 31 * project + 173 * (worker // 11)) % 512
            charge = 31 + (71 * worker + 13 * project + 19 * (worker // 5)) % 877
            for covered, cost in list(scores.items()):
                merged = covered | skills
                scores[merged] = min(scores.get(merged, 20000), cost + charge)
        for need in range(512):
            yield min((cost for mask, cost in scores.items() if mask & need == need), default=20000)


def exchange_call_auction():
    for auction in range(32):
        orders = [((37 * order + 31 * (order // 17) + 41 * auction) % 2,
                   60 + (59 * order + 73 * (order // 37) * auction + 19 * auction) % 137,
                   1 + (71 * order + 31 * auction + 37 * (order // 13)) % 105)
                  for order in range(1536)]
        candidates = []
        for limit in range(256):
            ask = sum(shares for side, price, shares in orders if not side and price <= limit)
            bid = sum(shares for side, price, shares in orders if side and price >= limit)
            candidates.append((-min(ask, bid), abs(ask - bid), abs(limit - (119 + auction % 16)), limit))
        negative, _, _, clearing = min(candidates)
        matches = [-negative, -negative]
        yield clearing
        yield -negative
        for order, (side, price, shares) in enumerate(orders):
            eligible = price >= clearing if side else price <= clearing
            if eligible and matches[side]:
                filled = min(matches[side], shares)
                matches[side] -= filled
                yield order
                yield filled


def constraint_color_batching():
    from itertools import count
    for scene in range(32):
        slots = [set() for _ in range(1536)]
        for edge in range(1536):
            first = (71 * edge + 47 * (edge // 11) + 29 * scene) % 1536
            second = (first + 1 + (31 * edge + 17 * scene) % 53) % 1536
            conflicts = slots[first] | slots[second]
            selected = next(color for color in count() if color not in conflicts)
            slots[first].add(selected)
            slots[second].add(selected)
            yield selected


def telemetry_range_envelope():
    for station in range(28):
        samples = [(113 * pos + 73 * (pos // 31) + 19 * station) % 2048 for pos in range(2048)]
        for operation in range(4096):
            if operation % 3 == 0:
                pos = (73 * operation + 19 * station) % 2048
                samples[pos] = (29 * operation + 131 * station + 337 * (operation // 13)) % 2048
            else:
                left = (79 * operation + 89 * station + 189 * (operation // 17)) % 1976
                window = samples[left:left + 2 + (13 * operation + 17 * station) % 71]
                yield max(window)
                yield min(window)


def palette_channel_quantization():
    from collections import Counter
    from itertools import accumulate

    def rgb(value):
        return value // 64, value // 8 % 8, value % 8

    for frame in range(28):
        image = []
        for index in range(4096):
            y, x = divmod(index, 64)
            r = (x // 9 + y // 15 + 31 * frame + index % 5) % 8
            g = (y // 6 + x // 11 + 17 * frame + index % 7) % 8
            b = (x // 11 + y // 13 + 13 * frame + index % 3) % 8
            image.append(64 * r + 8 * g + b)
        hits = Counter(image)
        running = [0] + list(accumulate(hits[i] for i in range(512)))
        groups = [(0, 511)]
        while len(groups) < 16:
            group = max(range(len(groups)), key=lambda i: (running[groups[i][1] + 1] - running[groups[i][0]])
                        * (groups[i][1] - groups[i][0]))
            lo, hi = groups[group]
            threshold = running[hi + 1] - running[lo]
            cut = next((value for value in range(lo, hi - 1)
                        if 2 * (running[value + 1] - running[lo]) >= threshold), hi - 1)
            groups[group] = lo, cut
            groups.append((cut + 1, hi))
        palette = []
        for lo, hi in groups:
            included = [rgb(value) for value in range(lo, hi + 1) for _ in range(hits[value])]
            averages = tuple(sum(channel) // len(included) for channel in zip(*included)) if included else (0, 0, 0)
            palette.append(averages)
            yield 64 * averages[0] + 8 * averages[1] + averages[2]
        lookup = []
        for value in range(512):
            channels = rgb(value)
            lookup.append(min(range(16), key=lambda i: sum(weight * (a - b) ** 2
                                                           for weight, a, b in zip((2, 3, 1), channels, palette[i]))))
        yield from (lookup[pixel] for pixel in image)


def packet_gap_reassembly():
    for stream in range(32):
        delivered = 0
        duplicates = 0
        available = set()
        for fragment in ((73 * item + 31 * stream) % 256 for item in range(256)):
            start = 16 * fragment
            end = min(4096, start + 16 + (17 * fragment + 13 * stream) % 27)
            new = set(range(start, end))
            duplicates += len(available & new)
            available |= new
            previous = delivered
            while delivered in available:
                yield (193 * delivered + 173 * (delivered // 19) + 13 * stream) % 251
                delivered += 1
            yield delivered - previous
        yield delivered
        yield duplicates


def voxel_interior_surface():
    for part in range(24):
        occupied = set()
        for z in range(24):
            for y in range(24):
                for x in range(24):
                    radius = (x - 11) ** 2 + (y - 11) ** 2 + (z - 11) ** 2
                    shell = 31 + part % 11 <= radius < 88 + part % 21
                    noisy = (31 * x + 19 * y + 37 * z + 13 * part) % 97 < 5 and radius < 133
                    channel = (x + part) % 7 == 0 and (y + 2 * part) % 5 == 0
                    if (shell or noisy) and not channel:
                        occupied.add((x, y, z))
        exterior = {(0, 0, 0)}
        queue = [(0, 0, 0)]
        boundary = 0
        for x, y, z in queue:
            for point in ((x - 1, y, z), (x + 1, y, z), (x, y - 1, z),
                          (x, y + 1, z), (x, y, z - 1), (x, y, z + 1)):
                if point in occupied:
                    boundary += 1
                elif point not in exterior and all(0 <= axis < 24 for axis in point):
                    exterior.add(point)
                    queue.append(point)
        yield boundary
        yield len(exterior)
        yield 24 ** 3 - len(exterior) - len(occupied)


def fleet_charge_planning():
    for route in range(32):
        cap = 30 + route % 11
        energy = [2 + (17 * i + 11 * route + 23 * (i // 9)) % 13 for i in range(192)]
        prices = [3 + (31 * i + 23 * route + 17 * (i // 11)) % 113 for i in range(192)]
        best = [0] + [1_000_000] * cap
        for consumption, price in zip(energy, prices):
            cost = 1_000_000
            next_best = [1_000_000] * (cap + 1)
            for current in range(cap + 1):
                cost = min(cost + price, best[current])
                if current >= consumption:
                    next_best[current - consumption] = cost
            best = next_best
        yield min(best)


def render_pass_dependencies():
    for scene in range(32):
        ready = [0]
        elapsed = lambda i: 1 + (19 * i + 31 * (i // 17) + 13 * scene) % 57
        for pass_id in range(1, 1024):
            count = 1 + (31 * pass_id + 11 * scene) % 3
            requirements = [(pass_id * (19 + j) + scene * (13 + 19 * j)
                             + 11 * (pass_id // 31)) % pass_id for j in range(count)]
            ready.append(max(ready[producer] + elapsed(producer) for producer in requirements))
        yield from ready
        yield len(ready)


if __name__ == '__main__':
    import sys
    sys.setrecursionlimit(4000)
    models = (route_grid, document_edit_path, telemetry_lzss, image_edge_histogram,
              warehouse_hash_join, weighted_calendar, stream_signatures, terrain_components,
              parcel_radix_dispatch, panorama_seam_carve, link_graph_rank,
              sensor_viterbi, room_sweep_allocation, tile_haar_denoise, inventory_quantiles,
              timetable_min_plus, label_collation_trie, antenna_beam_calibration, font_contour_coverage,
              sparse_normal_projection, scan_adaptive_threshold, floorplan_box_sweep, device_bin_assignment,
              rainflow_fatigue, telemetry_rice_coder, rolling_origin_regression, road_boundary_hull,
              elevation_water_retention, catalog_heavy_hitters, multiplex_walsh_spectrum, spares_package_planning,
              paragraph_line_breaking, dependency_cycle_index, snapshot_merge_reconcile, point_grid_radius_search,
              facility_skyline_envelope, kinematic_trajectory_resample, mesh_polygon_clip, crew_skill_cover,
              exchange_call_auction, constraint_color_batching, telemetry_range_envelope, palette_channel_quantization,
              packet_gap_reassembly, voxel_interior_surface, fleet_charge_planning, render_pass_dependencies)
    print(json.dumps({fn.__name__.replace('_', '-'): str(checksum(fn())) for fn in models}, indent=2))
