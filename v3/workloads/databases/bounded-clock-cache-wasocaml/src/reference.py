"""Replay page-cache requests with a second-chance queue."""

from collections import deque

result = 17
for tenant in range(53):
    slots = deque((n, None) for n in range(27))
    pinned = set()
    changed = set()
    for step in range(2411):
        phase = (step // 113 + 5 * tenant) % 8
        page = (17 * phase + 13 * step + step // 41 * 31) % 176
        outcome = 1
        if all(cached != page for _, cached in slots):
            outcome = 5
            while slots[0][1] in pinned:
                pinned.remove(slots[0][1])
                slots.rotate(-1)
            number, evicted = slots.popleft()
            if evicted in changed:
                changed.remove(evicted)
                outcome += 17
            slots.append((number, page))
        pinned.add(page)
        if (step + 7 * tenant) % 31 < 7:
            changed.add(page)
        result = (result * 31 + 11 * page + 7 * outcome + slots[0][0]) % 16777213
print(result)
