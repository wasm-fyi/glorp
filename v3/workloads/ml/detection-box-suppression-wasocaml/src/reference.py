"""Filter overlapping detection boxes in confidence order using IoU."""

from fractions import Fraction


def too_close(a, b):
    x, y, w, h = a
    X, Y, W, H = b
    common = max(0, min(x+w, X+W) - max(x, X)) * max(0, min(y+h, Y+H) - max(y, Y))
    return Fraction(common, w*h + W*H - common) > Fraction(2, 5)


digest = 17
for frame in range(157):
    boxes = []
    for i in range(112):
        boxes.append(((i % 13 * 71 + frame * 17) % 190 + i // 13 * 2,
                      (i % 13 * 29 + frame * 41) % 128 + i // 13 * 3,
                      17 + (i * 11 + frame * 7) % 33,
                      15 + (i * 13 + frame * 17) % 34))
    rated = sorted((-(1 + (i * 29 + frame * 31 + i // 11 * 19) % 1000), i)
                   for i in range(len(boxes)))
    retained = []
    for negative, index in rated:
        if not any(too_close(boxes[index], candidate) for candidate in retained):
            retained.append(boxes[index])
            digest = (digest * 31 + 3 * index - 7 * negative) % 16777213
print(digest)
