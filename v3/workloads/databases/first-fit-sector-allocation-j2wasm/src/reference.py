"""Track free sectors as sorted and coalesced intervals."""

from bisect import insort

digest = 17
for volume in range(31):
    free = [(0, 640)]
    owners = {}
    for event in range(1196):
        handle = (event * 19 + event // 71 * 17 + volume * 11) % 71
        if handle in owners:
            insort(free, owners.pop(handle))
            merged = []
            for left, right in free:
                if merged and merged[-1][1] == left:
                    merged[-1] = merged[-1][0], right
                else:
                    merged.append((left, right))
            free = merged
        if (event + volume * 7) % 11 < 3:
            digest = (digest * 31 + handle + 1) % 16777213
            continue
        size = 2 + (event * 31 + volume * 19 + event // 59 * 7) % 33
        start = -1
        for index, (left, right) in enumerate(free):
            if right - left >= size:
                start = left
                owners[handle] = left, left + size
                free[index:index + 1] = [(left + size, right)] if left + size < right else []
                break
        digest = (digest * 31 + 7 * (start + 1) + 13 * size + handle) % 16777213
print(digest)
