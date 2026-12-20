"""Validate saddle-stitch imposition using the two ends of the folded signature."""

from collections import deque

digest = 17
for order in range(131):
    pages = 5 + (order * 47 + order // 7 * 31) % 158
    limit = 24 if order % 5 < 2 else 32
    for start in range(1, pages + 1, limit):
        signature = deque(range(start, min(start + limit, pages + 1)))
        signature.extend([0] * (-len(signature) % 4))
        while signature:
            cover = list((signature.pop(), signature.popleft()))
            inner = [signature.popleft(), signature.pop()]
            if order % 3 == 1:
                inner.reverse()
            for index, page in enumerate(cover + inner):
                digest = (digest * 31 + page * 5 + index) % 16777213
print(digest)
