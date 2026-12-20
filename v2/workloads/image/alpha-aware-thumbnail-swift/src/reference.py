"""Reference area filter over straight-alpha source pixels."""

def source(x, y, image):
    color = ((17*x + 3*y + 5*image) % 256,
             (7*x + 29*y + 31*image) % 256,
             (11*x + 53*y + 19*image) % 256)
    if 2*x - y + image % 13 < 0 or 2*(x - 23)**2 + (y - 19)**2 > 1260:
        return color, 0
    return color, 1 + (61*x + 17*y + 13*image) % 255

digest = 17
for image in range(31):
    for y in range(0, 48, 3):
        for x in range(0, 60, 3):
            samples = [source(u, v, image) for v in range(y, y + 3) for u in range(x, x + 3)]
            alpha = sum(opacity for _, opacity in samples)
            value = 0
            if alpha:
                channels = [
                    (sum(color[c] * opacity for color, opacity in samples) + alpha // 2) // alpha
                    for c in range(3)
                ]
                value = sum(c * weight for c, weight in zip(channels, (31, 17, 7))) + (alpha + 4) // 9
            digest = (31*digest + value + x + 60*y) % 16777213
print(digest)
