#!/usr/bin/env python3
"""Independent result model for glorp's cross-compiler fixtures."""

from bisect import bisect_left, bisect_right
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
    from bisect import bisect_left, bisect_right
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


def fabric_spanning_tree():
    for district in range(24):
        graph = [[] for _ in range(512)]
        for edge in range(1, 3073):
            a = (31 * edge + 71 * (edge // 19) + 43 * district) % 512
            b = (a + 1 + (173 * edge + 13 * district) % 511) % 512
            if edge <= 512:
                a, b = edge - 1, edge % 512
            w = 1 + (97 * edge + 29 * (edge // 37) + 137 * district) % 256
            graph[a].append((w, b))
            graph[b].append((w, a))
        selected = {0}
        queue = list(graph[0])
        from heapq import heapify
        heapify(queue)
        total = 0
        while queue and len(selected) < 512:
            weight, vertex = heappop(queue)
            if vertex in selected:
                continue
            selected.add(vertex)
            total += weight
            for edge in graph[vertex]:
                if edge[1] not in selected:
                    heappush(queue, edge)
        yield total
        yield len(selected) - 1


def query_predicate_rpn():
    def and3(a, b):
        return False if a is False or b is False else None if a is None or b is None else True

    def or3(a, b):
        return True if a is True or b is True else None if a is None or b is None else False

    operations = (and3, or3)
    for query in range(42):
        matches = missing = 0
        for row in range(4096):
            operands = []
            for field in range(4):
                sample = (row * (53 + 11 * field) + 17 * (row // 19) + 23 * query) % 251
                blank = (row * (31 + 4 * field) + 13 * query) % 37 <= 4
                operands.append(None if blank else sample > 61 + (11 * query + 31 * field) % 119)
            a, b, c, d = operands
            verdict = operations[(query // 2) % 2](operations[query % 2](a, b), operations[1 - query % 2](c, d))
            if verdict is not None:
                verdict = not verdict
            if query % 2 == 0:
                if verdict is not None:
                    verdict = not verdict
            elif verdict is None:
                verdict = False
            if verdict:
                matches += 1
                yield row
            elif verdict is None:
                missing += 1
        yield matches
        yield missing


def audio_polyphase_decimation():
    def quot(value, divisor):
        return value // divisor if value >= 0 else -(-value // divisor)

    taps = []
    for i in range(32):
        span = min(i, 31 - i)
        taps.append(span * (span + 1) * (-1 if span % 6 < 3 and span < 12 else 1))
    for track in range(30):
        signal = [0] * 32
        for i in range(4096):
            p = i * (31 + track % 11) % 1024
            o = (i * (47 + track % 13) + 17 * (i // 79)) % 576
            signal.append(31 * (min(p, 1023 - p) - 256) + 13 * (min(o, 575 - o) - 144)
                          + (157 * i + 13 * track) % 89)
        for i in range(32, len(signal), 4):
            sample = quot(sum(tap * signal[i - j] for j, tap in enumerate(taps)), 256)
            if abs(sample) > 16000:
                sign = 1 if sample > 0 else -1
                sample = sign * (16000 + (abs(sample) - 16000) // 4)
            yield 65536 + sample


def terrain_horizon_energy():
    for latitude in range(24):
        terrain = [[45 + (19 * (x // 5) * (y // 7) + 53 * latitude) % 173
                    + (31 * x + 13 * y + 37 * latitude) % 57 for x in range(64)] for y in range(48)]
        exposed = [[0] * 64 for _ in range(48)]
        for direction, (dx, dy) in enumerate(((1, 0), (-1, 0), (0, 1), (0, -1))):
            slope = 3 + (13 * direction + 19 * latitude) % 27
            for y, row in enumerate(terrain):
                for x, elevation in enumerate(row):
                    a, b = x - dx, y - dy
                    distance = 1
                    while 0 <= a < 64 and 0 <= b < 48:
                        if 16 * (terrain[b][a] - elevation) > slope * distance:
                            break
                        a, b = a - dx, b - dy
                        distance += 1
                    else:
                        exposed[y][x] += 20 + slope
        for row in exposed:
            yield from row


def associative_cache_writeback():
    for trace in range(32):
        tags = [[None] * 4 for _ in range(64)]
        dirty = [[False] * 4 for _ in range(64)]
        trees = [[0, 0, 0] for _ in range(64)]
        misses = flushes = 0
        for request in range(12288):
            row, col = divmod(request, 192)
            block = (row % 12) * 193 + (col // 24) * 31 + 17 * trace
            if col % 7 < 3:
                block = (97 * row + 83 * col + 61 * trace) % 4096
            tag, set_id = divmod(block, 64)
            line_tags, line_dirty, tree = tags[set_id], dirty[set_id], trees[set_id]
            if tag in line_tags:
                chosen = line_tags.index(tag)
            else:
                misses += 1
                branch = tree[0]
                chosen = line_tags.index(None) if None in line_tags else 2 * branch + tree[branch + 1]
                flushes += line_dirty[chosen]
                line_tags[chosen] = tag
                line_dirty[chosen] = False
            line_dirty[chosen] |= (row + 3 * col + trace) % 13 < 4
            branch, leaf = divmod(chosen, 2)
            tree[0] = 1 - branch
            tree[branch + 1] = 1 - leaf
            if request % 199 == 0:
                yield misses
                yield flushes
        yield misses
        yield flushes


def radar_training_window_detect():
    from itertools import groupby
    for sweep in range(32):
        for beam in range(70):
            peak = (29 * beam + 43 * sweep) % 539 + 15
            spectrum = [12 + (131 * bucket + 71 * beam + 13 * (bucket // 17) * sweep) % 83
                        + (340 - 26 * abs(bucket - peak) if abs(bucket - peak) < 8 else 0)
                        + (72 if (19 * bucket + 17 * beam + 13 * sweep) % 113 < 3 else 0)
                        for bucket in range(576)]
            def detected(bucket):
                training = spectrum[bucket - 15:bucket - 2] + spectrum[bucket + 3:bucket + 16]
                return 26 * spectrum[bucket] > 3 * sum(training)
            for shown, interval in groupby(range(15, 561), key=detected):
                if shown:
                    best = max(interval, key=spectrum.__getitem__)
                    yield best
                    yield spectrum[best]
            yield beam


def columnar_run_merge():
    from itertools import groupby
    for day in range(24):
        rows = []
        for run_id in range(16):
            timestamp = (19 * run_id + 13 * day) % 59
            for index in range(256):
                timestamp += (37 * run_id + 97 * index + 71 * day + 13 * (index // 19)) % 9
                rows.append((timestamp, run_id, index, (19 * run_id + 23 * index + 17 * day) % 101 + 1))
        for timestamp, complete in groupby(sorted(rows), key=lambda entry: entry[0]):
            quantity = 0
            for _, run_id, _, amount in complete:
                yield run_id
                quantity += amount
            yield timestamp
            yield quantity


def coverage_distance_transform():
    for district in range(22):
        hubs = [divmod(cell, 64) for cell in range(3072)
                if (97 * cell + 43 * (cell // 29) + 17 * district) % 199 < 4]
        for y in range(48):
            for x in range(64):
                yield min((x - hx) ** 2 + (y - hy) ** 2 for hy, hx in hubs)


def heat_exchanger_diffusion():
    from itertools import product
    geometry = list(product(range(48), repeat=2))
    for experiment in range(18):
        state = {(y, x): 1150 + (19 * x + 31 * y + 37 * experiment) % 630 for y, x in geometry}
        material = {(y, x): 1 + ((x // 7) * (y // 5) + experiment) % 4 for y, x in geometry}
        neighbors = {cell: [(i, j) for i, j in ((cell[0] - 1, cell[1]), (cell[0] + 1, cell[1]),
                                                (cell[0], cell[1] - 1), (cell[0], cell[1] + 1))
                            if (i, j) in state] for cell in geometry}
        for tick in range(32):
            pending = {}
            for y, x in geometry:
                key = y, x
                here = state[key]
                flux = sum((material[key] + material[v]) * (state[v] - here) for v in neighbors[key])
                if x == 0:
                    flux += 3 * (500 - here)
                if x == 47:
                    flux += 3 * (800 - here)
                if y == 0:
                    flux += 2 * (3200 + (tick * experiment + 31 * x) % 440 - here)
                if y == 47:
                    flux += 2 * (2940 + (x * experiment + 17 * tick) % 390 - here)
                pending[key] = here + (flux // 40 if flux >= 0 else -(-flux // 40))
            state = pending
        yield from (state[key] for key in geometry)


def texture_mip_sampler():
    for frame in range(28):
        texture = [[(73 * x + 43 * y + 29 * frame + 67 * (x // 9) * (y // 5)) % 256
                    for x in range(64)] for y in range(64)]
        levels = [texture]
        for size in (32, 16):
            texture = [[(sum(texture[y + dy][x + dx] for dx in (0, 1) for dy in (0, 1)) + 2) // 4
                        for x in range(0, 2 * size, 2)] for y in range(0, 2 * size, 2)]
            levels.append(texture)
        for sample in range(8192):
            level = (13 * sample + 7 * frame + 31 * (sample // 89)) % 3
            texture = levels[level]
            side = len(texture)
            coordinate_x = (sample * (97 + frame % 11) + 71 * (sample // 37) + 19 * frame) % 4096
            coordinate_y = (sample * (59 + frame % 17) + 131 * (sample // 23) + 37 * frame) % 4096
            x, xf = divmod(coordinate_x >> level, 64)
            y, yf = divmod(coordinate_y >> level, 64)
            wx, wy = (64 - xf, xf), (64 - yf, yf)
            interpolated = sum(texture[(y + dy) % side][(x + dx) % side] * wx[dx] * wy[dy]
                               for dx in (0, 1) for dy in (0, 1))
            yield (interpolated + 2048) // 4096


def work_stealing_scheduler():
    for execution in range(28):
        queues = [deque() for _ in range(8)]
        next_task = 1
        starts = stolen = 0
        ready = [0] * 8
        occupied = [0] * 8
        for tick in range(2048):
            if tick % 11 == 0 and next_task < 900:
                queues[(71 * tick + 13 * execution) % 8].append(next_task)
                next_task += 1
            for worker, work in enumerate(queues):
                if tick < ready[worker]:
                    continue
                if work:
                    job = work.pop()
                else:
                    candidates = [queues[(worker + i) % 8] for i in range(1, 8)]
                    victim = next((queue for queue in candidates if len(queue) > 1), None)
                    if victim is None:
                        continue
                    job = victim.popleft()
                    stolen += 1
                duration = 1 + (71 * job + 37 * execution) % 19
                ready[worker] = tick + duration
                occupied[worker] += duration
                starts += 1
                if (31 * job + execution) % 7 < 3 and next_task < 898:
                    work.extend((next_task, next_task + 1))
                    next_task += 2
        yield starts
        yield stolen
        yield from occupied


def netlist_ternary_propagation():
    # Rows and columns are low, high and unknown.
    tables = (
        ((0, 0, 0), (0, 1, 2), (0, 2, 2)),
        ((0, 1, 2), (1, 1, 1), (2, 1, 2)),
        ((0, 1, 2), (1, 0, 2), (2, 2, 2)),
        ((1, 1, 1), (0, 0, 0), (2, 2, 2)),
        ((0, 2, 2), (2, 1, 2), (2, 2, 2)),
    )
    for board in range(24):
        wiring = [((17 * node + 73 * (node // 31) + 19 * board) % node,
                   (71 * node + 31 * (node // 17) + 43 * board) % node,
                   (17 * node + 13 * board) % 5) for node in range(32, 768)]
        previous = [2] * 64
        for pattern in range(96):
            seed = [(13 * node + pattern * (31 + node % 7) + 19 * board) % 43 for node in range(32)]
            values = [2 if value < 7 else value % 2 for value in seed]
            for a, b, op in wiring:
                values.append(tables[op][values[a]][values[b]])
            current = values[704:]
            for index, (old, new) in enumerate(zip(previous, current), start=704):
                if old != new:
                    yield 3 * index + new
            previous = current
            yield pattern


def pipe_network_maxflow():
    for network in range(25):
        residual = [defaultdict(int) for _ in range(48)]

        def connect(a, b, capacity):
            residual[a][b] = capacity
            residual[b][a] = 0

        for node in range(1, 47):
            if node < 13:
                connect(0, node, 6 + (19 * node + 23 * network) % 37)
            if node > 34:
                connect(node, 47, 9 + (43 * node + 11 * network) % 29)
            for target in range(node + 1, 47):
                if (31 * node + 19 * target + 11 * network) % 83 < 11 or target == node + 1:
                    connect(node, target, 1 + (13 * node + 29 * target + 37 * network) % 24)

        def push(node, available, depth):
            if node == 47:
                return available
            for target, capacity in residual[node].items():
                if capacity > 0 and depth[target] == depth[node] + 1:
                    sent = push(target, min(available, capacity), depth)
                    if sent:
                        residual[node][target] -= sent
                        residual[target][node] += sent
                        return sent
            depth[node] = -1
            return 0

        total = 0
        while True:
            depth = [-1] * 48
            depth[0] = 0
            queue = [0]
            for node in queue:
                for target, available in residual[node].items():
                    if available and depth[target] < 0:
                        depth[target] = depth[node] + 1
                        queue.append(target)
            if depth[47] < 0:
                break
            while (flow := push(0, 1000, depth)) > 0:
                total += flow
        yield total


def texture_atlas_placement():
    for atlas in range(12):
        pages = [[0] * 96 for _ in range(4)]
        for sprite in range(120):
            width = 5 + (71 * sprite + 19 * (sprite // 9) + 31 * atlas) % 29
            height = 4 + (31 * sprite + 47 * (sprite // 11) + 17 * atlas) % 31
            options = []
            for i, page in enumerate(pages):
                for orient, (w, h) in enumerate(((width, height), (height, width))):
                    for x in range(0, 97 - w, 4):
                        footprint = page[x:x + w]
                        y = max(footprint)
                        if (top := y + h) <= 384:
                            options.append((top, w * y - sum(footprint), i, orient, x, y, w, h))
            if not options:
                yield 4
                continue
            top, _, page, _, x, y, width, height = min(options)
            yield page
            yield x
            yield y
            yield 64 * width + height
            pages[page][x:x + width] = [top] * width
        yield from map(max, pages)


def time_window_event_join():
    from bisect import bisect_left
    from itertools import accumulate
    for scenario in range(35):
        timestamps = list(accumulate((17 * item + 23 * scenario + 31 * (item // 19)) % 9 for item in range(3072)))
        streams = [[] for _ in range(96)]
        for item, timestamp in enumerate(timestamps):
            streams[(119 * item + 61 * scenario + 31 * (item // 13)) % 96].append(
                (timestamp, 2 + (97 * item + 23 * scenario) % 193))
        indexed = [(tuple(t for t, _ in stream), [0] + list(accumulate(a for _, a in stream))) for stream in streams]
        query_time = 0
        for query in range(2048):
            query_time += (29 * query + 47 * scenario + 13 * (query // 17)) % 13
            code = (71 * query + 41 * (query // 9) + 131 * scenario) % 96
            times, sums = indexed[code]
            lo, hi = bisect_left(times, query_time - 35), bisect_right(times, query_time + 15)
            yield hi - lo
            yield sums[hi] - sums[lo]


def document_suffix_index():
    for document in range(26):
        stream = bytes((31 * pos + 19 * (pos // 13) + document * (pos % 37)) % 8 for pos in range(1440))
        for query in range(512):
            origin = (71 * query + 29 * document) % 1384
            length = 3 + (31 * query + 21 * document) % 53
            pattern = bytearray(stream[origin:origin + length])
            if query % 3 == 0:
                middle = length // 2
                pattern[middle] = (pattern[middle] + 3) % 8
            lo, hi = 0, length + 1
            while hi - lo > 1:
                mid = (lo + hi) // 2
                if pattern[:mid] in stream:
                    lo = mid
                else:
                    hi = mid
            yield lo


def catalog_cooccurrence_ranking():
    from collections import Counter
    from itertools import combinations
    for period in range(22):
        neighbors = [Counter() for _ in range(128)]
        for transaction in range(640):
            family = (71 * transaction + 13 * (transaction // 17) + 41 * period) % 16
            size = 4 + (19 * transaction + 31 * period) % 9
            basket = [(97 * transaction + 71 * item + 19 * period) % 128 if item % 4 == 0
                      else family * 8 + (transaction * (7 + item) + 13 * (item // 3) + 19 * period) % 8
                      for item in range(size)]
            for a, b in combinations(basket, 2):
                if a != b:
                    neighbors[a][b] += 1
                    neighbors[b][a] += 1
        for pairs in neighbors:
            for item in sorted(range(128), key=lambda item: (-pairs[item], item))[:6]:
                yield item
                yield pairs[item]


def subpixel_depth_raster():
    def determinant(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    for render in range(16):
        buffer = {}
        for triangle in range(160):
            x0 = (97 * triangle + 59 * render) % 190
            y0 = (43 * triangle + 71 * render) % 190
            a = x0, y0, 32 + (71 * triangle + 31 * render) % 919
            b = (x0 + 3 + (31 * triangle + 17 * render) % 34,
                 y0 + (83 * triangle + 13 * render) % 39, 32 + (59 * triangle + 53 * render) % 919)
            c = (x0 + (71 * triangle + 19 * render) % 37,
                 y0 + 3 + (59 * triangle + 29 * render) % 32, 32 + (131 * triangle + 13 * render) % 919)
            area = determinant(a, b, c)
            if not area:
                continue
            vertices = (a, b, c)
            sign = 1 if area > 0 else -1
            for y in range(y0 // 4, min(48, (max(v[1] for v in vertices) - 2) // 4 + 1)):
                for x in range(x0 // 4, min(48, (max(v[0] for v in vertices) - 2) // 4 + 1)):
                    point = 4 * x + 2, 4 * y + 2
                    weights = [sign * determinant(u, v, point) for u, v in ((b, c), (c, a), (a, b))]
                    if min(weights) >= 0:
                        depth = sum(vertex[2] * weight for vertex, weight in zip(vertices, weights)) // abs(area)
                        index = y * 48 + x
                        if index not in buffer or depth < buffer[index][0]:
                            buffer[index] = depth, 1 + (31 * triangle + 17 * render) % 79
        for index, (depth, material) in sorted(buffer.items()):
            yield index
            yield material * 1024 + depth


def video_block_motion_search():
    for pair in range(18):
        first = [[(97 * x + 131 * y + 43 * (x // 9) * (y // 7) + 19 * pair) % 256
                  for x in range(64)] for y in range(48)]
        second = [[(first[(y + 3 * (y // 17) - pair % 7 - 1) % 48]
                          [(x + 2 * (x // 21) - pair % 5 - 1) % 64]
                    + (17 * (64 * y + x) + 19 * pair) % 7) % 256
                   for x in range(64)] for y in range(48)]
        for y in range(4, 36, 8):
            for x in range(4, 52, 8):
                target = [row[x:x + 8] for row in second[y:y + 8]]
                scores = []
                for dy in range(-4, 5):
                    for dx in range(-4, 5):
                        patch = [row[x + dx:x + dx + 8] for row in first[y + dy:y + dy + 8]]
                        sad = sum(abs(a - b) for src, dst in zip(patch, target) for a, b in zip(src, dst))
                        scores.append(17 * sad + dx * dx + dy * dy)
                index = min(range(81), key=scores.__getitem__)
                yield index
                yield scores[index]


def morphological_mask_cleanup():
    domain = {(x, y) for x in range(64) for y in range(64)}
    plus = ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1))
    for frame in range(25):
        mask = {(x, y) for x, y in domain
                if (((x // 9) * (y // 7) + frame * (y // 11) + 3 * x + 5 * y) % 47 < 18
                    or ((x + y + frame) % 16 < 10 and (x + 3 * y + frame) % 37 < 25))
                != ((13 * x + 19 * y + 17 * frame) % 61 < 4)}
        for phase in range(4):
            aggregation = all if phase in (0, 3) else any
            mask = {(x, y) for x, y in domain if aggregation((x + dx, y + dy) in mask for dx, dy in plus)}
        for y in range(64):
            row = [(x, y) in mask for x in range(64)]
            runs = sum(current and not prev for current, prev in zip(row, [False, *row]))
            yield 65 * runs + sum(row)


def cluster_centroid_refinement():
    for survey in range(22):
        points = []
        for index in range(1024):
            mode = (113 * index + 17 * survey) % 12
            points.append((31 * mode + (97 * index + 71 * (index // 17) + 13 * survey) % 97,
                           23 * mode + (113 * index + 31 * (index // 13) + 37 * survey) % 113,
                           (29 * mode + 17 * (index // 31)) % 200 + (29 * index + 31 * survey) % 107))
        centroids = [points[(59 * cluster + 11 * survey) % 1024] for cluster in range(12)]
        for _ in range(14):
            clusters = [[] for _ in centroids]
            error = 0
            for point in points:
                distances = [sum((a - b) ** 2 for a, b in zip(point, center)) for center in centroids]
                group = min(range(12), key=distances.__getitem__)
                clusters[group].append(point)
                error += distances[group]
            centroids = [tuple(sum(axis) // len(points) for axis in zip(*points)) if points else old
                         for points, old in zip(clusters, centroids)]
            yield error
        for (x, y, z), points in zip(centroids, clusters):
            yield 11 * x + 17 * y + 23 * z
            yield len(points)


def decision_forest_inference():
    for scenario in range(22):
        trees = []
        for tree in range(24):
            nodes = [((19 * tree + 31 * node + 13 * scenario) % 16,
                      80 + (97 * (tree * 31 + node) + 83 * scenario + 31 * ((tree * 31 + node) // 17)) % 364,
                      (71 * tree + 59 * node + 43 * scenario) % 2)
                     for node in range(31)]
            leaves = [(13 * (tree * 32 + leaf) + 17 * ((tree * 32 + leaf) // 19) + 19 * scenario) % 8
                      for leaf in range(32)]
            trees.append((nodes, leaves, 1 + tree % 4))
        for observation in range(1024):
            values = [None if (31 * observation + 37 * field + 23 * scenario) % 43 < 8 else
                      (observation * (13 + 17 * field) + 31 * scenario + 19 * (observation // 23)) % 512
                      for field in range(16)]
            votes = [0] * 8
            for nodes, leaves, weight in trees:
                node = 0
                for _ in range(5):
                    field, threshold, missing = nodes[node]
                    direction = missing if values[field] is None else values[field] > threshold
                    node = 2 * node + 1 + direction
                votes[leaves[node - 31]] += weight
            winner = max(range(8), key=votes.__getitem__)
            yield 128 * winner + votes[winner]


def supply_bill_materials():
    for forecast in range(40):
        required = {item:20 + (71 * item + 31 * forecast) % 127 for item in range(464, 512)}
        purchased = [0] * 512
        for item in reversed(range(512)):
            missing = required.get(item, 0) - (31 * item + 17 * (item // 19) + 43 * forecast) % 93
            if missing <= 0:
                continue
            lot_size = 3 + (13 * item + 11 * forecast) % 41
            shipment = missing + (-missing % lot_size)
            purchased[item] = shipment % 1_000_003
            if item:
                for requirement in range(1 + (97 * item + 31 * forecast) % 5):
                    component = (item * (17 + 31 * requirement) + 19 * forecast + 7 * (item // 11)) % item
                    quantity = (1 + (31 * item + 7 * requirement + forecast) % 5) * shipment
                    required[component] = min(8_000_000, required.get(component, 0) + quantity)
        yield from purchased


def warehouse_pick_route():
    for wave in range(18):
        points = [((31 * item + 71 * (item // 9) + 17 * wave) % 171,
                   (19 * item + 97 * (item // 11) + 31 * wave) % 147)
                  for item in range(88)]
        distances = [[abs(ax - bx) + abs(ay - by) for bx, by in points] for ax, ay in points]
        route = [0]
        unused = set(range(1, 88))
        while unused:
            target = min(unused, key=lambda item: (distances[route[-1]][item], item))
            route.append(target)
            unused.remove(target)

        def saving(i, j):
            a, b, c, d = route[i], route[i + 1], route[j], route[(j + 1) % 88]
            return distances[a][b] + distances[c][d] - distances[a][c] - distances[b][d]

        for _ in range(64):
            swap = next(((i + 1, j + 1) for i in range(86) for j in range(i + 2, 88) if saving(i, j) > 0), None)
            if swap is None:
                break
            lo, hi = swap
            route[lo:hi] = reversed(route[lo:hi])
        yield from route
        yield sum(distances[a][b] for a, b in zip(route, route[1:] + route[:1]))


def telemetry_prefix_code():
    from collections import Counter
    for segment in range(30):
        source = [(3 * i + 11 * segment + 17 * (i // 13)) % 19 if i % 7 < 4
                  else (71 * i + 17 * segment + 13 * (i // 19)) % 64 for i in range(1024)]
        counts = Counter(source)
        queue = []
        for symbol, weight in counts.items():
            heappush(queue, (weight, symbol))
        next_id = 64
        cost = 0
        while len(queue) > 1:
            first, _ = heappop(queue)
            second, _ = heappop(queue)
            cost += first + second
            heappush(queue, (first + second, next_id))
            next_id += 1
        yield from source
        yield cost


def pareto_resource_selection():
    for scenario in range(38):
        options = [((47 * item + 31 * (item // 19) + 53 * scenario) % 128,
                    (13 * item + 17 * (item // 29) + 79 * scenario) % 128,
                    (37 * item + 13 * (item // 11) + 43 * scenario) % 256) for item in range(1, 1025)]
        front = []
        for option in sorted(set(options)):
            price, delay, watts = option
            if not any(p <= price and d <= delay and w <= watts for p, d, w in front):
                front.append(option)
        accepted = set(front)
        for item, (price, delay, watts) in enumerate(options, start=1):
            if (price, delay, watts) in accepted:
                yield item
                yield 256 * delay + watts
        yield scenario


def tiled_matrix_accumulation():
    for run in range(18):
        left = [[(47 * row + 71 * col + 31 * (row // 7) * (col // 11) + 19 * run) % 117 - 57
                 for col in range(64)] for row in range(48)]
        right = [[(71 * row + 31 * col + 19 * (row // 9) * (col // 7) + 31 * run) % 117 - 57
                  for col in range(64)] for row in range(48)]
        for vector in left:
            output = [sum(x * y for x, y in zip(vector, other)) for other in right]
            yield max(map(abs, output))
            yield sum(output) + 11_000_000


def geofence_union_area():
    for zone in range(30):
        occupied = set()
        for item in range(512):
            left = (73 * item + 47 * (item // 17) + 37 * zone) % 256
            lower = (31 * item + 13 * (item // 19) + 71 * zone) % 192
            right = min(256, left + 1 + (19 * item + 17 * zone) % 27)
            upper = min(192, lower + 1 + (83 * item + 41 * zone) % 19)
            occupied.update((x, y) for x in range(left, right) for y in range(lower, upper))
        yield len(occupied)
        yield sum((x + dx, y + dy) not in occupied for x, y in occupied
                  for dx, dy in ((0, -1), (0, 1), (1, 0), (-1, 0)))


def image_row_predictor_selection():
    def predictor(mode, a, b, c):
        target = a + b - c
        nearest = min((a, b, c), key=lambda value: abs(value - target))
        return (0, a, b, (a + b) // 2, nearest)[mode]

    for frame in range(24):
        raster = [[(13 * x + 7 * y + 17 * frame) % 256 if (x // 16 + y // 17 + frame) % 3 == 0
                   else (31 * x + 43 * y + 71 * (x // 9) * (y // 7) + 41 * frame) % 256
                   for x in range(64)] for y in range(64)]
        prior = [0] * 64
        for row in raster:
            costs = [0] * 5
            for a, b, c, pixel in zip([0, *row], prior, [0, *prior], row):
                for mode in range(5):
                    error = (pixel - predictor(mode, a, b, c)) % 256
                    costs[mode] += min(error, 256 - error)
            yield min(range(5), key=costs.__getitem__)
            prior = row
        for row in raster:
            yield from row


def column_patched_bitpacking():
    for page in range(32):
        values = [(73 * pos + 97 * page + 191 * (pos // 31)) % (31 + 29 * ((pos // 128 + page) % 13))
                  + (5300 + (131 * pos + 173 * page) % 32768 if (31 * pos + 13 * page) % 97 < 4 else 0)
                  for pos in range(2048)]
        bit_count = 0
        exceptions = 0
        for i in range(0, 2048, 64):
            widths = sorted(value.bit_length() for value in values[i:i + 64])
            width = widths[55]
            bit_count += 64 * width
            exceptions += sum(used > width for used in widths)
        yield bit_count
        yield exceptions
        yield from values


def robot_arm_waypoint_follow():
    sin24 = (0, 265, 512, 724, 887, 989, 1024, 989, 887, 724, 512, 265,
             0, -265, -512, -724, -887, -989, -1024, -989, -887, -724, -512, -265)
    def positions(angles):
        cumulative = (angles[0], angles[0] + angles[1], sum(angles))
        coords = [sum(length * sin24[(angle + offset) % 24] for length, angle in zip((83, 61, 43), cumulative))
                  for offset in (6, 0)]
        return tuple(v // 1024 if v >= 0 else -(-v // 1024) for v in coords)

    for cell in range(34):
        pose = [0, 0, 0]
        for waypoint in range(160):
            target = ((71 * waypoint + 19 * (waypoint // 17) + 83 * cell) % 273 - 136,
                      (119 * waypoint + 31 * (waypoint // 11) + 53 * cell) % 273 - 136)
            def error(angles):
                return sum((a - b) ** 2 for a, b in zip(positions(angles), target))
            for _ in range(9):
                best = (error(pose), pose)
                for joint in range(3):
                    for move in (-1, 1):
                        candidate = pose.copy()
                        candidate[joint] = (candidate[joint] + move) % 24
                        cost = error(candidate) + 1
                        if cost < best[0]:
                            best = cost, candidate
                if best[1] == pose:
                    break
                pose = best[1]
            yield 576 * pose[0] + 24 * pose[1] + pose[2]
            yield error(pose)


def document_window_keyword_cover():
    from collections import Counter
    for volume in range(26):
        terms = [(23 * pos + 73 * (pos // 11) + 19 * volume + (pos // 91) * volume) % 64
                 for pos in range(2048)]
        occurrences = [[] for _ in range(64)]
        for i, term in enumerate(terms):
            occurrences[term].append(i)
        for request in range(80):
            required = Counter((137 * request + 71 * keyword + 31 * (keyword // 3) + 97 * volume) % 64
                               for keyword in range(5 + request % 11))
            best = 2049, 2048
            for start, term in enumerate(terms):
                if term not in required:
                    continue
                end = start
                for word, needed in required.items():
                    indexes = occurrences[word]
                    target = bisect_left(indexes, start) + needed - 1
                    if target >= len(indexes):
                        break
                    end = max(end, indexes[target])
                else:
                    best = min(best, (end - start + 1, start))
            yield best[1]
            yield best[0]


def sliding_counting_filter():
    from collections import Counter
    for site in range(30):
        window = deque()
        exact = Counter()
        hashes = Counter()
        predicted = duplicate = false_positive = 0

        def projections(device):
            return ((73 * device + 31 * (device // 13) + 29 * site) % 1024,
                    (19 * device + 47 * (device // 31) + 17 * site) % 1024,
                    (47 * device + 73 * (device // 11) + 13 * site) % 1024)

        for packet in range(8192):
            if len(window) == 384:
                prior = window.popleft()
                exact[prior] -= 1
                hashes.subtract(projections(prior))
            device = (193 * packet + 71 * (packet // 17) + 83 * site) % 4096
            if (71 * packet + 29 * site) % 83 < 34:
                device = (53 * packet + 71 * (packet // 23) + 17 * site) % 384
            projected = projections(device)
            exists = exact[device] > 0
            would_hit = all(hashes[value] > 0 for value in projected)
            predicted += would_hit
            duplicate += exists
            false_positive += would_hit and not exists
            window.append(device)
            exact[device] += 1
            hashes.update(projected)
            if packet % 67 == 0:
                yield predicted
                yield duplicate
                yield false_positive
        yield predicted
        yield duplicate
        yield false_positive


def preemptive_ticket_dispatch():
    for desk in range(34):
        queues = [deque() for _ in range(8)]
        next_id = 1
        finished = waiting = 0
        for tick in range(4880):
            if (19 * tick + 17 * desk) % 13 < 4:
                tier = (71 * next_id + 53 * (next_id // 17) + 31 * desk) % 8
                queues[tier].append([next_id, tick, 1 + (43 * next_id + 17 * desk) % 13, 0])
                next_id += 1
            for tier in range(7, 0, -1):
                if queues[tier] and tick - queues[tier][0][1] > 240 - 17 * tier:
                    ticket = queues[tier].popleft()
                    ticket[3] += 1
                    queues[tier - 1].append(ticket)
            for queue in queues:
                if not queue:
                    continue
                ticket = queue.popleft()
                ticket[2] -= 1
                if ticket[2]:
                    queue.append(ticket)
                else:
                    finished += 1
                    waiting += tick - ticket[1]
                    yield ticket[0]
                    yield ticket[3]
                break
        yield finished
        yield waiting


def inverted_posting_rank_select():
    from bisect import insort
    for index in range(32):
        documents = [doc for doc in range(6144) if (83 * doc + 193 * (doc // 17) + 71 * index) % 109 < 37]
        for query in range(3072):
            doc = (193 * query + 83 * (query // 71) + 137 * index) % 6144
            if query % 4 == 1:
                position = bisect_left(documents, doc)
                if position < len(documents) and documents[position] == doc:
                    del documents[position]
                else:
                    insort(documents, doc)
            elif query % 4 == 2:
                yield documents[(181 * query + 173 * index) % len(documents)]
            else:
                yield bisect_left(documents, doc)
        yield len(documents)


def vision_convolution_inference():
    for image in range(24):
        tensor = [[[(71 * x + 43 * y + 11 * (x // 7) * (y // 5) + 37 * image + 53 * channel) % 127 - 63
                    for channel in range(3)] for x in range(24)] for y in range(24)]
        kernel = [(19 * i + 3 * image + 7 * (i // 17)) % 17 - 8 for i in range(162)]
        convolution = []
        for y in range(22):
            row = []
            for x in range(22):
                outputs = []
                for group in range(6):
                    weighted = (71 * group + 31 * image) % 256 - 128
                    for dy in range(3):
                        for dx in range(3):
                            weighted += sum(tensor[y + dy][x + dx][channel]
                                            * kernel[27 * group + 9 * channel + 3 * dy + dx]
                                            for channel in range(group % 2, 3, 2))
                    outputs.append(min(255, max(0, weighted // 16)))
                row.append(outputs)
            convolution.append(row)
        for y in range(0, 22, 2):
            for x in range(0, 22, 2):
                features = [convolution[y + dy][x + dx] for dy in (0, 1) for dx in (0, 1)]
                yield from map(max, zip(*features))


def route_prefix_longest_match():
    for zone in range(32):
        prefixes = [dict() for _ in range(17)]
        for entry in range(432):
            address = (9337 * entry + 9871 * (entry // 17) + 9677 * zone) % 65536
            length = 3 + (37 * entry + 19 * (entry // 23) + 13 * zone) % 14
            prefixes[length][address >> (16 - length)] = 1 + (113 * entry + 71 * zone) % 251
        for query in range(3072):
            address = (9311 * query + 673 * (query // 19) + 397 * zone) % 65536
            for length in range(16, 0, -1):
                gateway = prefixes[length].get(address >> (16 - length))
                if gateway is not None:
                    yield 32 * gateway + length
                    break
            else:
                yield 0


def sparse_bandwidth_reorder():
    for mesh in range(24):
        adjacency = [[] for _ in range(384)]
        edges = []
        for vertex in range(384):
            for side in range(3):
                destination = ((vertex + 1) if side == 0 else
                               vertex + 1 + (vertex * (side + 7) + 13 * mesh + 17 * side) % 79) % 384
                adjacency[vertex].append(destination)
                adjacency[destination].append(vertex)
                edges.append((vertex, destination))
        degree = [len(edges_at) for edges_at in adjacency]
        root = min(range(384), key=degree.__getitem__)
        order = [root]
        seen = {root}
        for vertex in order:
            additions = sorted(set(adjacency[vertex]) - seen, key=lambda item: (degree[item], item))
            order.extend(additions)
            seen.update(additions)
        positions = {vertex: i for i, vertex in enumerate(order)}
        differences = [abs(positions[a] - positions[b]) for a, b in edges]
        yield max(abs(a - b) for a, b in edges)
        yield max(differences)
        yield 2 * sum(differences)


def sensor_alarm_hysteresis():
    for installation in range(28):
        calibration = [100 + (97 * station + 71 * installation) % 281 for station in range(64)]
        smoothed = calibration[:]
        modes = [0] * 64
        held = [0] * 64
        failures = [0] * 64
        for t in range(768):
            for station, center in enumerate(calibration):
                if (47 * station + 37 * installation + 31 * t) % 87 < 3:
                    failures[station] += 1
                    continue
                phase = (17 * t + 31 * station + 71 * installation) % 157
                sample = center + (71 * t + 19 * (t // 27) + 31 * station) % 67 - 31
                if phase > 91:
                    sample += 81 + (13 * phase + 17 * station) % 61
                value = (3 * smoothed[station] + sample) // 4
                smoothed[station] = value
                previous = modes[station]
                difference = value - center
                if previous == 0:
                    candidate = int(difference >= 62)
                elif previous == 1:
                    candidate = 2 if difference >= 94 else int(difference >= 45)
                else:
                    candidate = 1 if difference < 75 else 2
                if candidate == previous:
                    held[station] = 0
                else:
                    held[station] += 1
                    if held[station] >= 2 + station % 5:
                        modes[station] = candidate
                        held[station] = 0
                        yield 192 * t + 3 * station + candidate
        for state in zip(failures, smoothed):
            yield from state


def robust_camera_offset():
    for frame in range(34):
        dx = (17 * frame + 41) % 73 - 36
        dy = (19 * frame + 71) % 85 - 42
        shifts = []
        for index in range(288):
            if (71 * index + 13 * frame) % 97 < 27:
                a = (71 * index + 13 * frame) % 119 - 59
                b = (37 * index + 73 * frame) % 139 - 69
            else:
                a = (37 * index + 31 * frame + 19 * (index // 17)) % 11 - 5
                b = (47 * index + 43 * frame + 31 * (index // 19)) % 13 - 6
            shifts.append((dx + a, dy + b))
        options = []
        for trial in range(80):
            x, y = shifts[(71 * trial + 31 * frame) % 288]
            inliers = [(a, b, error) for a, b in shifts if (error := (a - x) ** 2 + (b - y) ** 2) <= 113]
            options.append((-len(inliers), sum(item[2] for item in inliers), trial, inliers))
        negative, cost, _, inliers = min(options)
        sx = sum(a for a, _, _ in inliers)
        sy = sum(b for _, b, _ in inliers)
        count = -negative
        yield 1024 + (sx // count if sx >= 0 else -(-sx // count))
        yield 1024 + (sy // count if sy >= 0 else -(-sy // count))
        yield count
        yield cost


def assembly_expression_parser():
    for plant in range(30):
        total = counts = deepest = 0
        for batch in range(128):
            layers = 1 + (37 * batch + 13 * plant) % 9
            cost = leaves = 0
            deepest = max(deepest, layers)
            for level in reversed(range(layers)):
                multiplier = 1 + (7 * batch + 17 * level + 13 * plant) % 3
                entry = 13 + (19 * batch + 31 * level + 43 * plant) % 113
                exit_cost = 21 + (17 * batch + 13 * level + 37 * plant) % 107
                cost = (entry + cost + exit_cost) * multiplier
                leaves = (leaves + 2) * multiplier
            yield cost
            yield leaves
            total += cost
            counts += leaves
        yield total % 16_777_213
        yield counts
        yield deepest


def scene_aabb_ray_candidates():
    for scene in range(26):
        occluders = []
        for item in range(256):
            x = (item // 16 % 4) * 128 + (97 * item + 71 * scene) % 113
            y = (item // 64 % 4) * 128 + (71 * item + 97 * scene) % 113
            occluders.append((x, y, x + 4 + (43 * item + 17 * scene) % 29,
                              y + 4 + (37 * item + 23 * scene) % 25))
        for ray in range(320):
            x = (29 * ray + 47 * scene) % 99
            y = (31 * ray + 67 * scene + 13 * (ray // 17)) % 512
            gradient = (53 * ray + 23 * scene) % 145 - 72
            candidates = []
            for item, (left, bottom, right, top) in enumerate(occluders, start=1):
                origin = max(left, x)
                if origin > right:
                    continue
                levels = [64 * y + gradient * (edge - x) for edge in (origin, right)]
                if max(levels) >= 64 * bottom and min(levels) <= 64 * top:
                    candidates.append(item)
            yield len(candidates)
            yield sum(candidates)


def rolling_median_deglitch():
    from bisect import insort
    for channel in range(28):
        current = deque()
        ordered = []
        events = 0
        for index in range(4096):
            sample = 80 + (19 * (index // 17) + 17 * channel) % 95
            sample += (97 * index + 73 * channel) % 37 - 18
            if (53 * index + 47 * channel + 19 * (index // 13)) % 83 < 6:
                sample = (97 * index + 19 * channel) % 256
            if len(current) == 128:
                del ordered[bisect_left(ordered, current.popleft())]
            current.append(sample)
            insort(ordered, sample)
            median = ordered[(len(ordered) - 1) // 2]
            repair = abs(sample - median) > 43 + channel % 11
            events += repair
            yield median if repair else sample
        yield events


def survey_polyline_decimation():
    for survey in range(42):
        samples = []
        for point in range(512):
            phase = point * (3 + survey % 5) % 190
            samples.append(min(phase, 190 - phase) * (2 + point // 113 % 3) + (19 * point + 23 * survey) % 27)

        def split(start, stop):
            dx, dy = stop - start, samples[stop] - samples[start]
            threshold = (4 + survey % 14) * (dx + abs(dy))
            if dx > 1:
                pivot = max(range(start + 1, stop), key=lambda p: abs(dx * (samples[p] - samples[start]) - dy * (p - start)))
                if abs(dx * (samples[pivot] - samples[start]) - dy * (pivot - start)) > threshold:
                    yield from split(start, pivot)
                    yield from split(pivot, stop)
                    return
            yield start

        for point in (*split(0, 511), 511):
            yield point
            yield samples[point]


def distribution_meter_window_rollup():
    from collections import defaultdict
    for day in range(24):
        billed = defaultdict(list)
        for record in range(4096):
            region = (97 * record + 43 * (record // 19) + 31 * day) % 72
            delivered = 40 + (97 * record + 137 * (record // 7) + 41 * day) % 931
            hour = (19 * record + 17 * day) % 24
            tariff = 17 + region % 9 + (11 if 16 <= hour < 21 else 0)
            rebate = (record + 7 * day) % 37 == 0
            units = -delivered if rebate else delivered
            billed[region].append((units, units * tariff, not rebate))
        for region in range(72):
            totals = [sum(item[i] for item in billed[region]) for i in range(3)]
            yield 1_000_000 + totals[0]
            yield 3_000_000 + totals[1]
            yield totals[2]


def instrument_exposure_rollup():
    for frame in range(18):
        for tile in range(80):
            top, left = (tile // 10) * 16, (tile % 10) * 16
            readings = [(31 * x + 19 * y + 13 * x * y + 47 * (x // 17) * frame) % 1024
                        for y in range(top, top + 16) for x in range(left, left + 16)
                        if (11 * x + 17 * y + 31 * frame) % 73 >= 7]
            yield sum(readings)
            yield sum(value >= 984 for value in readings)


def cache_invalidation_fixed_point():
    from collections import deque
    for checkout in range(24):
        prereq = [()] * 16
        subscribers = [[] for _ in range(1360)]
        for node in range(16, 1360):
            stage = node // 16
            stripe = (31 * node + 17 * checkout) % 16
            upstream = ((stage - 1) * 16 + stripe,
                        (stage - 1) * 16 + (stripe + 1 + stage % 11) % 16)
            prereq.append(upstream)
            for parent in upstream:
                subscribers[parent].append(node)
        for update in range(4):
            roots = ((31 * checkout + 47 * update + update // 7) % 16,
                     16 + (71 * checkout + 13 * update) % 640)
            layers = dict.fromkeys(roots, 0)
            pending = deque(roots)
            while pending:
                parent = pending.popleft()
                for consumer in subscribers[parent]:
                    if consumer not in layers:
                        layers[consumer] = layers[parent] + 1
                        pending.append(consumer)
            completion = {}
            for node in sorted(layers):
                duration = 1 + (47 * node + 31 * checkout + 17 * (node // 16)) % 59
                delay = max((completion.get(parent, 0) for parent in prereq[node]), default=0)
                completion[node] = delay + duration
                yield 17 * completion[node] + layers[node]
            yield max(layers.values()) + 1


def wayfinding_label_placement():
    from collections import Counter
    for tile in range(18):
        points = [(21 + (97 * feature + 17 * tile) % 24, 12 + (53 * feature + 43 * tile) % 21)
                  if (feature + tile) % 5 < 3 else
                  ((73 * feature + (feature // 13) * tile * 17 + 19 * tile) % 64,
                   (31 * feature + (feature // 11) * tile * 17 + 73 * tile) % 48)
                  for feature in range(176)]
        coverage = Counter(points)
        background = {(x, y): (17 * x + 29 * y + 47 * tile + 13 * (x // 7) * (y // 5)) % 11
                      for x in range(64) for y in range(48)}
        for feature, (x, y) in enumerate(points):
            width = 4 + (13 * feature + 17 * tile) % 18
            height = 2 + (43 * feature + 31 * tile) % 5
            options = []
            for anchor, delta in enumerate((2, -width - 1, -(width // 2), -(width // 3)) * 2):
                left = x + delta
                top = y + 1 if anchor < 4 else y - height - 1
                if 0 <= left <= 64 - width and 0 <= top <= 48 - height:
                    shape = [(a, b) for b in range(top, top + height) for a in range(left, left + width)]
                    score = anchor + sum(background[p] + 31 * coverage[p] for p in shape)
                    options.append((score, anchor, left, top, shape))
            if not options:
                yield 8
            else:
                score, anchor, left, top, shape = min(options)
                yield anchor
                yield score
                yield top * 64 + left
                coverage.update(shape)


def print_farm_job_routing():
    capabilities = [printer % 6 for printer in range(96)]
    rates = [13 + (printer * 19 + cap * 23) % 49
             for printer, cap in enumerate(capabilities)]
    for shift in range(16):
        jobs = []
        for index in range(3456):
            account = (193 * index + 87 * (index // 17) + 497 * shift) % 997
            deadline = (311 * account + 53 * index + 29 * shift) % 480
            stock = (account + index // 11) % 8
            sheets = 2 + (71 * account + 59 * index) % 889
            duplex = (account // 7 + index) % 3 == 2
            color = (3 * account + index // 13) % 7 >= 4
            jobs.append((deadline // 30, stock, sheets, duplex, color))
        clocks = [(19 * printer + 7 * shift) % 28 for printer in range(96)]
        stocks = [(printer + shift) % 8 for printer in range(96)]
        pages = [0] * 96
        late = setups = cleaning = 0
        for slot, stock, sheets, duplex, color in sorted(jobs, key=lambda item: item[0]):
            def offer(printer):
                pace = rates[printer] // (2 if stock >= 6 else 1)
                setup = 9 + 2 * stock if stocks[printer] != stock else 0
                crosses_service = (pages[printer] % 2600 + sheets) >= 2600
                maintenance = (27 + 3 * capabilities[printer]) if crosses_service else 0
                finish = max(clocks[printer], slot * 21) + setup + maintenance
                return finish + (sheets + pace - 1) // pace, printer, setup, maintenance

            finish, printer, setup, maintenance = min(
                offer(p) for p, cap in enumerate(capabilities)
                if (not color or cap in (2, 3, 4, 5)) and (not duplex or cap in (1, 2, 4, 5)))
            late += max(0, finish - 30 * (slot + 1))
            setups += bool(setup)
            cleaning += bool(maintenance)
            clocks[printer] = finish
            stocks[printer] = stock
            pages[printer] += sheets
            yield printer + 96 * (finish % 113)
        yield from (late, setups, cleaning, *pages)


def thermal_scan_adaptive_gain():
    for frame in range(32):
        report = [0] * 16
        for sample in range(16384):
            x, y = sample % 128, sample // 128
            raw = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096
            dark = 80 + (11 * x + 5 * frame) % 240
            gain = 4 + (x // 8 + frame) % 7
            hotspot = (29 * x + 17 * y + 7 * frame) % 119 < 21
            band = x // 8
            corrected = max(0, raw - dark)
            if hotspot:
                corrected = corrected // 4 + 704
            else:
                corrected = corrected * gain // 8
            report[band] += min(4095, corrected)
        yield from report


def reservoir_spillway_operations():
    for basin in range(24):
        ceiling = [11000 + (1717 * station + 1277 * basin) % 27001 for station in range(48)]
        stores = [2 * limit // 3 for limit in ceiling]
        turbine = [0] * 48
        deficits = [0] * 48
        for day in range(365):
            routed = power = spills = 0
            storm = (13 * day + day // 17 + 31 * basin) % 97
            for station, cap in enumerate(ceiling):
                rain = (151 * day + 83 * station + 47 * basin) % 989
                if storm >= 79 and (19 * station + 7 * day) % 39 <= 22:
                    rain += 1017 + 43 * storm
                demand = 850 + (59 * station + 173 * basin + 23 * day) % 2400
                total = stores[station] + routed + rain
                excess = total - cap // 7
                quotient = abs(excess) // 6 * (-1 if excess < 0 else 1)
                planned = quotient + 73 * (station % 11)
                meter = 230 + (17 * station + 7 * basin) % 200
                bounded = max(turbine[station] - meter, min(turbine[station] + meter, planned))
                sent = max(0, min(3460, total, bounded))
                stores[station] = min(cap, total - sent)
                spill = total - sent - stores[station]
                runoff = sent + spill
                deficits[station] += max(0, demand - runoff)
                routed = runoff - min(demand, runoff // 3)
                power += sent * (12 + stores[station] // 1024)
                spills += spill
                turbine[station] = sent
            yield power
            yield spills
        for amount, gap in zip(stores, deficits):
            yield amount
            yield gap


def fare_zone_transfer_clearing():
    for trace in range(20):
        cards = {}
        for day in range(21):
            settlement = [0] * 12
            spend = {}
            waived = 0
            for event in range(6144):
                minute = day * 1440 + event * 15 // 64
                sector = (29 * trace + 7 * day + event // 96) % 37
                card = (109 * event + 37 * (event // 13) + 41 * sector) % 1536
                operator = (19 * card + event // 7 + trace) % 12
                zone = (event // 17 + 3 * operator + 5 * day) % 8
                undiscounted = 140 + 53 * zone + 7 * (operator % 3)
                max_day = 850 + 45 * (card % 5)
                if card % 11 <= 3:
                    undiscounted, max_day = undiscounted * 2 // 3, max_day * 2 // 3
                previous, old_zone = cards.get(card, (-720, 0))
                due = undiscounted if minute > previous + 87 else min(undiscounted, 53 * max(0, zone - old_zone))
                prior = spend.get(card, 0)
                charged = min(due, max_day - prior)
                settlement[operator] += charged
                waived += undiscounted - charged
                spend[card] = prior + charged
                cards[card] = (minute, zone)
            yield waived
            yield from settlement


def archive_tape_restore_coalescing():
    for manifest in range(24):
        volumes = [[] for _ in range(96)]
        for request in reversed(range(5120)):
            tape = (17 * request + 29 * (request // 73) + 13 * manifest) % 96
            start = (31 * request + 17 * (request // 5) + 47 * manifest) % 8200
            stop = start + 1 + (13 * request + 11 * manifest) % 192
            volumes[tape].append((start, stop))
        for group in volumes:
            reads = []
            for start, stop in sorted(group, key=lambda extent: extent[0]):
                if reads and start <= reads[-1][1] + 31 and stop <= reads[-1][0] + 528:
                    old_start, old_stop = reads[-1]
                    reads[-1] = old_start, max(old_stop, stop)
                else:
                    reads.append((start, stop))
            old_right = 0
            seek = 0
            for left, right in reads:
                seek += max(0, left - old_right)
                old_right = right
            yield seek
            yield sum(right - left for left, right in reads)
            yield len(reads)


def music_voicing_path_selection():
    from collections import defaultdict

    for piece in range(28):
        scores = {}
        for beat in range(384):
            root = (17 * beat + 3 * (beat // 5) + 11 * piece) % 12
            quality = (beat // 7 + 11 * piece) % 4
            frontier = defaultdict(lambda: 1000000)
            for item in range(96):
                lower = 39 + root + (7 * item + 11 * piece) % 25
                upper = lower + 7 + (71 * quality + 17 * item) % 22
                if upper - lower > 22 or upper >= 92:
                    continue
                penalty = (upper // 3 + lower // 5 + 17 * quality) % 23
                if beat % 16 == 15 and item % 4:
                    penalty += 47
                if beat == 0:
                    frontier[lower, upper] = min(frontier[lower, upper], penalty)
                else:
                    for (old_lower, old_upper), cost in scores.items():
                        bass = abs(lower - old_lower)
                        treble = abs(upper - old_upper)
                        if bass + treble <= 20:
                            offer = penalty + cost + 3 * bass + 5 * treble
                            frontier[lower, upper] = min(frontier[lower, upper], offer)
            scores = {pair: cost for pair, cost in frontier.items() if cost < 1000000}
            yield min(scores.values(), default=1000000)


if __name__ == '__main__':
    import sys

    from application_reference import models as application_models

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
              packet_gap_reassembly, voxel_interior_surface, fleet_charge_planning, render_pass_dependencies,
              fabric_spanning_tree, query_predicate_rpn, audio_polyphase_decimation, terrain_horizon_energy,
              associative_cache_writeback, radar_training_window_detect, columnar_run_merge, coverage_distance_transform,
              heat_exchanger_diffusion, texture_mip_sampler, work_stealing_scheduler, netlist_ternary_propagation,
              pipe_network_maxflow, texture_atlas_placement, time_window_event_join, document_suffix_index,
              catalog_cooccurrence_ranking, subpixel_depth_raster, video_block_motion_search, morphological_mask_cleanup,
              cluster_centroid_refinement, decision_forest_inference, supply_bill_materials, warehouse_pick_route,
              telemetry_prefix_code, pareto_resource_selection, tiled_matrix_accumulation, geofence_union_area,
              image_row_predictor_selection, column_patched_bitpacking, robot_arm_waypoint_follow, document_window_keyword_cover,
              sliding_counting_filter, preemptive_ticket_dispatch, inverted_posting_rank_select, vision_convolution_inference,
              route_prefix_longest_match, sparse_bandwidth_reorder, sensor_alarm_hysteresis, robust_camera_offset,
              assembly_expression_parser, scene_aabb_ray_candidates, rolling_median_deglitch, survey_polyline_decimation,
              distribution_meter_window_rollup, instrument_exposure_rollup, cache_invalidation_fixed_point,
              wayfinding_label_placement, print_farm_job_routing, thermal_scan_adaptive_gain,
              reservoir_spillway_operations, fare_zone_transfer_clearing, archive_tape_restore_coalescing,
              music_voicing_path_selection, *application_models)
    print(json.dumps({fn.__name__.replace('_', '-'): str(checksum(fn())) for fn in models}, indent=2))
