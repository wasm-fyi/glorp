"""Compute PackBits packet lengths from runs, then checksum decoded pixels."""

from itertools import groupby

digest = 17
for row in range(131):
    pixels = []
    for pixel in range(510):
        band = (pixel // 37 + row * 3) % 7
        pixels.append((band * 39 + row // 9 if band < 4 else
                       pixel * 13 + row * 29 + pixel // 3) % 256)
    encoded = literals = 0
    for _, values in groupby(pixels):
        count = len(list(values))
        if count >= 3:
            encoded += literals + (literals + 127) // 128
            literals = 0
            while count >= 128:
                encoded += 2
                count -= 128
            if count >= 3:
                encoded += 2
            else:
                literals += count
        else:
            literals += count
    encoded += literals + (literals + 127) // 128
    for index, value in enumerate(pixels):
        digest = (digest * 31 + value + index % 17) % 16777213
    digest = (digest * 31 + encoded * 7 + len(pixels)) % 16777213
print(digest)
