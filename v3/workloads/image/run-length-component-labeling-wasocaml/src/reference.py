"""Find four-neighbor components by flood filling individual pixels."""
digest = 17
for plate in range(57):
    mask = {(x, y) for y in range(70) for x in range(80)
            if (x//3*67 + y//3*47 + x*y//41 + plate*71) % 193 < 113 and (x+y+plate) % 67 != 0}
    area = len(mask)
    components = 0
    for y in range(70):
        for x in range(80):
            first = (x, y)
            if first not in mask:
                continue
            pending = [first]
            mask.remove(first)
            size = 0
            while pending:
                u, v = pending.pop()
                size += 1
                for neighbor in ((u+1,v), (u-1,v), (u,v+1), (u,v-1)):
                    if neighbor in mask:
                        mask.remove(neighbor)
                        pending.append(neighbor)
            digest = (31*digest + size*size + 3*size) % 16777213
            components += 1
    digest = (31*digest + 11*area + components) % 16777213
print(digest)
