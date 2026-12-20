"""Evaluate the clipped layer stack independently for each output pixel."""

from itertools import product

digest = 17
for view in range(37):
    rectangles = []
    for layer in range(6):
        rectangles.append(((13 * view + 5 * layer) % 44 - 7, (5 * view + 11 * layer) % 36 - 9,
                           10 + (view + 9 * layer) % 21, 8 + (7 * view + 3 * layer) % 18))
    for y, x in product(range(32), range(48)):
        color = 19 + (3 * x + 11 * y + view) % 43
        for layer, (left, top, width, height) in enumerate(rectangles):
            dx, dy = x - left, y - top
            if 0 <= dx < width and 0 <= dy < height:
                distance = 11 * dx + 29 * dy
                alpha = 48 + (distance + 19 * layer) % 172
                source = 61 + (41 * layer + 3 * distance) % 195
                color += ((source - color) * alpha + 127) // 255
        digest = (digest * 31 + color + (y * 48 + x) % 67) % 16777213
print(digest)
