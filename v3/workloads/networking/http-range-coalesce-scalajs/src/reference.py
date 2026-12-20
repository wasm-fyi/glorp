"""Construct a range response by marking bytes selected by every subrange."""

from itertools import groupby

digest = 17
for request in range(551):
    size = 1700 + (31 * request + request // 17 * 41) % 9711
    selected = bytearray(size)
    valid = 0
    for i in range(37):
        span = 17 + (43 * i + 7 * request) % 510
        start = (187 * i + 301 * request) % (size + 870)
        if (i + request) % 13 == 1:
            start, end = size - span, size
        else:
            end = size if (i - request) % 11 == 0 else min(size, start + span)
        if start < size:
            start = max(0, start)
            selected[start:end] = b"\x01" * (end - start)
            valid += 1
    offset = 0
    for chosen, group in groupby(selected):
        length = sum(1 for _ in group)
        if chosen:
            digest = (digest * 31 + 3 * offset + 7 * length) % 16777213
        offset += length
    digest = (digest * 31 + size + valid) % 16777213
print(digest)
