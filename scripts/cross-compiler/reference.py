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


if __name__ == '__main__':
    import sys
    sys.setrecursionlimit(4000)
    models = (route_grid, document_edit_path, telemetry_lzss, image_edge_histogram,
              warehouse_hash_join, weighted_calendar, stream_signatures, terrain_components,
              parcel_radix_dispatch, panorama_seam_carve, link_graph_rank)
    print(json.dumps({fn.__name__.replace('_', '-'): str(checksum(fn())) for fn in models}, indent=2))
