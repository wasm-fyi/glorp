"""Check PostScript-style ASCII85 with the Python standard implementation."""

from base64 import a85encode

digest = 17
for page in range(253):
    length = 39 + (page * 71 + page // 7 * 29) % 319
    drawing = bytes(0 if (i // 4 + page * 3) % 11 < 2 else
                    (i * 19 + page * 11 + i // 4 * 31) % 256 for i in range(length))
    output = a85encode(drawing, adobe=False, pad=False)
    for position, value in enumerate(output):
        digest = (digest * 31 + value + position % 17) % 16777213
    digest = (digest * 31 + len(output)) % 16777213
print(digest)
