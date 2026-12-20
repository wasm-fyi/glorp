"""Reference marker flooding using a heap and minimax barrier labels."""

from heapq import heappop, heappush

checksum = 17
for scene in range(28):
    terrain = [((x-17-scene%19)**2 + (y-19-scene%11)**2 + 3*x*y + 13*x + 17*y) % 503
               for y in range(52) for x in range(56)]
    cells = [(8192,16)]*len(terrain)
    candidates = []
    for label in range(1,9):
        seed = (173*label + 37*scene) % len(terrain)
        cells[seed] = terrain[seed],label
        heappush(candidates, (terrain[seed],label,seed))
    while candidates:
        limit, label, pixel = heappop(candidates)
        if cells[pixel] != (limit,label):
            continue
        y,x = divmod(pixel,56)
        for ny,nx in ((y-1,x),(y+1,x),(y,x-1),(y,x+1)):
            if not (0 <= nx < 56 and 0 <= ny < 52):
                continue
            neighbor = ny*56+nx
            edge = max(terrain[neighbor],limit)
            if (edge,label) < cells[neighbor]:
                cells[neighbor] = edge,label
                heappush(candidates, (edge,label,neighbor))
    boundaries = 0
    for pixel,(height,region) in enumerate(cells):
        if pixel % 56 != 55 and region != cells[pixel+1][1]:
            boundaries += 1
        if pixel + 56 < len(cells) and region != cells[pixel+56][1]:
            boundaries += 1
        checksum = (31*checksum + 71*region + height) % 16777213
    checksum = (31*checksum+boundaries+scene) % 16777213
print(checksum)
